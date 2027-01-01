import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';

/// Ports kme.py's `store_credits` mechanism (table source ~line 4381,
/// redemption logic in finalize_sale ~line 9253-9290) -- the balance a
/// customer can spend against a FUTURE bill, created either from a
/// sales return (`store_credit_amount`, not ported on mobile yet -- no
/// Sales Return module exists here at all) or, the piece this class
/// ports, from an **overpayment at checkout** ("advance"): if the
/// amount entered across the payment-method boxes exceeds the bill
/// total, the excess becomes a new Open `store_credits` row
/// (`ADV-{bill_no}`) instead of silently vanishing as unbooked "change"
/// -- this is the mobile repository's retained APK advance-credit path.
/// Desktop's normal checkout UI caps tenders at net plus selected dues and
/// has a final overpayment guard; `capTenders` selects that desktop limit.
///
/// Matching rule: this looks a customer's credit up by PHONE only (the
/// desktop also falls back to matching by bare name when a customer has
/// no phone on file, which is fragile/ambiguous for a quick mobile
/// lookup and is NOT ported here. Mobile therefore refuses an overpayment
/// when the customer has no phone: a named phone-less customer would
/// otherwise receive a credit that no later phone-based checkout can use.
/// This is a mobile safety guard; the exact desktop name-fallback rule is
/// still a separate parity comparison, not a claimed match).
class StoreCreditRepository {
  Future<Database> get _db async => DatabaseHelper.instance.database;

  /// Sum of all Open, positive-balance credits for this phone --
  /// mirrors `_get_open_store_credit` (source ~line 8801).
  Future<double> availableBalance(String phone) async {
    if (phone.trim().isEmpty) return 0.0;
    final db = await _db;
    final rows = await db.rawQuery(
      "SELECT COALESCE(SUM(balance),0) AS s FROM store_credits WHERE status='Open' AND balance>0.001 AND customer_phone=?",
      [phone.trim()],
    );
    return (rows.first['s'] as num?)?.toDouble() ?? 0.0;
  }

  /// Redeems `amount` FIFO (oldest credit first, by id) against this
  /// phone's Open credits -- exact port of finalize_sale's redemption
  /// loop (source ~line 9254-9272), including the same safety check: if
  /// the available balance changed since it was last read (e.g. spent by
  /// another device) and can no longer cover `amount`, this throws
  /// rather than silently under-redeeming, which rolls back the whole
  /// sale -- same "no invoice was saved" guarantee kme.py gives.
  Future<void> redeem(Transaction txn, {required String phone, required double amount, required String billNo}) async {
    if (amount <= 0.001) return;
    var remaining = amount;
    final rows = await txn.query(
      'store_credits',
      columns: ['id', 'balance'],
      where: "status = 'Open' AND balance > 0.001 AND customer_phone = ?",
      whereArgs: [phone],
      orderBy: 'id ASC',
    );
    for (final r in rows) {
      if (remaining <= 0.001) break;
      final bal = (r['balance'] as num?)?.toDouble() ?? 0;
      final take = remaining < bal ? remaining : bal;
      final newBal = (bal - take) < 0 ? 0.0 : (bal - take);
      await txn.update(
        'store_credits',
        {
          'balance': newBal,
          'status': newBal <= 0.001 ? 'Used' : 'Open',
          'used_at': DateTime.now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [r['id']],
      );
      remaining -= take;
    }
    if (remaining > 0.005) {
      throw StateError('Store credit changed elsewhere. Refresh checkout; no invoice was saved.');
    }
  }

  /// Creates a new Open store-credit row from an overpayment -- exact
  /// port of the `_leftover > 0.001` branch (source ~line 9282-9288):
  /// `credit_no` is `ADV-{billNo}`, `original_bill_no` links back to the
  /// bill that generated it.
  Future<void> createAdvance(
    Transaction txn, {
    required String customerName,
    required String phone,
    required double amount,
    required String billNo,
  }) async {
    if (amount <= 0.001) return;
    final now = DateTime.now();
    final dateStr =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    await txn.insert('store_credits', {
      'credit_no': 'ADV-$billNo',
      'date': dateStr,
      'customer_name': customerName,
      'customer_phone': phone,
      'original_bill_no': billNo,
      'amount': amount,
      'balance': amount,
      'status': 'Open',
      'note': 'Advance from excess payment in $billNo',
      'created_at': dateStr,
    });
  }
}
