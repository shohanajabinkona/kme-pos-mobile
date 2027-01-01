import '../common/ledger.dart';
import '../common/date_range.dart';
import 'package:sqflite/sqflite.dart';

import '../accounting/gl_repository.dart';
import '../db/database_helper.dart';

class DuePartyRow {
  final String partyKey;
  final String partyName;
  final String partyPhone;
  final double liveDue;
  const DuePartyRow(this.partyKey, this.partyName, this.partyPhone, this.liveDue);
}

/// Reads live due balances straight from `party_due_rollup` -- the
/// table kme.py itself treats as the source of truth for "how much does
/// this customer owe right now" (see kme_live_due_balance() on
/// desktop), which the Phase A triggers (trg_party_due_sales_ins/upd/del,
/// trg_party_due_cdc_*, trg_party_due_ret_*) already keep in sync on
/// every sale / collection / return -- so Phase B doesn't need its own
/// due-tracking logic, just read what the triggers already maintained.
///
/// SCOPE NOTE: opening-balance carry-forward (party_opening_balances,
/// kme_opening_remaining() on desktop) is not folded in here yet -- a
/// brand-new phone install has no opening balances to carry, and this
/// is called out so it isn't mistaken for an oversight once a real
/// migration/import feature exists.
class DueRepository {
  Future<Database> get _db async => DatabaseHelper.instance.database;

  Future<List<DuePartyRow>> listWithDue({String? from, String? to, String q = ''}) async {
    final db = await _db;
    final extra = <String>[];
    final xa = <Object?>[];
    if ((from ?? '').isNotEmpty || (to ?? '').isNotEmpty) {
      final sw = <String>[], sa = <Object?>[];
      addDateRange(sw, sa, 'date', from, to);
      final cond = sw.join(' AND ');
      extra.add('(party_phone IN (SELECT customer_phone FROM sales WHERE $cond) OR party_phone IN (SELECT customer_phone FROM customer_due_collections WHERE $cond))');
      xa..addAll(sa)..addAll(sa);
    }
    if (q.trim().isNotEmpty) {
      extra.add('(party_name LIKE ? OR party_phone LIKE ?)');
      xa.addAll(['%${q.trim()}%', '%${q.trim()}%']);
    }
    final rows = await db.rawQuery('''
      SELECT party_key, party_name, party_phone,
             (invoice_due - collected_amt - due_discount + return_due_adj) AS live_due
      FROM party_due_rollup
      WHERE (invoice_due - collected_amt - due_discount + return_due_adj) > 0.5
      ${extra.isEmpty ? '' : 'AND ' + extra.join(' AND ')}
      ORDER BY live_due DESC
    ''', xa);
    return rows
        .map((r) => DuePartyRow(
              r['party_key'] as String,
              (r['party_name'] as String?) ?? '',
              (r['party_phone'] as String?) ?? '',
              (r['live_due'] as num).toDouble(),
            ))
        .toList();
  }

  /// Records a due collection -- inserts into customer_due_collections,
  /// the SAME table/flow the desktop Due Manager uses, so the Phase A
  /// trg_party_due_cdc_ins trigger updates party_due_rollup.collected_amt
  /// automatically; nothing else needs to touch the rollup directly.
  ///
  /// GL posting (added in the parity-audit pass): exact port of
  /// kme_post_due_gl (source ~line 11214) -- Dr the cash/bank control
  /// account for the payment method (kme_pay_acct), Dr 5210 (Discount
  /// Allowed) if a due_discount was waived, Cr 1210 (Accounts
  /// Receivable) for paid+discount. Runs inside the SAME transaction as
  /// the collection insert, same "never post half of it" guarantee as
  /// SaleRepository/GrnRepository, gated by the VAT profile's
  /// auto_post_gl flag just like the other two sources.
  Future<void> collect({
    required String customerName,
    required String customerPhone,
    required double amount,
    required String paymentMethod,
    String notes = '',
    double dueDiscount = 0,
  }) async {
    final db = await _db;
    final now = DateTime.now();
    final dateStr =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final receiptNo = 'MR-$customerPhone-${now.millisecondsSinceEpoch}';
    final paid = double.parse(amount.toStringAsFixed(2));
    final disc = double.parse(dueDiscount.toStringAsFixed(2));

    await db.transaction((txn) async {
      await txn.insert('customer_due_collections', {
        'receipt_no': receiptNo,
        'date': dateStr,
        'customer_name': customerName,
        'customer_phone': customerPhone,
        'amount_paid': paid,
        'payment_method': paymentMethod,
        'notes': notes,
        'due_discount': disc,
      });

      // keep clients.due_amount roughly in sync for any screen that reads
      // the clients table directly (party_due_rollup stays the source of
      // truth either way, via the trigger above)
      if (customerPhone.isNotEmpty) {
        final rows = await txn.query('clients', where: 'phone = ?', whereArgs: [customerPhone], limit: 1);
        if (rows.isNotEmpty) {
          final prev = (rows.first['due_amount'] as num?)?.toDouble() ?? 0;
          final updated = (prev - paid).clamp(0, double.infinity).toDouble();
          await txn.update('clients', {'due_amount': updated}, where: 'phone = ?', whereArgs: [customerPhone]);
        }
      }

      await logLedger(txn, entryType: 'DUE_COLLECTION', refNo: receiptNo, partyType: 'customer', partyName: customerName, partyPhone: customerPhone,
          credit: paid, dueDelta: -(paid + disc), dueDiscount: disc, method: paymentMethod, note: notes.isEmpty ? 'Due Collection' : notes);

      final lines = <GlLineInput>[
        if (paid > 0.004) GlLineInput(accountCode: GlRepository.payAcct(paymentMethod), debit: paid, memo: 'Due collected - $paymentMethod'),
        if (disc > 0.004) GlLineInput(accountCode: '5210', debit: disc, memo: 'Due settlement discount'),
        GlLineInput(accountCode: '1210', credit: double.parse((paid + disc).toStringAsFixed(2)), memo: 'Customer due cleared'),
      ];
      if (lines.length > 1) {
        await GlRepository().postWithExecutor(
          txn,
          jdate: dateStr,
          srcType: 'DUE',
          srcNo: receiptNo,
          description: 'Due receipt $receiptNo - $customerName',
          lines: lines,
          createdBy: 'mobile',
          note: 'collected ${paid.toStringAsFixed(2)} + waived ${disc.toStringAsFixed(2)}',
        );
      }
    });
  }
}
