import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';
import 'ds_channel.dart';

/// Isolated Direct Sell money forms (kme.py ds_open_collection_window,
/// advance and expense windows). Nothing here touches the normal sales,
/// accounts or GL tables -- these rows only reach the books through the
/// Reconciliation posting.
class DsBillDue {
  final String billNo, date, name, phone, recon;
  final double total, paid, due, collected;
  DsBillDue(this.billNo, this.date, this.name, this.phone, this.total, this.paid, this.due, this.collected, this.recon);
  double get live {
    final value = double.parse((due - collected).toStringAsFixed(2));
    return value < 0 ? 0 : value;
  }
}

class DsCollectionRow {
  final int id;
  final String date, name, bills, channel, recon;
  final double amount;
  DsCollectionRow(this.id, this.date, this.name, this.amount, this.channel, this.bills, this.recon);
  String get receipt => 'DSC-${date.replaceAll('-', '')}-$id';
}

class DsAdvanceRow {
  final int id;
  final String date, name, phone, channel, status, note, recon;
  final double amount, applied;
  DsAdvanceRow(this.id, this.date, this.name, this.phone, this.amount, this.applied, this.channel, this.status, this.note, this.recon);
  double get open => amount - applied;
}

class DsExpenseRow {
  final int id;
  final String date, category, channel, note, recon;
  final double amount;
  DsExpenseRow(this.id, this.date, this.category, this.amount, this.channel, this.note, this.recon);
}

class DsMoneyRepository {
  Future<Database> get _db async => DatabaseHelper.instance.database;

  String _today() => DateTime.now().toIso8601String().substring(0, 10);

  Future<List<String>> channels() async {
    final db = await _db;
    final r = await db.rawQuery("SELECT name FROM direct_sell_channels WHERE COALESCE(is_active,1)=1 ORDER BY COALESCE(sort,0), id");
    final out = [for (final x in r) '${x['name']}'.trim()].where((s) => s.isNotEmpty).toList();
    return out.isEmpty ? ['Cash', 'bKash', 'Nagad', 'Rocket', 'Bank'] : out;
  }

  // ---------------- Due collection ----------------
  Future<Map<String, double>> _collectedMap(DatabaseExecutor db) => dsCollectedMap(db);

  /// Direct Sell bills, optionally filtered by name/phone/bill. The default
  /// includes paid and due bills for actions such as Cancel Bill; openBills()
  /// below is the live-due-only view used by collection and FIFO.
  Future<List<DsBillDue>> bills({String q = '', DatabaseExecutor? ex, bool onlyOpen = false}) async {
    final db = ex ?? await _db;
    final cm = await _collectedMap(db);
    final rows = await db.rawQuery(
        "SELECT bill_no, substr(date,1,10) d, COALESCE(customer_name,'') n, COALESCE(customer_phone,'') p, "
        "COALESCE(total,0) t, COALESCE(paid_amount,0) pd, COALESCE(due_amount,0) du, COALESCE(ds_recon_period,'') rp "
        "FROM sales WHERE COALESCE(sale_mode,'STOCK_SELL')='DIRECT_SELL' AND COALESCE(status,'Completed')!='Cancelled' ORDER BY date, id");
    final ql = q.trim().toLowerCase();
    final out = <DsBillDue>[];
    for (final r in rows) {
      final b = DsBillDue('${r['bill_no']}', '${r['d']}', '${r['n']}', '${r['p']}', (r['t'] as num).toDouble(),
          (r['pd'] as num).toDouble(), (r['du'] as num).toDouble(), cm['${r['bill_no']}'] ?? 0, '${r['rp']}');
      if (onlyOpen && b.live <= 0.004) continue;
      if (ql.isNotEmpty && !b.name.toLowerCase().contains(ql) && !b.phone.toLowerCase().contains(ql) && !b.billNo.toLowerCase().contains(ql)) continue;
      out.add(b);
    }
    return out;
  }

  /// Open Direct Sell bills (live due > 0).
  Future<List<DsBillDue>> openBills({String q = '', DatabaseExecutor? ex}) =>
      bills(q: q, ex: ex, onlyOpen: true);

  Future<double> advanceOpenFor(String phone, {DatabaseExecutor? ex}) async {
    final db = ex ?? await _db;
    final rows = await db.rawQuery(
        "SELECT amount, COALESCE(applied,0) ap FROM direct_sell_advances "
        "WHERE customer_phone=? AND COALESCE(status,'Open')='Open' AND COALESCE(ds_recon_period,'')=''", [phone]);
    var total = 0.0;
    for (final r in rows) {
      final open = (r['amount'] as num).toDouble() - (r['ap'] as num).toDouble();
      if (open > 0) total += open;
    }
    return double.parse(total.toStringAsFixed(4));
  }

  /// Consume advances oldest-first for a collection. Apply to Bill supplies
  /// [advanceId] so its validation and the actual update refer to the same
  /// selected row, even when the client has several open advances.
  Future<double> _consumeAdvance(DatabaseExecutor ex, String phone, double amt, {int? advanceId}) async {
    var left = amt;
    var used = 0.0;
    final rows = advanceId == null
        ? await ex.rawQuery(
            "SELECT id, amount, COALESCE(applied,0) ap FROM direct_sell_advances "
            "WHERE customer_phone=? AND COALESCE(status,'Open')='Open' AND COALESCE(ds_recon_period,'')='' ORDER BY date, id",
            [phone])
        : await ex.rawQuery(
            "SELECT id, amount, COALESCE(applied,0) ap FROM direct_sell_advances "
            "WHERE id=? AND customer_phone=? AND COALESCE(status,'Open')='Open' AND COALESCE(ds_recon_period,'')=''",
            [advanceId, phone]);
    for (final r in rows) {
      if (left <= 0.004) break;
      final open = (r['amount'] as num).toDouble() - (r['ap'] as num).toDouble();
      final take = open < left ? open : left;
      if (take <= 0.004) continue;
      final ap = (r['ap'] as num).toDouble() + take;
      final full = ap >= (r['amount'] as num).toDouble() - 0.004;
      await ex.update('direct_sell_advances', {'applied': ap, 'status': full ? 'Closed' : 'Open'}, where: 'id=?', whereArgs: [r['id']]);
      left = double.parse((left - take).toStringAsFixed(4));
      used = double.parse((used + take).toStringAsFixed(4));
    }
    return used;
  }

  Future<double> _releaseAdvance(DatabaseExecutor ex, String phone, double amt) async {
    var left = amt;
    var released = 0.0;
    final rows = await ex.rawQuery(
        "SELECT id, COALESCE(applied,0) ap, amount FROM direct_sell_advances WHERE customer_phone=? AND COALESCE(applied,0)>0 ORDER BY date DESC, id DESC", [phone]);
    for (final r in rows) {
      if (left <= 0.004) break;
      final ap = (r['ap'] as num).toDouble();
      final give = ap < left ? ap : left;
      final next = ap - give;
      final status = next >= (r['amount'] as num).toDouble() - 0.004 ? 'Closed' : 'Open';
      await ex.update('direct_sell_advances', {'applied': next, 'status': status}, where: 'id=?', whereArgs: [r['id']]);
      left -= give;
      released += give;
    }
    return double.parse(released.toStringAsFixed(4));
  }

  /// mode: 'full' (pay each selected bill's whole live due), 'partial' /
  /// 'selected' (spread [amount] over the selected bills in date order).
  /// Returns the receipt number. Throws String on a validation problem.
  Future<String> saveCollection({
    List<DsBillDue> bills = const [],
    required String mode,
    required double amount,
    required String channel,
    String date = '',
    String note = '',
    bool useAdvance = false,
    String query = '',
  }) async {
    if (mode != 'fifo' && bills.isEmpty) throw 'অন্তত একটি Direct Sell ইনভয়েস নির্বাচন করুন।';
    if (mode == 'fifo' && bills.isEmpty && query.trim().isEmpty) {
      throw 'FIFO auto মোডে সার্চ বক্সে ক্লায়েন্টের নাম/মোবাইল দিন, অথবা ইনভয়েস সিলেক্ট করুন।';
    }
    if (!amount.isFinite) throw 'কালেকশনের পরিমাণ বৈধ সংখ্যা হতে হবে।';
    if (bills.map((b) => b.billNo).toSet().length != bills.length) throw 'একই ইনভয়েস দুবার নির্বাচন করা হয়েছে।';
    if (!const {'full', 'partial', 'selected', 'fifo'}.contains(mode)) throw 'কালেকশনের mode বৈধ নয়।';
    final dt = date.isEmpty ? _today() : date;
    final db = await _db;
    late int id;
    await db.transaction((txn) async {
      // The screen's due values are only a hint. Re-read every selected
      // bill and the collections already allocated inside this transaction
      // so a concurrent collection cannot make the live due negative.
      // FIFO without a selection deliberately starts from the searched
      // client's open bills, oldest first, just like desktop v7.57f.
      final fresh = mode == 'fifo' && bills.isEmpty
          ? await openBills(q: query, ex: txn)
          : await openBills(ex: txn);
      final byBill = {for (final b in fresh) b.billNo: b};
      final selected = <DsBillDue>[];
      if (mode == 'fifo' && bills.isEmpty) {
        selected.addAll(fresh);
      } else {
        for (final b in bills) {
          final current = byBill[b.billNo];
          if (current == null) {
            throw '${b.billNo}: লাইভ বাকি নেই অথবা বিল Cancelled হয়েছে।';
          }
          selected.add(current);
        }
      }
      if (selected.isEmpty) throw 'এই সার্চের কোনো open Direct Sell ইনভয়েস মেলেনি।';
      selected.sort((a, b) => a.date == b.date ? a.billNo.compareTo(b.billNo) : a.date.compareTo(b.date));
      final liveSum = selected.fold<double>(0, (s, b) => s + b.live);
      final amt = mode == 'full' ? liveSum : amount;
      if (amt <= 0) throw 'কালেকশনের পরিমাণ ০ হতে পারবে না।';
      if (amt > liveSum + 0.005) {
        throw 'প্রাপ্তি ${amt.toStringAsFixed(2)} নির্বাচিত ইনভয়েসের লাইভ বাকির (${liveSum.toStringAsFixed(2)}) চেয়ে বেশি।';
      }
      final alloc = <Map<String, Object>>[];
      var left = amt;
      for (final b in selected) {
        if (left <= 0.004) break;
        final take = b.live < left ? b.live : left;
        if (take <= 0) continue;
        alloc.add({'bill_no': b.billNo, 'amount': double.parse(take.toStringAsFixed(4))});
        left = double.parse((left - take).toStringAsFixed(4));
      }
      if (left > 0.005) throw '${left.toStringAsFixed(2)} টাকা বরাদ্দ করা যায়নি।';
      final first = selected.first;

      var advUse = 0.0;
      if (useAdvance && first.phone.isNotEmpty) {
        final open = await advanceOpenFor(first.phone, ex: txn);
        advUse = open < amt ? open : amt;
        if (advUse > 0.004) {
          final consumed = await _consumeAdvance(txn, first.phone, advUse);
          if ((consumed - advUse).abs() > 0.004) {
            throw 'অগ্রিম ব্যালেন্স যথেষ্ট নয়।';
          }
        }
      }
      id = await txn.insert('direct_sell_collections', {
        'date': dt,
        'bill_no': selected.length == 1 ? first.billNo : '${selected.length} bills',
        'customer_name': first.name,
        'customer_phone': first.phone,
        'amount': amt,
        'payment_method': dsNormChannel(channel),
        'allocated_json': jsonEncode(alloc),
        'notes': note,
        'created_by': 'mobile',
        'created_at': DateTime.now().toIso8601String(),
        'ds_recon_period': '',
        'cash_part': amt - advUse,
        'advance_part': advUse,
      });
    });
    return 'DSC-${dt.replaceAll('-', '')}-$id';
  }

  Future<List<DsCollectionRow>> collections() async {
    final db = await _db;
    final rows = await db.rawQuery(
        "SELECT id, substr(COALESCE(date,''),1,10) d, COALESCE(bill_no,'') b, COALESCE(customer_name,'') n, COALESCE(amount,0) a, "
        "COALESCE(payment_method,'') pm, COALESCE(allocated_json,'') j, COALESCE(ds_recon_period,'') rp "
        "FROM direct_sell_collections ORDER BY date DESC, id DESC LIMIT 400");
    return [
      for (final r in rows)
        DsCollectionRow(r['id'] as int, '${r['d']}', '${r['n']}', (r['a'] as num).toDouble(), dsNormChannel('${r['pm']}'), _billsText('${r['j']}', '${r['b']}'), '${r['rp']}')
    ];
  }

  String _billsText(String j, String fallback) {
    try {
      final l = (jsonDecode(j) as List).map((a) => '${a['bill_no']}').toList();
      if (l.isNotEmpty) return l.join(', ');
    } catch (_) {}
    return fallback;
  }

  /// Throws String when the collection is already inside a posted period.
  Future<void> deleteCollection(int id) async {
    final db = await _db;
    await db.transaction((txn) async {
      final r = await txn.rawQuery("SELECT COALESCE(ds_recon_period,'') rp, COALESCE(advance_part,0) ap, COALESCE(customer_phone,'') p FROM direct_sell_collections WHERE id=?", [id]);
      if (r.isEmpty) return;
      if ('${r.first['rp']}'.isNotEmpty) throw 'কালেকশন #$id ইতোমধ্যে মীমাংসা-পিরিয়ড \'${r.first['rp']}\'-এ পোস্টেড — মুছা যাবে না।';
      final adv = (r.first['ap'] as num).toDouble();
      if (adv > 0.004) await _releaseAdvance(txn, '${r.first['p']}', adv);
      await txn.delete('direct_sell_collections', where: 'id=?', whereArgs: [id]);
    });
  }

  // ---------------- Advances ----------------
  Future<int> saveAdvance({required String name, required String phone, required double amount, required String channel, String date = '', String note = ''}) async {
    if (phone.trim().isEmpty) throw 'মোবাইল নম্বর দিন।';
    if (amount <= 0) throw 'অগ্রিমের পরিমাণ ০ হতে পারবে না।';
    final db = await _db;
    return db.insert('direct_sell_advances', {
      'date': date.isEmpty ? _today() : date,
      'customer_name': name.trim(),
      'customer_phone': phone.trim(),
      'amount': amount,
      'payment_method': dsNormChannel(channel),
      'applied': 0,
      'note': note,
      'status': 'Open',
      'ds_recon_period': '',
      'created_by': 'mobile',
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<List<DsAdvanceRow>> advances() async {
    final db = await _db;
    final rows = await db.rawQuery(
        "SELECT id, substr(COALESCE(date,''),1,10) d, COALESCE(customer_name,'') n, COALESCE(customer_phone,'') p, COALESCE(amount,0) a, "
        "COALESCE(applied,0) ap, COALESCE(payment_method,'') pm, COALESCE(status,'Open') st, COALESCE(note,'') nt, COALESCE(ds_recon_period,'') rp "
        "FROM direct_sell_advances ORDER BY date DESC, id DESC LIMIT 400");
    return [
      for (final r in rows)
        DsAdvanceRow(r['id'] as int, '${r['d']}', '${r['n']}', '${r['p']}', (r['a'] as num).toDouble(), (r['ap'] as num).toDouble(),
            dsNormChannel('${r['pm']}'), '${r['st']}', '${r['nt']}', '${r['rp']}')
    ];
  }

  Future<void> deleteAdvance(int id) async {
    final db = await _db;
    final r = await db.rawQuery("SELECT COALESCE(ds_recon_period,'') rp, COALESCE(applied,0) ap FROM direct_sell_advances WHERE id=?", [id]);
    if (r.isEmpty) return;
    if ('${r.first['rp']}'.isNotEmpty) throw 'অগ্রিম ইতোমধ্যে পোস্টেড পিরিয়ডে — মুছা যাবে না।';
    if ((r.first['ap'] as num) > 0.004) throw 'এই অগ্রিম কালেকশনে ব্যবহার হয়েছে — আগে কালেকশন মুছুন।';
    await db.delete('direct_sell_advances', where: 'id=?', whereArgs: [id]);
  }

  /// Apply an open advance to one of the same client's Direct Sell bills.
  /// The collection is an advance allocation only: cash_part is zero and the
  /// full amount is recorded in advance_part, as in desktop `Apply to Bill`.
  Future<String> applyAdvance({
    required int advanceId,
    required String billNo,
    required double amount,
    String date = '',
  }) async {
    if (!amount.isFinite || amount <= 0) throw 'অগ্রিমের পরিমাণ বৈধ সংখ্যা হতে হবে।';
    final dt = date.isEmpty ? _today() : date;
    final db = await _db;
    late int collectionId;
    await db.transaction((txn) async {
      final rows = await txn.rawQuery(
          "SELECT id, COALESCE(customer_name,'') n, COALESCE(customer_phone,'') p, COALESCE(amount,0) a, "
          "COALESCE(applied,0) ap, COALESCE(status,'Open') st, COALESCE(ds_recon_period,'') rp "
          "FROM direct_sell_advances WHERE id=?", [advanceId]);
      if (rows.isEmpty) throw 'অগ্রিম পাওয়া যায়নি।';
      final a = rows.first;
      final phone = '${a['p'] ?? ''}';
      final open = (a['a'] as num).toDouble() - (a['ap'] as num).toDouble();
      if ('${a['rp'] ?? ''}'.isNotEmpty || '${a['st'] ?? 'Open'}' != 'Open' || open <= 0.004) {
        throw 'এই অগ্রিম আগেই বসানো/পোস্টেড।';
      }
      final candidates = await openBills(q: billNo, ex: txn);
      final matches = candidates.where((b) => b.billNo == billNo && b.phone == phone).toList();
      if (matches.isEmpty) throw 'এই ক্লায়েন্টের বাকি-সহ কোনো Direct Sell বিল নেই।';
      final live = matches.single.live;
      final limit = open < live ? open : live;
      if (amount > limit + 0.005) {
        throw 'পরিমাণ ০ থেকে ${limit.toStringAsFixed(2)} এর মধ্যে হতে হবে।';
      }
      final consumed = await _consumeAdvance(txn, phone, amount, advanceId: advanceId);
      if ((consumed - amount).abs() > 0.004) throw 'অগ্রিম ব্যালেন্স যথেষ্ট নয়।';
      collectionId = await txn.insert('direct_sell_collections', {
        'date': dt,
        'bill_no': billNo,
        'customer_name': '${a['n'] ?? ''}',
        'customer_phone': phone,
        'amount': double.parse(amount.toStringAsFixed(4)),
        'payment_method': 'Advance',
        'allocated_json': jsonEncode([
          {'bill_no': billNo, 'amount': double.parse(amount.toStringAsFixed(4))},
        ]),
        'notes': 'Advance DSA-$advanceId applied',
        'created_by': 'mobile',
        'created_at': DateTime.now().toIso8601String(),
        'ds_recon_period': '',
        'cash_part': 0,
        'advance_part': double.parse(amount.toStringAsFixed(4)),
      });
    });
    return 'DSC-${dt.replaceAll('-', '')}-$collectionId';
  }

  // ---------------- Expenses ----------------
  Future<List<String>> expenseCategories() async {
    final db = await _db;
    final r = await db.rawQuery("SELECT name FROM direct_sell_exp_categories WHERE COALESCE(is_active,1)=1 ORDER BY COALESCE(sort,0), id");
    final l = [for (final x in r) '${x['name']}'];
    return l.isEmpty ? ['Transport', 'Packaging', 'Courier', 'Commission', 'Other'] : l;
  }

  Future<int> saveExpense({required String category, required double amount, required String channel, String date = '', String note = ''}) async {
    if (category.trim().isEmpty) throw 'খাত লিখুন।';
    if (amount <= 0) throw 'খরচের পরিমাণ ০ হতে পারবে না।';
    final db = await _db;
    return db.insert('direct_sell_expenses', {
      'date': date.isEmpty ? _today() : date,
      'category': category.trim(),
      'amount': amount,
      'payment_method': dsNormChannel(channel),
      'note': note,
      'ds_recon_period': '',
      'created_by': 'mobile',
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<List<DsExpenseRow>> expenses() async {
    final db = await _db;
    final rows = await db.rawQuery(
        "SELECT id, substr(COALESCE(date,''),1,10) d, COALESCE(category,'') c, COALESCE(amount,0) a, COALESCE(payment_method,'') pm, "
        "COALESCE(note,'') nt, COALESCE(ds_recon_period,'') rp FROM direct_sell_expenses ORDER BY date DESC, id DESC LIMIT 400");
    return [
      for (final r in rows)
        DsExpenseRow(r['id'] as int, '${r['d']}', '${r['c']}', (r['a'] as num).toDouble(), dsNormChannel('${r['pm']}'), '${r['nt']}', '${r['rp']}')
    ];
  }

  Future<void> deleteExpense(int id) async {
    final db = await _db;
    final r = await db.rawQuery("SELECT COALESCE(ds_recon_period,'') rp FROM direct_sell_expenses WHERE id=?", [id]);
    if (r.isEmpty) return;
    if ('${r.first['rp']}'.isNotEmpty) throw 'খরচ ইতোমধ্যে পোস্টেড পিরিয়ডে — মুছা যাবে না।';
    await db.delete('direct_sell_expenses', where: 'id=?', whereArgs: [id]);
  }

  // ---------------- Returns / refunds ----------------
  /// Where the returned goods went (kme.py KME_GOODS_ACTIONS). Only recorded
  /// here; stock and vendor effects happen at Reconciliation posting.
  static const goodsActions = {
    'ভেন্ডরকে ফেরত (Return to purchase vendor)': 'VENDOR',
    'মূল স্টকে রাখব (Add to main stock)': 'STOCK',
    'নষ্ট / Damaged (ভেন্ডর নেবে না)': 'DAMAGED',
  };

  Future<List<DsReturnBill>> returnBills({String q = ''}) async {
    final db = await _db;
    final rows = await db.rawQuery(
        "SELECT bill_no, substr(date,1,10) d, COALESCE(customer_name,'') n, COALESCE(customer_phone,'') p, COALESCE(total,0) t "
        "FROM sales WHERE COALESCE(sale_mode,'STOCK_SELL')='DIRECT_SELL' AND COALESCE(status,'Completed')!='Cancelled' ORDER BY date DESC, id DESC");
    final ql = q.trim().toLowerCase();
    return [
      for (final r in rows)
        if (ql.isEmpty || '${r['n']}'.toLowerCase().contains(ql) || '${r['p']}'.contains(ql) || '${r['bill_no']}'.toLowerCase().contains(ql))
          DsReturnBill('${r['bill_no']}', '${r['d']}', '${r['n']}', '${r['p']}', (r['t'] as num).toDouble())
    ];
  }

  Future<List<DsReturnItem>> returnItems(String billNo, {DatabaseExecutor? ex}) async {
    final db = ex ?? await _db;
    final lines = await db.rawQuery(
        "SELECT id, COALESCE(name,'') n, COALESCE(qty,0) q, COALESCE(unit_price,0) up, COALESCE(cost_price,0) cp FROM sales_details WHERE bill_no=? ORDER BY id", [billNo]);
    // Current rows carry the sales_details id, so two lines with the same
    // product/name are returned independently. Keep the name fallback for
    // older rows written before ids were stored in items_json.
    final backById = <int, double>{};
    final backByName = <String, double>{};
    for (final r in await db.rawQuery("SELECT COALESCE(items_json,'') j FROM direct_sell_returns WHERE original_bill_no=?", [billNo])) {
      try {
        for (final it in (jsonDecode('${r['j']}'.isEmpty ? '[]' : '${r['j']}') as List)) {
          final qty = (it['qty'] as num?)?.toDouble() ?? 0;
          final id = (it['id'] as num?)?.toInt();
          if (id != null) {
            backById[id] = (backById[id] ?? 0) + qty;
          } else {
            final name = '${it['name']}';
            backByName[name] = (backByName[name] ?? 0) + qty;
          }
        }
      } catch (_) {}
    }
    return [
      for (final l in lines)
        DsReturnItem(l['id'] as int, '${l['n']}', (l['q'] as num).toDouble(),
            ((l['q'] as num).toDouble() - (backById[l['id'] as int] ?? backByName['${l['n']}'] ?? 0)).clamp(0.0, double.infinity),
            (l['up'] as num).toDouble(), (l['cp'] as num).toDouble())
    ];
  }

  Future<double> liveDue(String billNo, {DatabaseExecutor? ex}) async {
    final db = ex ?? await _db;
    final r = await db.rawQuery("SELECT COALESCE(due_amount,0) d FROM sales WHERE bill_no=?", [billNo]);
    if (r.isEmpty) return 0;
    final cm = await _collectedMap(db);
    final v = (r.first['d'] as num).toDouble() - (cm[billNo] ?? 0);
    return v < 0 ? 0 : double.parse(v.toStringAsFixed(2));
  }

  /// Value of returned lines after the bill's own discount (ds_return_value).
  Future<double> returnValue(String billNo, double gross, {DatabaseExecutor? ex}) async {
    final db = ex ?? await _db;
    final r = await db.rawQuery("SELECT COALESCE(subtotal,0) s, COALESCE(total,0) t FROM sales WHERE bill_no=?", [billNo]);
    if (r.isEmpty || (r.first['s'] as num) <= 0) return double.parse(gross.toStringAsFixed(2));
    return double.parse((gross * (r.first['t'] as num).toDouble() / (r.first['s'] as num).toDouble()).toStringAsFixed(2));
  }

  /// qtys: sales_details id -> return qty. refund <= 0 means "the cash share"
  /// (return value minus what the client still owes). Returns the return no.
  Future<String> saveReturn({
    required String billNo,
    required Map<int, double> qtys,
    required double refund,
    required String channel,
    required String goodsAction,
    String date = '',
    String note = '',
  }) async {
    if (!refund.isFinite) throw 'রিফান্ডের পরিমাণ বৈধ সংখ্যা হতে হবে।';
    for (final entry in qtys.entries) {
      if (!entry.value.isFinite || entry.value < 0) throw 'ফেরত পরিমাণ বৈধ সংখ্যা হতে হবে।';
    }
    final dt = date.isEmpty ? _today() : date;
    final db = await _db;
    late String rno;
    await db.transaction((txn) async {
      // Re-read the bill and all return quantities inside the write
      // transaction. A stale screen must never over-return or write a DS
      // return against an ordinary stock sale.
      final bill = await txn.rawQuery(
          "SELECT COALESCE(customer_name,'') n, COALESCE(customer_phone,'') p, COALESCE(sale_mode,'STOCK_SELL') mode, COALESCE(status,'Completed') st FROM sales WHERE bill_no=? LIMIT 1",
          [billNo]);
      if (bill.isEmpty) throw 'বিল পাওয়া যায়নি।';
      if (bill.first['mode'] != 'DIRECT_SELL') throw 'শুধু Direct Sell বিলে এই রিটার্ন সেভ করা যাবে।';
      if (bill.first['st'] == 'Cancelled') throw 'Cancelled বিলে রিটার্ন সেভ করা যাবে না।';

      final availableItems = await returnItems(billNo, ex: txn);
      final byId = {for (final i in availableItems) i.id: i};
      final items = <DsReturnItem>[];
      for (final entry in qtys.entries) {
        final qty = entry.value;
        if (qty <= 0) continue;
        final item = byId[entry.key];
        if (item == null) throw 'বিলের সাথে মিলে না এমন আইটেম নির্বাচন করা হয়েছে।';
        if (qty > item.avail + 0.0001) {
          throw '${item.name}: ফেরত পরিমাণ ০ থেকে ${item.avail} এর মধ্যে হতে হবে।';
        }
        items.add(item);
      }
      if (items.isEmpty && refund <= 0) throw 'ফেরত আইটেমের পরিমাণ অথবা রিফান্ড টাকা দিন।';

      final gross = items.fold<double>(0, (s, i) => s + qtys[i.id]! * i.price);
      final cost = items.fold<double>(0, (s, i) => s + qtys[i.id]! * i.cost);
      final value = await returnValue(billNo, gross, ex: txn);
      final live = await liveDue(billNo, ex: txn);
      final cashMax = (value - live) < 0 ? 0.0 : double.parse((value - live).toStringAsFixed(2));
      var ref = refund;
      if (ref <= 0) ref = cashMax;
      if (value > 0 && ref > cashMax + 0.01) {
        throw 'বিলে বাকি ${live.toStringAsFixed(2)} আছে। বাকি কাটলে নগদ রিফান্ড সর্বোচ্চ ${cashMax.toStringAsFixed(2)}।';
      }
      final dueAdj = value > 0 ? double.parse(((value - ref).clamp(0.0, live)).toStringAsFixed(2)) : 0.0;

      // MAX(id)+1 plus a collision probe avoids duplicate return numbers
      // after a row has been deleted.
      final maxId = await txn.rawQuery('SELECT COALESCE(MAX(id),0) m FROM direct_sell_returns');
      var sequence = (maxId.first['m'] as int) + 1;
      while (true) {
        final candidate = 'DSR-${dt.replaceAll('-', '')}-$sequence';
        final clash = await txn.query('direct_sell_returns', where: 'return_no=?', whereArgs: [candidate], limit: 1);
        if (clash.isEmpty) {
          rno = candidate;
          break;
        }
        sequence++;
      }
      await txn.insert('direct_sell_returns', {
        'return_no': rno,
        'date': dt,
        'original_bill_no': billNo,
        'customer_name': bill.first['n'],
        'customer_phone': bill.first['p'],
        'refund_amount': ref,
        'refund_mode': dsNormChannel(channel),
        'note': note,
        'items_json': jsonEncode([for (final i in items) {'id': i.id, 'name': i.name, 'qty': qtys[i.id], 'price': i.price, 'cost': i.cost}]),
        'cost_amount': cost,
        'ds_recon_period': '',
        'created_by': 'mobile',
        'created_at': DateTime.now().toIso8601String(),
        'goods_action': goodsActions[goodsAction] ?? goodsAction,
        'due_adjust': dueAdj,
      });
    });
    return rno;
  }

  Future<List<DsReturnRow>> returns() async {
    final db = await _db;
    final rows = await db.rawQuery(
        "SELECT id, COALESCE(return_no,'') rn, substr(COALESCE(date,''),1,10) d, COALESCE(original_bill_no,'') b, COALESCE(customer_name,'') n, "
        "COALESCE(refund_amount,0) a, COALESCE(refund_mode,'') pm, COALESCE(ds_recon_period,'') rp, COALESCE(goods_action,'') ga "
        "FROM direct_sell_returns ORDER BY date DESC, id DESC LIMIT 300");
    return [
      for (final r in rows)
        DsReturnRow(r['id'] as int, '${r['rn']}', '${r['d']}', '${r['b']}', '${r['n']}', (r['a'] as num).toDouble(), dsNormChannel('${r['pm']}'), '${r['rp']}', '${r['ga']}')
    ];
  }

  Future<void> deleteReturn(int id) async {
    final db = await _db;
    final r = await db.rawQuery("SELECT COALESCE(ds_recon_period,'') rp, COALESCE(return_no,'') rn FROM direct_sell_returns WHERE id=?", [id]);
    if (r.isEmpty) return;
    if ('${r.first['rp']}'.isNotEmpty) throw 'রিটার্ন ${r.first['rn']} পিরিয়ড \'${r.first['rp']}\'-এ পোস্টেড — মুছা যাবে না।';
    await db.delete('direct_sell_returns', where: 'id=?', whereArgs: [id]);
  }

  /// Cancel an isolated Direct Sell bill without touching main stock or the
  /// normal client books. Unreconciled collections/returns are voided with it;
  /// advances used by those collections are released again (desktop LIFO).
  Future<Map<String, num>> cancelBill(String billNo, {bool autoVoid = true}) async {
    if (billNo.trim().isEmpty) throw 'বিল খুঁজে পাওয়া যায়নি।';
    final db = await _db;
    late Map<String, num> voided;
    await db.transaction((txn) async {
      final rows = await txn.rawQuery(
          "SELECT COALESCE(sale_mode,'') mode, COALESCE(ds_recon_period,'') rp, COALESCE(status,'') st, COALESCE(total,0) total "
          "FROM sales WHERE bill_no=?", [billNo]);
      if (rows.isEmpty) throw 'বিল পাওয়া যায়নি।';
      final bill = rows.first;
      if (bill['mode'] != 'DIRECT_SELL') throw 'এটি Direct Sell বিল নয় — মূল বিল বাতিলের আলাদা নিয়ম প্রযোজ্য।';
      if (bill['st'] == 'Cancelled') throw 'বিলটি আগেই বাতিল করা হয়েছে।';
      if ('${bill['rp'] ?? ''}'.isNotEmpty) {
        throw 'বিলটি পিরিয়ড \'${bill['rp']}\'-এ POST করা হয়েছে — বাতিল করা যাবে না।';
      }
      voided = <String, num>{'coll': 0, 'ret': 0, 'adv_released': 0.0};
      if (!autoVoid) {
        await txn.update('sales', {'status': 'Cancelled'}, where: 'bill_no=?', whereArgs: [billNo]);
        return;
      }

      final postedReturns = await txn.rawQuery(
          "SELECT COUNT(*) c FROM direct_sell_returns WHERE original_bill_no=? AND COALESCE(ds_recon_period,'')!=''", [billNo]);
      if (((postedReturns.first['c'] as num?)?.toInt() ?? 0) > 0) {
        throw 'বিলের সাথে পোস্টেড রিটার্ন লাগানো আছে — বাতিল করা যাবে না।';
      }
      final collections = await txn.rawQuery(
          "SELECT id, COALESCE(bill_no,'') b, COALESCE(advance_part,0) ap, COALESCE(customer_phone,'') p, "
          "COALESCE(allocated_json,'') j, COALESCE(ds_recon_period,'') rp FROM direct_sell_collections");
      final linked = <Map<String, Object?>>[];
      for (final c in collections) {
        var hit = '${c['b'] ?? ''}' == billNo;
        if (!hit) {
          try {
            final allocated = jsonDecode('${c['j']}'.isEmpty ? '[]' : '${c['j']}');
            if (allocated is List) {
              hit = allocated.any((a) => a is Map && '${a['bill_no'] ?? ''}' == billNo);
            }
          } catch (_) {}
        }
        if (!hit) continue;
        if ('${c['rp'] ?? ''}'.isNotEmpty) {
          throw 'বিলের সাথে পোস্টেড কালেকশন লাগানো আছে — বাতিল করা যাবে না।';
        }
        linked.add(c);
      }
      // Validate every dependent row before the first delete. Any error here
      // rolls back the whole cancellation, including advance releases.
      for (final c in linked) {
        final advance = (c['ap'] as num?)?.toDouble() ?? 0;
        if (advance > 0.004) {
          final released = await _releaseAdvance(txn, '${c['p'] ?? ''}', advance);
          voided['adv_released'] = (voided['adv_released']!.toDouble() + released).toDouble();
        }
        await txn.delete('direct_sell_collections', where: 'id=?', whereArgs: [c['id']]);
        voided['coll'] = voided['coll']! + 1;
      }
      final returns = await txn.rawQuery(
          "SELECT id FROM direct_sell_returns WHERE COALESCE(ds_recon_period,'')='' AND original_bill_no=?", [billNo]);
      for (final r in returns) {
        await txn.delete('direct_sell_returns', where: 'id=?', whereArgs: [r['id']]);
        voided['ret'] = voided['ret']! + 1;
      }
      await txn.update('sales', {'status': 'Cancelled'}, where: 'bill_no=?', whereArgs: [billNo]);
    });
    return voided;
  }
}

class DsReturnBill {
  final String billNo, date, name, phone;
  final double total;
  DsReturnBill(this.billNo, this.date, this.name, this.phone, this.total);
}

class DsReturnItem {
  final int id;
  final String name;
  final double sold, avail, price, cost;
  DsReturnItem(this.id, this.name, this.sold, this.avail, this.price, this.cost);
}

class DsReturnRow {
  final int id;
  final String no, date, bill, name, channel, recon, goods;
  final double amount;
  DsReturnRow(this.id, this.no, this.date, this.bill, this.name, this.amount, this.channel, this.recon, this.goods);
}
