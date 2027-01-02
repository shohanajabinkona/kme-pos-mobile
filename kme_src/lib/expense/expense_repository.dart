import 'package:sqflite/sqflite.dart';
import '../common/date_range.dart';

import '../accounting/gl_repository.dart';
import '../db/database_helper.dart';

class ExpenseRow {
  final int id;
  final String voucherNo;
  final String date;
  final String category;
  final double amount;
  final String paymentMethod;
  final String payee;
  final String description;
  const ExpenseRow({
    required this.id,
    required this.voucherNo,
    required this.date,
    required this.category,
    required this.amount,
    required this.paymentMethod,
    required this.payee,
    required this.description,
  });
}

/// Mobile port of kme.py's Expense Voucher subsystem (source ~line
/// 9460-9500, `kme_expense_next_voucher` / `kme_expense_upsert` /
/// `kme_expense_sync_payments`, plus GL posting `kme_post_expense_gl`
/// ~line 11152).
///
/// SCOPE LIMIT (documented deliberately, same pattern as Billing/GRN/
/// Due-collection elsewhere in this port): desktop's expense voucher is
/// a two-step ACCRUAL system -- a voucher first posts Dr 5310 (+ VAT
/// split) / Cr 2220 Expense Payable, and the actual cash movement
/// happens later and separately via `kme_expense_pay_due`'s EXPPAY
/// payment flow, with `status` moving Unpaid -> Partial -> Paid and a
/// `voided`/recurring lifecycle on top. This mobile v1 only supports
/// the common case a single-till phone app actually needs: a voucher
/// that is paid in full, in cash/bank/MFS, at the moment it's entered.
/// So here the GL posting collapses desktop's two steps into ONE
/// cash-basis entry (Dr 5310 Operating Expenses / Cr the cash-or-bank
/// control account for the chosen payment method), skipping the 2220
/// Payable intermediate account entirely, no VAT split, and no void/
/// partial-payment/recurring tracking. If a future phase needs
/// Unpaid/Partial vouchers (vendor bills owed but not yet paid), that
/// is a separate, larger feature to build on top of this -- same
/// boundary already documented for Billing ("posts only through
/// Reconciliation") and GRN.
///
/// Voucher numbering mirrors `kme_expense_next_voucher` exactly:
/// `EXP-{YYMM}-{seq:03d}`, sequence reset every calendar month (NOT the
/// one-off `EXP-{id:05d}` desktop only ever used as a legacy-row
/// migration fallback).
class ExpenseRepository {
  Future<Database> get _db async => DatabaseHelper.instance.database;

  Future<List<String>> categories() async {
    final db = await _db;
    final rows = await db.query('expense_categories', where: 'active = 1', orderBy: 'name');
    return rows.map((r) => r['name'] as String).toList();
  }

  Future<List<ExpenseRow>> list({int limit = 200, String? from, String? to, String? q}) async {
    final db = await _db;
    final where = <String>[];
    final args = <Object?>[];
    addDateRange(where, args, 'date', from, to);
    if (q != null && q.trim().isNotEmpty) {
      where.add('(voucher_no LIKE ? OR category LIKE ? OR payee LIKE ? OR description LIKE ?)');
      args.addAll(List.filled(4, '%${q.trim()}%'));
    }
    final rows = await db.query('expenses', where: where.isEmpty ? null : where.join(' AND '), whereArgs: args.isEmpty ? null : args, orderBy: 'id DESC', limit: limit);
    return rows
        .map((r) => ExpenseRow(
              id: r['id'] as int,
              voucherNo: (r['voucher_no'] as String?) ?? '',
              date: (r['date'] as String?) ?? '',
              category: (r['category'] as String?) ?? '',
              amount: (r['amount'] as num?)?.toDouble() ?? 0,
              paymentMethod: (r['payment_method'] as String?) ?? '',
              payee: (r['payee'] as String?) ?? '',
              description: (r['description'] as String?) ?? '',
            ))
        .toList();
  }

  /// Port of `kme_expense_next_voucher`: `EXP-{YYMM}-{seq:03d}`, where
  /// seq restarts at 1 every calendar month -- found by taking
  /// MAX(numeric suffix) of existing vouchers sharing this month's
  /// `EXP-{YYMM}-` prefix and adding 1.
  Future<String> _nextVoucherNo(DatabaseExecutor txn, DateTime now) async {
    final yymm = '${(now.year % 100).toString().padLeft(2, '0')}${now.month.toString().padLeft(2, '0')}';
    final prefix = 'EXP-$yymm-';
    final rows = await txn.rawQuery(
      "SELECT MAX(CAST(SUBSTR(voucher_no, ?) AS INTEGER)) AS mx FROM expenses WHERE voucher_no LIKE ?",
      [prefix.length + 1, '$prefix%'],
    );
    final mx = (rows.first['mx'] as int?) ?? 0;
    final seq = mx + 1;
    return '$prefix${seq.toString().padLeft(3, '0')}';
  }

  /// Creates a fully-paid expense voucher: inserts `expenses`, mirrors
  /// `kme_expense_sync_payments`'s auto payment row into
  /// `expense_payments` (notes='AUTO', source='AUTO'), and posts one
  /// cash-basis GL entry -- all inside a single transaction, same
  /// "never post half of it" guarantee as every other GL-posting
  /// source in this port.
  Future<String> add({
    required String category,
    required double amount,
    required String paymentMethod,
    String payee = '',
    String description = '',
    String refNo = '',
  }) async {
    final db = await _db;
    final now = DateTime.now();
    final dateStr =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final nowIso = now.toIso8601String();
    final amt = double.parse(amount.toStringAsFixed(2));

    return db.transaction<String>((txn) async {
      final voucherNo = await _nextVoucherNo(txn, now);

      final expenseId = await txn.insert('expenses', {
        'date': dateStr,
        'category': category,
        'amount': amt,
        'payment_method': paymentMethod,
        'description': description,
        'voucher_no': voucherNo,
        'payee': payee,
        'ref_no': refNo,
        'base_amount': amt,
        'tax_amount': 0,
        'status': 'Paid',
        'paid_amount': amt,
        'recurring': 'No',
        'voided': 0,
        'created_at': nowIso,
        'updated_at': nowIso,
        'source': 'USER',
      });

      await txn.insert('expense_payments', {
        'expense_id': expenseId,
        'date': dateStr,
        'amount': amt,
        'method': paymentMethod,
        'ref': refNo,
        'notes': 'AUTO',
        'source': 'AUTO',
      });

      if (amt > 0.004) {
        await GlRepository().postWithExecutor(
          txn,
          jdate: dateStr,
          srcType: 'EXP',
          srcNo: voucherNo,
          description: 'Expense $voucherNo - $category${payee.isNotEmpty ? ' ($payee)' : ''}',
          lines: [
            GlLineInput(accountCode: '5310', debit: amt, memo: category),
            GlLineInput(accountCode: GlRepository.payAcct(paymentMethod), credit: amt, memo: 'Paid via $paymentMethod'),
          ],
          createdBy: 'mobile',
          note: description,
        );
      }

      return voucherNo;
    });
  }
}
