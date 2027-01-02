import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';

class AmcContract {
  final int id;
  final String contractNo;
  final String clientName;
  final String clientPhone;
  final String productName;
  final String endDate;
  final String frequency;
  final int visitsTotal;
  final int visitsDone;
  final double amount;
  final double paidAmount;
  final bool active;
  const AmcContract({
    required this.id,
    required this.contractNo,
    required this.clientName,
    required this.clientPhone,
    required this.productName,
    required this.endDate,
    required this.frequency,
    required this.visitsTotal,
    required this.visitsDone,
    required this.amount,
    required this.paidAmount,
    required this.active,
  });
}

class AmcVisit {
  final int id;
  final String dueDate;
  final String contractNo;
  final String clientName;
  final String productName;
  final String checklist;
  const AmcVisit({
    required this.id,
    required this.dueDate,
    required this.contractNo,
    required this.clientName,
    required this.productName,
    required this.checklist,
  });
}

/// Ports kme.py's AMC / Maintenance Contract feature: `amc_contracts` +
/// `amc_visits` (schema source ~line 28883), `kme_amc_window`'s contract
/// creation + visit-schedule generation (source ~line 29720-29799),
/// `kme_mark_visit_done` (source ~line 30589), and the
/// `kme_income_add`/`kme_amc_recorded`/`kme_amc_receive` money-received
/// trio (source ~line 41508-41533) for the one piece of AMC money that
/// actually needs to flow somewhere: `kme_income` (already ported to
/// mobile's schema, used here exactly as the desktop uses it).
class AmcRepository {
  Future<Database> get _db async => DatabaseHelper.instance.database;

  static const frequencies = ['Monthly', 'Quarterly', 'Half-Yearly', 'Annual'];

  Future<String> _nextContractNo(DatabaseExecutor exec) async {
    final yr = DateTime.now().year.toString();
    final rows = await exec.query(
      'amc_contracts',
      columns: ['contract_no'],
      where: 'contract_no LIKE ?',
      whereArgs: ['AMC-$yr-%'],
      orderBy: 'id DESC',
      limit: 1,
    );
    if (rows.isEmpty) return 'AMC-$yr-001';
    final last = rows.first['contract_no'] as String;
    final n = int.tryParse(last.split('-').last) ?? 0;
    return 'AMC-$yr-${(n + 1).toString().padLeft(3, '0')}';
  }

  /// Creates a contract and its scheduled visits in one transaction --
  /// ports `save_amc` (source ~line 29754-29796): visit spacing is
  /// `(end-start).days / visitsTotal` when visitsTotal > 1, else the
  /// frequency's own day-step (30/91/182/365), and visits stop being
  /// scheduled once a due date would fall past the contract's end date
  /// -- same early-break kme.py's loop has. Records an advance against
  /// `kme_income` (kind 'AMC') when `paidAmount` > 0, same as the
  /// desktop. Returns the new contract_no.
  Future<String> createContract({
    required String clientName,
    required String clientPhone,
    required String clientAddress,
    required String productName,
    required String model,
    required String serial,
    required DateTime startDate,
    required DateTime endDate,
    required String frequency,
    required int visitsTotal,
    required double amount,
    required double paidAmount,
    required String checklist,
    required String notes,
    required String paymentMethod,
    required String createdBy,
  }) async {
    if (clientName.trim().isEmpty) {
      throw ArgumentError('Client name is required.');
    }
    if (!endDate.isAfter(startDate) || visitsTotal <= 0 || amount < 0 || paidAmount < 0 || paidAmount > amount + 0.005) {
      throw ArgumentError('Dates, visits and amount must be valid.');
    }
    final db = await _db;
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final dateStr =
        '${now.year}-${two(now.month)}-${two(now.day)} ${two(now.hour)}:${two(now.minute)}:${two(now.second)}';
    String ymd(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';

    late String contractNo;
    await db.transaction((txn) async {
      contractNo = await _nextContractNo(txn);
      final contractId = await txn.insert('amc_contracts', {
        'contract_no': contractNo,
        'date': dateStr,
        'client_name': clientName.trim(),
        'client_phone': clientPhone.trim(),
        'client_address': clientAddress.trim(),
        'product_name': productName.trim(),
        'model': model.trim(),
        'serial': serial.trim(),
        'start_date': ymd(startDate),
        'end_date': ymd(endDate),
        'frequency': frequency,
        'visits_total': visitsTotal,
        'visits_done': 0,
        'amount': amount,
        'paid_amount': paidAmount,
        'notes': notes.trim(),
        'active': 1,
      });

      if (paidAmount > 0.004) {
        await txn.insert('kme_income', {
          'date': ymd(now),
          'kind': 'AMC',
          'ref': contractNo,
          'party': clientName.trim(),
          'phone': clientPhone.trim(),
          'amount': double.parse(paidAmount.toStringAsFixed(2)),
          'method': paymentMethod,
          'note': 'Contract advance',
          'created_by': createdBy,
        });
      }

      int step;
      switch (frequency) {
        case 'Quarterly':
          step = 91;
          break;
        case 'Half-Yearly':
          step = 182;
          break;
        case 'Annual':
          step = 365;
          break;
        default:
          step = 30;
      }
      if (visitsTotal > 1) {
        final totalDays = endDate.difference(startDate).inDays;
        step = (totalDays / visitsTotal).floor();
        if (step < 1) step = 1;
      }
      for (var i = 0; i < visitsTotal; i++) {
        final dueDate = startDate.add(Duration(days: step * i));
        if (dueDate.isAfter(endDate)) break;
        await txn.insert('amc_visits', {
          'contract_id': contractId,
          'due_date': ymd(dueDate),
          'status': 'Due',
          'checklist': checklist.trim(),
        });
      }
    });
    return contractNo;
  }

  Future<List<AmcContract>> listContracts({bool activeOnly = false}) async {
    final db = await _db;
    final rows = await db.query(
      'amc_contracts',
      where: activeOnly ? 'active = 1' : null,
      orderBy: 'id DESC',
      limit: 1000,
    );
    return rows
        .map((r) => AmcContract(
              id: r['id'] as int,
              contractNo: r['contract_no'] as String? ?? '',
              clientName: r['client_name'] as String? ?? '',
              clientPhone: r['client_phone'] as String? ?? '',
              productName: r['product_name'] as String? ?? '',
              endDate: r['end_date'] as String? ?? '',
              frequency: r['frequency'] as String? ?? 'Monthly',
              visitsTotal: (r['visits_total'] as num?)?.toInt() ?? 0,
              visitsDone: (r['visits_done'] as num?)?.toInt() ?? 0,
              amount: (r['amount'] as num?)?.toDouble() ?? 0,
              paidAmount: (r['paid_amount'] as num?)?.toDouble() ?? 0,
              active: ((r['active'] as num?)?.toInt() ?? 1) != 0,
            ))
        .toList();
  }

  /// Visits still due, earliest first -- ports `kme_mark_visit_done`'s
  /// listing query (source ~line 30589).
  Future<List<AmcVisit>> listDueVisits() async {
    final db = await _db;
    final rows = await db.rawQuery(
      "SELECT v.id AS id, v.due_date AS due_date, c.contract_no AS contract_no, "
      "c.client_name AS client_name, c.product_name AS product_name, COALESCE(v.checklist,'') AS checklist "
      "FROM amc_visits v JOIN amc_contracts c ON c.id = v.contract_id "
      "WHERE v.status = 'Due' ORDER BY v.due_date LIMIT 100",
    );
    return rows
        .map((r) => AmcVisit(
              id: (r['id'] as num).toInt(),
              dueDate: r['due_date'] as String? ?? '',
              contractNo: r['contract_no'] as String? ?? '',
              clientName: r['client_name'] as String? ?? '',
              productName: r['product_name'] as String? ?? '',
              checklist: r['checklist'] as String? ?? '',
            ))
        .toList();
  }

  /// Marks a visit Done and bumps its contract's visits_done -- exact
  /// port of `do_mark` (source ~line 30610-30617).
  Future<void> markVisitDone(int visitId, String technician) async {
    final db = await _db;
    await db.transaction((txn) async {
      final now = DateTime.now().toIso8601String();
      await txn.update(
        'amc_visits',
        {'status': 'Done', 'done_date': now, 'technician': technician},
        where: 'id = ?',
        whereArgs: [visitId],
      );
      final row = await txn.query('amc_visits', columns: ['contract_id'], where: 'id = ?', whereArgs: [visitId]);
      if (row.isNotEmpty) {
        final contractId = row.first['contract_id'];
        await txn.rawUpdate('UPDATE amc_contracts SET visits_done = visits_done + 1 WHERE id = ?', [contractId]);
      }
    });
  }

  /// Total already recorded in `kme_income` for this contract -- ports
  /// `kme_amc_recorded` (source ~line 41517).
  Future<double> amountRecorded(String contractNo) async {
    final db = await _db;
    final row = await db.rawQuery(
      "SELECT COALESCE(SUM(amount),0) AS s FROM kme_income WHERE kind='AMC' AND ref=?",
      [contractNo],
    );
    return (row.first['s'] as num?)?.toDouble() ?? 0.0;
  }

  /// Records a payment against a contract -- exact port of
  /// `kme_amc_receive` (source ~line 41521-41533): caps at the contract's
  /// remaining (amount - paid_amount), bumps `paid_amount`, and inserts
  /// the `kme_income` row.
  Future<void> receivePayment({
    required String contractNo,
    required double amount,
    required String method,
    required String createdBy,
  }) async {
    final rounded = double.parse(amount.toStringAsFixed(2));
    final db = await _db;
    await db.transaction((txn) async {
      final rows = await txn.query('amc_contracts', where: 'contract_no = ?', whereArgs: [contractNo]);
      if (rows.isEmpty) {
        throw ArgumentError('Contract not found');
      }
      final r = rows.first;
      final total = (r['amount'] as num?)?.toDouble() ?? 0;
      final paid = (r['paid_amount'] as num?)?.toDouble() ?? 0;
      final limit = total - paid;
      if (rounded <= 0 || rounded > double.parse(limit.toStringAsFixed(2)) + 0.005) {
        throw ArgumentError('Maximum ${limit < 0 ? 0 : limit.toStringAsFixed(2)} can be received.');
      }
      final now = DateTime.now();
      String two(int v) => v.toString().padLeft(2, '0');
      final dateStr = '${now.year}-${two(now.month)}-${two(now.day)}';
      await txn.insert('kme_income', {
        'date': dateStr,
        'kind': 'AMC',
        'ref': contractNo,
        'party': r['client_name'],
        'phone': r['client_phone'],
        'amount': rounded,
        'method': method,
        'note': '',
        'created_by': createdBy,
      });
      await txn.update(
        'amc_contracts',
        {'paid_amount': double.parse((paid + rounded).toStringAsFixed(2))},
        where: 'contract_no = ?',
        whereArgs: [contractNo],
      );
    });
  }
}
