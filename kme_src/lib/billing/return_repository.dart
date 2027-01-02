import '../common/ledger.dart';
import '../common/party_due.dart';
import 'package:sqflite/sqflite.dart';

import '../accounting/gl_repository.dart';
import '../db/database_helper.dart';
import '../inventory/product_repository.dart';

class ReturnableLine {
  final String productId;
  final String name;
  final String barcode;
  final double soldQty;
  final double alreadyReturnedQty;
  final double unitPrice;
  double get remainingQty => (soldQty - alreadyReturnedQty).clamp(0, double.infinity);
  const ReturnableLine({
    required this.productId,
    required this.name,
    required this.barcode,
    required this.soldQty,
    required this.alreadyReturnedQty,
    required this.unitPrice,
  });
}

class ReturnInvoice {
  final String billNo;
  final String date;
  final String customerName;
  final String customerPhone;
  final double total;
  final double vatAmount;
  final String status;
  final List<ReturnableLine> lines;
  const ReturnInvoice({
    required this.billNo,
    required this.date,
    required this.customerName,
    required this.customerPhone,
    required this.total,
    required this.vatAmount,
    required this.status,
    required this.lines,
  });
}

class ReturnLineRequest {
  final String productId;
  final double qty;
  const ReturnLineRequest(this.productId, this.qty);
}

/// The refund-mode labels this v1 supports -- the same wording
/// desktop's own combobox uses (source ~line 34641-34643), minus
/// "Adjust Against Customer Due" and "Store Credit / Wallet" (see the
/// SCOPE LIMIT note on [ReturnRepository]).
const List<String> kReturnRefundModes = [
  'Cash Refund',
  'Bank Refund',
  'bKash Refund',
  'Nagad Refund',
  'Rocket Refund',
  'Card Refund',
  'Cheque Refund',
];

/// Mobile port of kme.py's Sales Return / Refund engine (source
/// ~line 34572-34906, `open_sales_return_manager` / `process_return`,
/// plus GL posting `kme_post_return_gl` ~line 11106).
///
/// SCOPE LIMIT (documented deliberately, same pattern as every other
/// narrowed module in this port): desktop's return manager supports
/// THREE refund destinations (straight cash/bank refund, "Adjust
/// Against Customer Due", and "Store Credit / Wallet"), plus a
/// per-serial return picker dialog (`kme_pick_return_serials`) so the
/// user can choose exactly which of several sold serials came back.
/// This v1 supports only the common case: a straight refund paid out
/// via a cash/bank/MFS channel (the channel chosen maps through
/// `GlRepository.payAcct`, same mapping as everywhere else in this
/// port). "Adjust Against Due" and "Store Credit / Wallet" refund
/// modes are NOT built here -- a real but separate follow-on, since
/// they need a live-due lookup and a store-credit ledger decision this
/// pass doesn't make. Serial restoration uses the exact FIFO
/// fallback desktop itself already uses whenever the user skips the
/// serial picker (oldest-sold-first, by id), not a shortcut invented
/// for mobile. Restock mode is always SELLABLE (back to live stock);
/// the "mark as damaged/quarantine" option on desktop is left out.
///
/// What IS a full, faithful port: the money math. Per-item return qty
/// is revalidated against sold-minus-already-returned INSIDE the same
/// transaction as the write (protects against a stale screen), stock
/// is restocked batch-by-batch in the same original sold-batch order
/// desktop uses (so FIFO cost history stays accurate), and the GL
/// entry is the same four-to-five-line reversal: Dr 4110 (revenue)
/// and Dr 2110 (VAT, pro-rated by this sale's own vat/total ratio) for
/// the refunded amount, Cr the refund channel's cash/bank account,
/// and Dr 1310 / Cr 5110 (inventory back / COGS reversed) for the real
/// batch cost of whatever was actually restocked -- all inside ONE
/// transaction, so a return is never half-written.
class ReturnRepository {
  Future<Database> get _db async => DatabaseHelper.instance.database;
  final _productRepo = ProductRepository();

  Future<ReturnInvoice?> findInvoice(String billNo) async {
    final db = await _db;
    final saleRows = await db.query('sales', where: 'bill_no = ?', whereArgs: [billNo], limit: 1);
    if (saleRows.isEmpty) return null;
    final sale = saleRows.first;

    final soldRows = await db.rawQuery(
      '''SELECT product_id, MAX(name) AS name, MAX(barcode) AS barcode,
                SUM(qty) AS sold_qty, SUM(line_total) AS sold_total
         FROM sales_details WHERE bill_no = ? GROUP BY product_id''',
      [billNo],
    );
    final returnedRows = await db.rawQuery(
      '''SELECT i.product_id, SUM(i.qty) AS done
         FROM sales_return_items i JOIN sales_returns r ON r.id = i.return_id
         WHERE r.original_bill_no = ? GROUP BY i.product_id''',
      [billNo],
    );
    final returnedByProduct = {for (final r in returnedRows) r['product_id'] as String: (r['done'] as num?)?.toDouble() ?? 0};

    final lines = soldRows.map((r) {
      final pid = r['product_id'] as String;
      final soldQty = (r['sold_qty'] as num?)?.toDouble() ?? 0;
      final soldTotal = (r['sold_total'] as num?)?.toDouble() ?? 0;
      return ReturnableLine(
        productId: pid,
        name: (r['name'] as String?) ?? pid,
        barcode: (r['barcode'] as String?) ?? '',
        soldQty: soldQty,
        alreadyReturnedQty: returnedByProduct[pid] ?? 0,
        unitPrice: soldQty > 0 ? soldTotal / soldQty : 0,
      );
    }).where((l) => l.remainingQty > 0.004).toList();

    return ReturnInvoice(
      billNo: sale['bill_no'] as String,
      date: (sale['date'] as String?) ?? '',
      customerName: (sale['customer_name'] as String?) ?? '',
      customerPhone: (sale['customer_phone'] as String?) ?? '',
      total: (sale['total'] as num?)?.toDouble() ?? 0,
      vatAmount: (sale['vat_amount'] as num?)?.toDouble() ?? 0,
      status: (sale['status'] as String?) ?? 'Completed',
      lines: lines,
    );
  }

  /// Port of `kme_refund_channel`: desktop stores the full UI label
  /// ("Cash Refund", "bKash Refund", ...) in `sales_returns.refund_mode`
  /// for reporting, but the actual cash/bank GL account is picked from
  /// just the channel word, with the " Refund" suffix stripped first.
  static String _refundChannel(String refundMode) => refundMode.replaceAll(RegExp(r'\s*Refund\s*$', caseSensitive: false), '').trim();

  /// Port of `kme_next_return_no`: `RET-{YYYYMM}-{seq:04d}`, probing
  /// for a free number the same way (collision loop), scoped off
  /// `MAX(id)` the same way desktop seeds its starting guess.
  Future<String> _nextReturnNo(DatabaseExecutor txn, DateTime now) async {
    final maxIdRow = await txn.rawQuery('SELECT COALESCE(MAX(id), 0) AS mx FROM sales_returns');
    var n = ((maxIdRow.first['mx'] as int?) ?? 0) + 1;
    final yyyymm = '${now.year.toString().padLeft(4, '0')}${now.month.toString().padLeft(2, '0')}';
    while (true) {
      final cand = 'RET-$yyyymm-${n.toString().padLeft(4, '0')}';
      final exists = await txn.query('sales_returns', where: 'return_no = ?', whereArgs: [cand], limit: 1);
      if (exists.isEmpty) return cand;
      n++;
    }
  }

  Future<String> processReturn({
    required String originalBillNo,
    required List<ReturnLineRequest> lines,
    required String refundMode,
  }) async {
    final db = await _db;
    final now = DateTime.now();
    final dateStr =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final nowIso = now.toIso8601String();

    return db.transaction<String>((txn) async {
      final saleRows = await txn.query('sales', where: 'bill_no = ?', whereArgs: [originalBillNo], limit: 1);
      if (saleRows.isEmpty) throw Exception('Original invoice not found.');
      final sale = saleRows.first;
      if ((sale['status'] as String?) == 'Cancelled') {
        throw Exception('Original invoice is cancelled.');
      }
      final customerName = (sale['customer_name'] as String?) ?? '';
      final customerPhone = (sale['customer_phone'] as String?) ?? '';
      final saleTotal = (sale['total'] as num?)?.toDouble() ?? 0;
      final saleVat = (sale['vat_amount'] as num?)?.toDouble() ?? 0;
      final vatRatio = saleTotal > 0 && saleVat > 0 ? saleVat / saleTotal : 0.0;

      // Revalidate every requested line fresh, inside this transaction
      // (same reason desktop does it under the write lock: the screen
      // the user is looking at may be stale).
      final resolvedLines = <({String productId, String name, String barcode, double qty, double unitPrice})>[];
      final seen = <String>{};
      for (final req in lines) {
        if (seen.contains(req.productId) || !req.qty.isFinite || req.qty <= 0) {
          throw Exception('Invalid or duplicate product quantity.');
        }
        seen.add(req.productId);
        final soldRow = (await txn.rawQuery(
          'SELECT MAX(name) AS name, MAX(barcode) AS barcode, COALESCE(SUM(qty),0) AS q, COALESCE(SUM(line_total),0) AS t FROM sales_details WHERE bill_no = ? AND product_id = ?',
          [originalBillNo, req.productId],
        )).first;
        final soldQty = (soldRow['q'] as num?)?.toDouble() ?? 0;
        final soldTotal = (soldRow['t'] as num?)?.toDouble() ?? 0;
        final doneRow = (await txn.rawQuery(
          '''SELECT COALESCE(SUM(i.qty),0) AS d FROM sales_return_items i JOIN sales_returns r ON r.id = i.return_id
             WHERE r.original_bill_no = ? AND i.product_id = ?''',
          [originalBillNo, req.productId],
        )).first;
        final alreadyDone = (doneRow['d'] as num?)?.toDouble() ?? 0;
        if (req.qty > soldQty - alreadyDone + 0.00001) {
          throw Exception('Return exceeds remaining recorded invoice quantity for ${req.productId}. Refresh the invoice.');
        }
        final unit = soldQty > 0 ? soldTotal / soldQty : 0.0;
        resolvedLines.add((
          productId: req.productId,
          name: (soldRow['name'] as String?) ?? req.productId,
          barcode: (soldRow['barcode'] as String?) ?? '',
          qty: req.qty,
          unitPrice: unit,
        ));
      }
      if (resolvedLines.isEmpty) throw Exception('Select at least one item/qty to return.');

      final refundTotal = double.parse(
        resolvedLines.fold<double>(0, (s, r) => s + r.qty * r.unitPrice).toStringAsFixed(2),
      );

      final retNo = await _nextReturnNo(txn, now);
      final rid = await txn.insert('sales_returns', {
        'return_no': retNo,
        'date': dateStr,
        'original_bill_no': originalBillNo,
        'customer_name': customerName,
        'customer_phone': customerPhone,
        'subtotal': refundTotal,
        'refund_amount': refundTotal,
        'refund_mode': refundMode,
        'adjust_due_amount': 0,
        'store_credit_amount': 0,
        'note': 'Invoice-linked return',
        'created_by': 'mobile',
        'created_at': nowIso,
      });

      double costTotalSum = 0;
      for (final r in resolvedLines) {
        final lineTotal = double.parse((r.qty * r.unitPrice).toStringAsFixed(2));

        final batchRows = await txn.rawQuery(
          '''SELECT batch_id, SUM(qty) AS sold_qty, SUM(qty*cost_price)/NULLIF(SUM(qty),0) AS avg_cost
             FROM sales_details WHERE bill_no = ? AND product_id = ? GROUP BY batch_id ORDER BY MIN(id)''',
          [originalBillNo, r.productId],
        );
        final returnedByBatchRows = await txn.rawQuery(
          '''SELECT i.batch_id AS batch_id, SUM(i.qty) AS done FROM sales_return_items i
             JOIN sales_returns h ON h.id = i.return_id
             WHERE h.original_bill_no = ? AND i.product_id = ? AND h.id != ? GROUP BY i.batch_id''',
          [originalBillNo, r.productId, rid],
        );
        final returnedByBatch = {
          for (final row in returnedByBatchRows) row['batch_id'] as int?: (row['done'] as num?)?.toDouble() ?? 0,
        };

        var remaining = r.qty;
        for (final b in batchRows) {
          if (remaining <= 0.00001) break;
          final batchId = b['batch_id'] as int?;
          final soldQtyInBatch = (b['sold_qty'] as num?)?.toDouble() ?? 0;
          final avgCost = (b['avg_cost'] as num?)?.toDouble() ?? 0;
          final already = returnedByBatch[batchId] ?? 0;
          final take = remaining < (soldQtyInBatch - already) ? remaining : (soldQtyInBatch - already);
          if (take <= 0) continue;
          if (batchId != null) {
            final batchExists = await txn.query('product_batches', where: 'batch_id = ?', whereArgs: [batchId], limit: 1);
            if (batchExists.isEmpty) {
              throw Exception('Original batch missing; restore its history before accepting this return.');
            }
          }
          final costTotal = double.parse((take * avgCost).toStringAsFixed(4));
          await txn.insert('sales_return_items', {
            'return_id': rid,
            'return_no': retNo,
            'product_id': r.productId,
            'batch_id': batchId,
            'barcode': r.barcode,
            'name': r.name,
            'qty': take,
            'unit_price': r.unitPrice,
            'line_total': double.parse((take * r.unitPrice).toStringAsFixed(4)),
            'restock_mode': 'SELLABLE',
            'reason': 'Customer return',
            'cost_total': costTotal,
          });
          if (batchId != null) {
            await txn.rawUpdate('UPDATE product_batches SET qty_remaining = qty_remaining + ? WHERE batch_id = ?', [take, batchId]);
          }
          costTotalSum += costTotal;
          remaining -= take;
        }
        if (remaining > 0.00001) {
          throw Exception('Original sold batch quantities do not reconcile; return rolled back.');
        }

        // Restore the oldest-sold serials for this product on this bill
        // back to IN_STOCK -- the same fallback desktop itself uses
        // whenever the user skips its per-serial return picker.
        final retCount = r.qty.round().clamp(1, 1 << 30);
        final soldSerials = await txn.query(
          'product_serials',
          where: "sale_bill_no = ? AND product_id = ? AND status = 'SOLD'",
          whereArgs: [originalBillNo, r.productId],
          orderBy: 'id ASC',
          limit: retCount,
        );
        for (final s in soldSerials) {
          await txn.update(
            'product_serials',
            {'status': 'IN_STOCK', 'sale_bill_no': '', 'notes': '${(s['notes'] as String?) ?? ''} | Restocked $retNo'},
            where: 'id = ?',
            whereArgs: [s['id']],
          );
        }

        await _productRepo.syncStockFromBatches(txn, r.productId);
      }

      final vatOnReturn = double.parse((refundTotal * vatRatio).toStringAsFixed(2));
      final base = double.parse((refundTotal - vatOnReturn).toStringAsFixed(2));
      costTotalSum = double.parse(costTotalSum.toStringAsFixed(2));

      await GlRepository().postWithExecutor(
        txn,
        jdate: dateStr,
        srcType: 'RETURN',
        srcNo: retNo,
        description: 'Sales return $retNo of $originalBillNo',
        lines: [
          GlLineInput(accountCode: '4110', debit: base, memo: 'Sales return - revenue reversal'),
          if (vatOnReturn > 0.004) GlLineInput(accountCode: '2110', debit: vatOnReturn, memo: 'Sales return - VAT reversal'),
          if (refundTotal > 0.004) GlLineInput(accountCode: GlRepository.payAcct(_refundChannel(refundMode)), credit: refundTotal, memo: 'Refund paid'),
          if (costTotalSum > 0.004) GlLineInput(accountCode: '1310', debit: costTotalSum, memo: 'Stock returned to shelf (cost)'),
          if (costTotalSum > 0.004) GlLineInput(accountCode: '5110', credit: costTotalSum, memo: 'COGS reversed on return'),
        ],
        createdBy: 'mobile',
        note: 'return ${refundTotal.toStringAsFixed(2)}',
      );

      await logLedger(txn, entryType: 'SALES_RETURN', refNo: retNo, partyType: 'customer', partyName: customerName, partyPhone: customerPhone,
          credit: refundTotal, method: refundMode, note: 'Return against $originalBillNo', meta: {'original_bill': originalBillNo});
      if (customerPhone.isNotEmpty || customerName.trim().isNotEmpty) {
        await kmeSyncClientDue(txn, phone: customerPhone, name: customerName);
      }
      return retNo;
    });
  }
}
