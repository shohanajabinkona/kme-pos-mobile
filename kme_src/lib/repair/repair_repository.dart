import 'package:sqflite/sqflite.dart';
import '../common/date_range.dart';

import '../db/database_helper.dart';
import '../inventory/product_repository.dart';

class ServiceTicket {
  final int? id;
  final String ticketNo;
  final String date;
  final String clientName;
  final String clientPhone;
  final String productName;
  final String model;
  final String serial;
  final String faultDesc;
  final String status;
  final String diagnosis;
  final String technician;
  final double estTotal;
  final double partsTotal;
  final double serviceCharge;
  final double finalAmount;
  final double paidAmount;
  final double dueAmount;
  final String paymentMethod;

  const ServiceTicket({
    this.id,
    required this.ticketNo,
    required this.date,
    required this.clientName,
    required this.clientPhone,
    required this.productName,
    this.model = '',
    this.serial = '',
    required this.faultDesc,
    this.status = 'Received',
    this.diagnosis = '',
    this.technician = '',
    this.estTotal = 0,
    this.partsTotal = 0,
    this.serviceCharge = 0,
    this.finalAmount = 0,
    this.paidAmount = 0,
    this.dueAmount = 0,
    this.paymentMethod = 'Cash',
  });

  factory ServiceTicket.fromRow(Map<String, Object?> row) => ServiceTicket(
        id: row['id'] as int?,
        ticketNo: (row['ticket_no'] as String?) ?? '',
        date: (row['date'] as String?) ?? '',
        clientName: (row['client_name'] as String?) ?? '',
        clientPhone: (row['client_phone'] as String?) ?? '',
        productName: (row['product_name'] as String?) ?? '',
        model: (row['model'] as String?) ?? '',
        serial: (row['serial'] as String?) ?? '',
        faultDesc: (row['fault_desc'] as String?) ?? '',
        status: (row['status'] as String?) ?? 'Received',
        diagnosis: (row['diagnosis'] as String?) ?? '',
        technician: (row['technician'] as String?) ?? '',
        estTotal: ((row['est_total'] as num?) ?? 0).toDouble(),
        partsTotal: ((row['parts_total'] as num?) ?? 0).toDouble(),
        serviceCharge: ((row['service_charge'] as num?) ?? 0).toDouble(),
        finalAmount: ((row['final_amount'] as num?) ?? 0).toDouble(),
        paidAmount: ((row['paid_amount'] as num?) ?? 0).toDouble(),
        dueAmount: ((row['due_amount'] as num?) ?? 0).toDouble(),
        paymentMethod: (row['payment_method'] as String?) ?? 'Cash',
      );
}

/// Ports the core intake-to-delivery flow of kme.py's Repair/Service
/// module (`service_tickets` table, `kme_next_ticket_no()` source
/// ~line 28955, and the ticket-update sites around lines 29480-29663).
///
/// Ticket numbering: `SRV-{YYYYMM}-{seq:04d}`, found the SAME way
/// kme_next_ticket_no does it -- the highest existing ticket_no for this
/// month, +1 (not a MAX(id) probe like GRN; this module genuinely uses a
/// different scheme on the desktop, confirmed by reading the source).
///
/// Status workflow mirrors the real one: Received -> Diagnosis -> Ready
/// -> Delivered (or Cancelled at any point). `final_amount` is always
/// `parts_total + service_charge`; `due_amount` is always
/// `final_amount - paid_amount`, recomputed on every update, matching
/// the desktop's own derived-field approach.
///
/// Parts-from-stock (ported, this pass): `addPart` mirrors kme.py's own
/// "Add Part" dialog handler (source ~line 29514-29554) exactly -- FIFO
/// allocation (`ProductRepository.fifoAllocate`, the SAME pool Billing
/// and GRN draw from) for the real per-unit cost, `service_parts.rate`
/// is the separate CUSTOMER-FACING charge (can differ from cost -- a
/// shop may mark parts up or give them at cost), `service_parts.total`
/// (`qty*rate`) feeds the ticket's `parts_total`/`final_amount`/
/// `due_amount`, while `cost_total` (real FIFO cost) stays internal for
/// P&L, exactly like the desktop. A part with zero batches at all (never
/// received through GRN) still consumes via `ensureLegacyBatch`, same
/// fallback as Billing/GRN.
///
/// SCOPE NOTE: NOT ported -- AMC contracts (`amc_contracts`, a separate
/// recurring-service-plan feature), removing/returning a part once added
/// (no `removePart` yet -- a part is consumed once it's on the ticket),
/// SLA/gate-pass printing, and warranty-covered-repair detection
/// (cross-referencing the Warranty module automatically). These are each
/// their own focused slice once this core ticket flow is confirmed
/// useful.
class RepairRepository {
  final ProductRepository products;
  RepairRepository({ProductRepository? products}) : products = products ?? ProductRepository();

  Future<Database> get _db async => DatabaseHelper.instance.database;

  Future<String> _nextTicketNo(DatabaseExecutor exec) async {
    final ym = () {
      final now = DateTime.now();
      return '${now.year.toString().padLeft(4, '0')}${now.month.toString().padLeft(2, '0')}';
    }();
    final rows = await exec.query(
      'service_tickets',
      columns: ['ticket_no'],
      where: 'ticket_no LIKE ?',
      whereArgs: ['SRV-$ym-%'],
      orderBy: 'id DESC',
      limit: 1,
    );
    if (rows.isNotEmpty) {
      final last = rows.first['ticket_no'] as String;
      final seq = int.tryParse(last.split('-').last) ?? 0;
      return 'SRV-$ym-${(seq + 1).toString().padLeft(4, '0')}';
    }
    return 'SRV-$ym-0001';
  }

  Future<String> createTicket({
    required String clientName,
    required String clientPhone,
    required String productName,
    String model = '',
    String serial = '',
    required String faultDesc,
    double estParts = 0,
    double estService = 0,
  }) async {
    final db = await _db;
    final now = DateTime.now();
    final dateStr =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    late String ticketNo;
    await db.transaction((txn) async {
      ticketNo = await _nextTicketNo(txn);
      await txn.insert('service_tickets', {
        'ticket_no': ticketNo,
        'date': dateStr,
        'client_name': clientName,
        'client_phone': clientPhone,
        'product_name': productName,
        'model': model,
        'serial': serial,
        'fault_desc': faultDesc,
        'status': 'Received',
        'approval': 'Pending',
        'est_parts': estParts,
        'est_service': estService,
        'est_total': estParts + estService,
        'location': 'In-House Lab',
        'payment_method': 'Cash',
        'updated': now.toIso8601String(),
      });
    });
    return ticketNo;
  }

  Future<List<ServiceTicket>> list({String? query, String? status, String? from, String? to}) async {
    final db = await _db;
    final where = <String>[];
    final args = <Object?>[];
    if (query != null && query.trim().isNotEmpty) {
      where.add('(ticket_no LIKE ? OR client_phone LIKE ? OR serial LIKE ? OR client_name LIKE ?)');
      args.addAll(List.filled(4, '%${query.trim()}%'));
    }
    if (status != null && status.isNotEmpty && status != 'All') {
      where.add('status = ?');
      args.add(status);
    }
    addDateRange(where, args, 'date', from, to);
    final rows = await db.query(
      'service_tickets',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'id DESC',
      limit: 200,
    );
    return rows.map(ServiceTicket.fromRow).toList();
  }

  /// Draws `qty` of `code` from stock onto ticket `ticketId` at
  /// `chargeRate` per unit (the price charged to the customer) --
  /// ports kme.py's "Add Part" handler exactly (source ~line 29514):
  /// FIFO-allocates the real cost from `product_batches` (falling back
  /// to a legacy batch for a product that's never been through a GRN),
  /// records both the customer charge (`total`) and the real cost
  /// (`cost_total`) on the `service_parts` row, consumes the batches,
  /// and recomputes the ticket's `parts_total`/`final_amount`/
  /// `due_amount` from the sum of all its parts. Throws
  /// [InsufficientStockException] (same type Billing throws) if stock
  /// can't cover `qty`, rolling back the whole add.
  Future<void> addPart({
    required int ticketId,
    required String code,
    required double qty,
    required double chargeRate,
  }) async {
    final db = await _db;
    final now = DateTime.now();
    final dateStr =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';

    await db.transaction((txn) async {
      final prodRows = await txn.query('products', where: 'code = ?', whereArgs: [code], limit: 1);
      final productName = prodRows.isEmpty ? code : (prodRows.first['name'] as String? ?? code);

      await products.ensureLegacyBatch(txn, code);
      final (allocs, shortfall) = await products.fifoAllocate(txn, code, qty);
      if (shortfall > 0.0001) {
        throw InsufficientStockException(productName, shortfall);
      }
      var costTotal = 0.0;
      for (final a in allocs) {
        await products.consumeBatch(txn, a.batchId, a.qty);
        costTotal += a.qty * a.purchaseRate;
      }
      await products.syncStockFromBatches(txn, code);

      await txn.insert('service_parts', {
        'ticket_id': ticketId,
        'date': dateStr,
        'code': code,
        'name': productName,
        'qty': qty,
        'rate': chargeRate,
        'total': qty * chargeRate,
        'cost_total': double.parse(costTotal.toStringAsFixed(2)),
        'note': '',
      });

      await _recomputeFromParts(txn, ticketId);
    });
  }

  Future<List<Map<String, Object?>>> listParts(int ticketId) async {
    final db = await _db;
    return db.query('service_parts', where: 'ticket_id = ?', whereArgs: [ticketId], orderBy: 'id');
  }

  /// Recomputes `parts_total` as SUM(service_parts.total) for this
  /// ticket, then cascades final_amount/due_amount the same way
  /// [updateWork] does -- called after [addPart] so the ticket's totals
  /// never drift out of sync with what's actually been drawn from stock.
  Future<void> _recomputeFromParts(DatabaseExecutor exec, int ticketId) async {
    final sumRow = await exec.rawQuery(
      'SELECT COALESCE(SUM(total),0) AS s FROM service_parts WHERE ticket_id = ?',
      [ticketId],
    );
    final partsTotal = (sumRow.first['s'] as num?)?.toDouble() ?? 0;
    final tRows = await exec.query('service_tickets', where: 'id = ?', whereArgs: [ticketId], limit: 1);
    if (tRows.isEmpty) return;
    final serviceCharge = (tRows.first['service_charge'] as num?)?.toDouble() ?? 0;
    final paid = (tRows.first['paid_amount'] as num?)?.toDouble() ?? 0;
    final finalAmount = partsTotal + serviceCharge;
    final due = (finalAmount - paid) < 0 ? 0.0 : (finalAmount - paid);
    await exec.update(
      'service_tickets',
      {
        'parts_total': partsTotal,
        'final_amount': finalAmount,
        'due_amount': due,
        'updated': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [ticketId],
    );
  }

  /// Updates diagnosis/technician/status and recomputes final_amount and
  /// due_amount from parts_total + service_charge - paid_amount, exactly
  /// as the desktop does at every one of its ticket-update sites.
  Future<void> updateWork({
    required int id,
    String? diagnosis,
    String? technician,
    String? status,
    double? partsTotal,
    double? serviceCharge,
    double? paidAmount,
    String? paymentMethod,
  }) async {
    final db = await _db;
    final existingRows = await db.query('service_tickets', where: 'id = ?', whereArgs: [id], limit: 1);
    if (existingRows.isEmpty) return;
    final existing = ServiceTicket.fromRow(existingRows.first);

    final newParts = partsTotal ?? existing.partsTotal;
    final newService = serviceCharge ?? existing.serviceCharge;
    final newFinal = newParts + newService;
    final newPaid = paidAmount ?? existing.paidAmount;
    final newDue = (newFinal - newPaid).clamp(0, double.infinity).toDouble();

    await db.update(
      'service_tickets',
      {
        if (diagnosis != null) 'diagnosis': diagnosis,
        if (technician != null) 'technician': technician,
        if (status != null) 'status': status,
        'parts_total': newParts,
        'service_charge': newService,
        'final_amount': newFinal,
        'paid_amount': newPaid,
        'due_amount': newDue,
        if (paymentMethod != null) 'payment_method': paymentMethod,
        'updated': DateTime.now().toIso8601String(),
        if (status == 'Delivered') 'delivery_date': _todayYmd(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  static String _todayYmd() {
    final n = DateTime.now();
    return '${n.year.toString().padLeft(4, '0')}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
  }
}
