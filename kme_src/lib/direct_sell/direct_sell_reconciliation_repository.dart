import '../common/ledger.dart';
import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../accounting/gl_repository.dart';
import '../db/database_helper.dart';
import '../inventory/product_repository.dart';
import '../purchase/grn_repository.dart';
import '../vat/vat_profile_repository.dart';
import 'ds_channel.dart';

/// One sold item of the period, to be bought from a vendor on posting
/// ("sale means purchase"): the DS bill never touched stock, so the cost
/// enters the books here as a DS_RECON GRN (batch qty_remaining = 0).
class DsPurchaseRow {
  final String code, name, uom;
  final double qty;
  String vendor;
  double rate;
  int warrantyMonths;
  double paid;
  String method; // 'Due' = nothing paid now
  DsPurchaseRow({required this.code, required this.name, this.uom = 'pcs', required this.qty, this.vendor = '', this.rate = 0, this.warrantyMonths = 0, this.paid = 0, this.method = 'Due'});
  double get total => double.parse((qty * rate).toStringAsFixed(2));
  Map<String, Object?> toJson(String grnNo) => {'code': code, 'name': name, 'qty': qty, 'rate': rate, 'vendor': vendor, 'total': total, 'paid': paid, 'method': method, 'warranty_months': warrantyMonths, 'grn_no': grnNo};
}

/// One month's worth of still-unreconciled Direct Sell bills, computed
/// fresh each time the Reconciliation screen opens -- mirrors the panel
/// kme.py's `ds_open_recon_window` builds before letting the user Post
/// (source ~line 35897 onward). Mobile selects one calendar period at a
/// time and includes older unreconciled activity through its upper bound;
/// this upper-bound carry-forward rule matches desktop `ds_proposal` and is
/// covered by the real-SQLite backlog fixture.
class DsReconProposal {
  final String periodType; // 'MONTH' | 'YEAR'
  final String periodKey; // 'YYYY-MM' or 'YYYY'
  final int billsCount;
  final double finalSales; // net sales = gross - returns (desktop net_sales)
  final double dueOutstanding; // unpaid part of the included bills after later collections
  final List<int> billIds, collIds, retIds, expIds, advIds;
  final double grossSales, paidAtSale, collections, returns, returnsCost, expenses, advReceived, unappliedAdv, estCost, estProfit, cashReceived;
  final String includedMonthsText;
  final Map<String, double> channels; // net money per payment channel
  const DsReconProposal({
    this.periodType = 'MONTH',
    required this.periodKey,
    required this.billsCount,
    required this.finalSales,
    required this.dueOutstanding,
    required this.billIds,
    this.collIds = const [],
    this.retIds = const [],
    this.expIds = const [],
    this.advIds = const [],
    this.grossSales = 0,
    this.paidAtSale = 0,
    this.collections = 0,
    this.returns = 0,
    this.returnsCost = 0,
    this.expenses = 0,
    this.advReceived = 0,
    this.unappliedAdv = 0,
    this.estCost = 0,
    this.estProfit = 0,
    this.cashReceived = 0,
    this.includedMonthsText = '',
    this.channels = const {},
  });
}

class DsReconciliation {
  final int id;
  final String periodKey;
  final double finalSales;
  final double actualCost;
  final double adjExpense;
  final double adjDiscount;
  final double cashReceived;
  final double estProfit;
  final String postedAt;
  const DsReconciliation({
    required this.id,
    required this.periodKey,
    required this.finalSales,
    required this.actualCost,
    required this.adjExpense,
    required this.adjDiscount,
    required this.cashReceived,
    required this.estProfit,
    required this.postedAt,
  });
}

/// Ports kme.py's Direct Sell "Reconciliation Post" -- the ONLY path by
/// which an isolated Direct Sell bill's money ever enters the main
/// books (`direct_sell_reconciliations` schema source ~line 4037; the
/// Post handler source ~line 36190-36260; the actual GL journal built
/// from a posted period, source ~line 38810-38828; the VAT-ratio helper
/// `kme_ds_recon_vat`, source ~line 38688).
///
/// SCOPE NOTE: the desktop's Reconciliation screen is a much larger
/// surface than this -- it lets one posting bundle several months
/// together (`included_months`) and links purchase/GRN rows to the period
/// (`purchase_json`). The mobile implementation keeps the isolated
/// collection/return/expense/advance forms and per-channel `channel_json`,
/// but posts one proposal at a time. Its upper date bound picks up older
/// still-unreconciled activity as backlog, matching desktop `ds_proposal`;
/// the real-SQLite fixture covers that carry-forward rule. Empty purchase
/// lists remain available for non-empty/manual proposals. Posting uses the
/// same 1230 (Direct Sell Clearing) account and balanced-journal structure.
class DirectSellReconciliationRepository {
  final GlRepository gl;
  DirectSellReconciliationRepository({GlRepository? gl}) : gl = gl ?? GlRepository();

  Future<Database> get _db async => DatabaseHelper.instance.database;

  /// The unreconciled Direct Sell bills for one calendar month --
  /// `sale_mode='DIRECT_SELL' AND (ds_recon_period IS NULL OR ='')`,
  /// scoped by the bill's own date. `monthKey` is the plain `YYYY-MM`
  /// the caller is asking about. A previously posted month does not itself
  /// suppress a proposal: new Direct Sell activity can be posted again under
  /// a distinct `period_key`. Null means there is no unreconciled bill,
  /// collection, return, expense or advance through the period's upper bound.
  Future<DsReconProposal?> buildProposal(String key, {String type = 'MONTH'}) async {
    final db = await _db;
    String end;
    if (type == 'YEAR') {
      end = '$key-12-31';
    } else {
      final y = int.parse(key.substring(0, 4)), m = int.parse(key.substring(5, 7));
      final d = DateTime(y, m + 1, 0);
      end = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    }
    double n(Object? v) => (v as num?)?.toDouble() ?? 0;
    final bills = await db.rawQuery(
        "SELECT id, bill_no, substr(date,1,7) mk, COALESCE(total,0) t, COALESCE(paid_amount,0) p, COALESCE(due_amount,0) d, "
        "COALESCE((SELECT SUM(sd.cost_price*sd.qty) FROM sales_details sd WHERE sd.sale_id=sales.id),0) cost "
        "FROM sales WHERE sale_mode='DIRECT_SELL' AND COALESCE(ds_recon_period,'')='' AND COALESCE(status,'Completed')!='Cancelled' "
        "AND substr(date,1,10) <= ? ORDER BY date, id",
        [end]);
    // Use the desktop collection map, including legacy bill_no fallback and
    // return due_adjust, so proposal due and the money forms agree.
    final cm = await dsCollectedMap(db);
    final coll = await db.rawQuery(
        "SELECT id, COALESCE(amount,0) a, COALESCE(advance_part,0) ap FROM direct_sell_collections WHERE COALESCE(ds_recon_period,'')='' AND substr(date,1,10) <= ?", [end]);
    final rets = await db.rawQuery(
        "SELECT id, COALESCE(refund_amount,0) a, COALESCE(cost_amount,0) c, COALESCE(due_adjust,0) d FROM direct_sell_returns WHERE COALESCE(ds_recon_period,'')='' AND substr(date,1,10) <= ?", [end]);
    final exps = await db.rawQuery(
        "SELECT id, COALESCE(amount,0) a FROM direct_sell_expenses WHERE COALESCE(ds_recon_period,'')='' AND substr(date,1,10) <= ?", [end]);
    final advs = await db.rawQuery(
        "SELECT id, COALESCE(amount,0) a, COALESCE(applied,0) ap FROM direct_sell_advances WHERE COALESCE(ds_recon_period,'')='' AND substr(date,1,10) <= ?", [end]);
    if (bills.isEmpty && coll.isEmpty && rets.isEmpty && exps.isEmpty && advs.isEmpty) return null;

    var gross = 0.0, paid = 0.0, dueOut = 0.0, cost = 0.0;
    final months = <String, int>{};
    for (final b in bills) {
      gross += n(b['t']);
      paid += n(b['p']);
      final live = n(b['d']) - (cm['${b['bill_no']}'] ?? 0);
      dueOut += live > 0 ? live : 0;
      cost += n(b['cost']);
      months['${b['mk']}'] = (months['${b['mk']}'] ?? 0) + 1;
    }
    final collCash = coll.fold<double>(0, (s, r) => s + n(r['a']) - n(r['ap']));
    final refunds = rets.fold<double>(0, (s, r) => s + n(r['a']));
    final retCost = rets.fold<double>(0, (s, r) => s + n(r['c']));
    final dueCredit = rets.fold<double>(0, (s, r) => s + n(r['d']));
    final expTot = exps.fold<double>(0, (s, r) => s + n(r['a']));
    final advRec = advs.fold<double>(0, (s, r) => s + n(r['a']));
    final unapplied = advs.fold<double>(0, (s, r) => s + ((n(r['a']) - n(r['ap'])) > 0 ? n(r['a']) - n(r['ap']) : 0));
    final ch = await dsChannelSplit(db, '0000-01-01', end, onlyUnrecon: true);
    final chNet = {for (final e in ch.entries) if (!e.value.empty) e.key: double.parse(e.value.net.toStringAsFixed(2))};
    double r2(double v) => double.parse(v.toStringAsFixed(2));
    final estProfitBills = gross - cost;
    final keys = months.keys.toList()..sort();
    return DsReconProposal(
      periodType: type,
      periodKey: key,
      billsCount: bills.length,
      finalSales: r2(gross - refunds - dueCredit),
      dueOutstanding: r2(dueOut),
      billIds: [for (final b in bills) b['id'] as int],
      collIds: [for (final r in coll) r['id'] as int],
      retIds: [for (final r in rets) r['id'] as int],
      expIds: [for (final r in exps) r['id'] as int],
      advIds: [for (final r in advs) r['id'] as int],
      grossSales: r2(gross),
      paidAtSale: r2(paid),
      collections: r2(collCash),
      returns: r2(refunds + dueCredit),
      returnsCost: r2(retCost),
      expenses: r2(expTot),
      advReceived: r2(advRec),
      unappliedAdv: r2(unapplied),
      estCost: r2(cost - retCost),
      estProfit: r2(estProfitBills - (refunds + dueCredit - retCost) - expTot),
      cashReceived: r2(paid + collCash + advRec - refunds - expTot),
      includedMonthsText: keys.map((k) => '$k (${months[k]} বিল)').join(', '),
      channels: chNet,
    );
  }

  /// Goods that came back (action VENDOR, not yet reconciled) are not purchased.
  Future<Map<String, double>> returnedQty(
    DatabaseExecutor db,
    List<int> billIds, {
    List<int>? returnIds,
  }) async {
    final out = <String, double>{};
    if (billIds.isEmpty || (returnIds != null && returnIds.isEmpty)) return out;
    final qm = List.filled(billIds.length, '?').join(',');
    final codes = <int, String>{
      for (final r in await db.rawQuery('SELECT id, product_id FROM sales_details WHERE sale_id IN ($qm)', billIds)) (r['id'] as int): '${r['product_id']}'
    };
    // A proposal is a snapshot. If the cashier creates another return after
    // opening it, that later return belongs to the next proposal, not to the
    // purchase quantities shown in this one. The optional null form retains
    // the original all-unreconciled-returns behaviour for callers without a
    // proposal snapshot.
    final returnFilter = returnIds == null
        ? ''
        : ' AND id IN (${List.filled(returnIds.length, '?').join(',')})';
    final args = <Object?>[
      ...billIds,
      if (returnIds != null) ...returnIds,
    ];
    final rows = await db.rawQuery(
        "SELECT COALESCE(items_json,'') j FROM direct_sell_returns WHERE COALESCE(ds_recon_period,'')='' AND COALESCE(goods_action,'VENDOR')='VENDOR' "
        "AND original_bill_no IN (SELECT bill_no FROM sales WHERE id IN ($qm))$returnFilter",
        args);
    for (final r in rows) {
      try {
        for (final it in (jsonDecode('${r['j']}'.isEmpty ? '[]' : '${r['j']}') as List)) {
          final c = codes[(it['id'] as num?)?.toInt() ?? 0];
          if (c != null) out[c] = (out[c] ?? 0) + ((it['qty'] as num?)?.toDouble() ?? 0);
        }
      } catch (_) {}
    }
    return out;
  }

  /// The purchase panel's rows: sold qty per stocked item (net of returns),
  /// vendor/rate prefilled from the latest GRN, else the product's buy price.
  Future<List<DsPurchaseRow>> purchaseRows(DsReconProposal p) async {
    final db = await _db;
    if (p.billIds.isEmpty) return [];
    final qm = List.filled(p.billIds.length, '?').join(',');
    final back = await returnedQty(db, p.billIds, returnIds: p.retIds);
    final out = <DsPurchaseRow>[];
    for (final r in await db.rawQuery('SELECT product_id, COALESCE(SUM(qty),0) q FROM sales_details WHERE sale_id IN ($qm) GROUP BY product_id', p.billIds)) {
      final code = '${r['product_id']}';
      final qty = double.parse(((r['q'] as num).toDouble() - (back[code] ?? 0)).toStringAsFixed(4));
      if (code.isEmpty || qty <= 0.0001) continue;
      final pr = await db.rawQuery("SELECT name, COALESCE(uom,'pcs') u, COALESCE(purchase_price,0) bp, COALESCE(warranty_months,0) wm, COALESCE(item_type,'Stocked') it FROM products WHERE code=?", [code]);
      if (pr.isNotEmpty && '${pr.first['it']}' != 'Stocked') continue;
      final last = await db.rawQuery("SELECT h.vendor_name v, i.rate r FROM grn_items i JOIN grn_header h ON h.id=i.grn_id WHERE i.code=? ORDER BY i.id DESC LIMIT 1", [code]);
      final bp = pr.isEmpty ? 0.0 : (pr.first['bp'] as num).toDouble();
      out.add(DsPurchaseRow(
        code: code,
        name: pr.isEmpty ? code : '${pr.first['name']}',
        uom: pr.isEmpty ? 'pcs' : '${pr.first['u']}',
        qty: qty,
        vendor: last.isEmpty ? '' : '${last.first['v']}',
        rate: last.isEmpty ? bp : (last.first['r'] as num).toDouble(),
        warrantyMonths: pr.isEmpty ? 0 : (pr.first['wm'] as num).toInt(),
      ));
    }
    return out;
  }

  /// Desktop validation: a vendor and a rate>0 for every qty>0; paid <= bill.
  static String? validatePurchases(List<DsPurchaseRow> rows) {
    for (final r in rows) {
      if (r.qty <= 0.0001) continue;
      if (r.vendor.trim().isEmpty || r.rate <= 0) return '${r.code} (${r.name}) — ভেন্ডর ও ক্রয় রেট আবশ্যক।';
      if (r.paid > r.total + 0.001) return '${r.code}: ভেন্ডরকে পরিশোধ ${r.paid.toStringAsFixed(2)} > ক্রয় বিল ${r.total.toStringAsFixed(2)}';
      if (r.paid < 0) return '${r.code}: পরিশোধ ঋণাত্মক হতে পারে না';
    }
    return null;
  }

  /// Ports `ds_apply_return_effects`: only now do returned goods touch main
  /// stock / the vendor. DAMAGED = nothing; VENDOR in this period = simply
  /// never purchased; VENDOR from an earlier period = purchase-return credit
  /// against that period's GRN; STOCK = goods go back to main stock.
  Future<void> applyReturnEffects(Transaction txn, int rid, DsReconProposal p, List<Map<String, Object?>> purJson) async {
    if (p.retIds.isEmpty) return;
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final nowS = DateTime.now().toIso8601String();
    final current = p.billIds.toSet();
    final nowByCode = {for (final x in purJson) '${x['code']}': x};
    double stockValue = 0, applied = 0, excess = 0, vatBack = 0;
    final qm = List.filled(p.retIds.length, '?').join(',');
    final rows = await txn.rawQuery("SELECT return_no, original_bill_no, COALESCE(items_json,'') js, COALESCE(goods_action,'VENDOR') act FROM direct_sell_returns WHERE id IN ($qm)", p.retIds);
    for (final r in rows) {
      final action = '${r['act']}', rno = '${r['return_no']}', bill = '${r['original_bill_no']}';
      if (action == 'DAMAGED') continue;
      final head = await txn.rawQuery("SELECT id, COALESCE(ds_recon_period,'') pp FROM sales WHERE bill_no=?", [bill]);
      if (head.isEmpty) continue;
      final inThis = current.contains(head.first['id'] as int);
      if (inThis && action == 'VENDOR') continue;
      var bought = nowByCode;
      if (!inThis) {
        final old = await txn.rawQuery('SELECT purchase_json pj FROM direct_sell_reconciliations WHERE period_key=? AND id<>? ORDER BY id DESC LIMIT 1', [head.first['pp'], rid]);
        bought = {};
        try {
          for (final x in (jsonDecode(old.isEmpty ? '[]' : ('${old.first['pj']}'.isEmpty ? '[]' : '${old.first['pj']}')) as List)) {
            bought['${x['code']}'] = Map<String, Object?>.from(x as Map);
          }
        } catch (_) {}
      }
      List items = [];
      try {
        items = jsonDecode('${r['js']}'.isEmpty ? '[]' : '${r['js']}') as List;
      } catch (_) {}
      for (final it in items) {
        final line = await txn.rawQuery('SELECT product_id, COALESCE(cost_price,0) cp FROM sales_details WHERE id=?', [(it['id'] as num?)?.toInt() ?? 0]);
        final qty = (it['qty'] as num?)?.toDouble() ?? 0;
        if (line.isEmpty || qty <= 0) continue;
        final code = '${line.first['product_id']}';
        final pinfo = bought[code];
        final rate = pinfo != null ? (pinfo['rate'] as num).toDouble() : (line.first['cp'] as num).toDouble();
        Map<String, Object?>? grn;
        if (pinfo != null) {
          final g = await txn.rawQuery("SELECT h.id gid, h.total t, h.vendor_name v, COALESCE((SELECT amount FROM kme_doc_vat k WHERE k.kind='GRN' AND k.doc_id=h.id),0) vt, h.grn_no gn FROM grn_header h WHERE h.grn_no=?", [pinfo['grn_no']]);
          if (g.isNotEmpty) grn = g.first;
        }
        final ratio = grn != null && ((grn['t'] as num).toDouble()) > 0 ? (grn['vt'] as num).toDouble() / (grn['t'] as num).toDouble() : 0.0;
        final gross = double.parse((qty * rate).toStringAsFixed(2));
        if (action == 'STOCK') {
          final prod = await txn.rawQuery("SELECT COALESCE(item_type,'Stocked') it FROM products WHERE code=?", [code]);
          if (prod.isEmpty || '${prod.first['it']}' != 'Stocked' || rate <= 0) continue;
          final netRate = double.parse((rate * (1 - ratio)).toStringAsFixed(4));
          await txn.insert('product_batches', {
            'product_id': code, 'grn_id': 0, 'grn_no': rno, 'batch_barcode': '', 'purchase_date': today, 'purchase_rate': rate,
            'effective_rate': netRate, 'sales_rate': 0, 'qty_in': qty, 'bonus_qty': 0, 'qty_remaining': qty, 'expiry_date': '',
            'note': 'Direct Sell return $rno of $bill', 'created_at': nowS,
          });
          await ProductRepository().syncStockFromBatches(txn, code);
          stockValue += double.parse((qty * netRate).toStringAsFixed(2));
        } else if (grn != null) {
          final gid = grn['gid'] as int;
          final paid = ((await txn.rawQuery('SELECT COALESCE(SUM(amount),0) s FROM grn_payments WHERE grn_id=?', [gid])).first['s'] as num).toDouble();
          final avail = (grn['t'] as num).toDouble() - paid;
          final use = double.parse((gross < (avail < 0 ? 0 : avail) ? gross : (avail < 0 ? 0 : avail)).toStringAsFixed(2));
          final over = double.parse((gross - use).toStringAsFixed(2));
          if (use > 0) {
            await txn.insert('grn_payments', {'grn_id': gid, 'grn_no': grn['gn'], 'date': today, 'amount': use, 'method': 'Due', 'reference': 'RETURN-CREDIT', 'note': 'Purchase return $rno (credit, no cash)', 'created_at': nowS});
            final t = (grn['t'] as num).toDouble() - (paid + use);
            await txn.rawUpdate('UPDATE grn_header SET due_amount=? WHERE id=?', [t < 0 ? 0 : t, gid]);
            await txn.rawUpdate("UPDATE vendors SET due_payable=MAX(0, COALESCE(due_payable,0)-?) WHERE LOWER(TRIM(name))=LOWER(TRIM(?))", [use, grn['v']]);
          }
          if (over > 0) {
            await txn.insert('kme_vendor_credits', {'date': today, 'vendor_name': grn['v'], 'amount': over, 'recon_id': rid});
          }
          applied += use;
          excess += over;
          vatBack += double.parse((gross * ratio).toStringAsFixed(2));
        }
      }
    }
    if (stockValue != 0 || applied != 0 || excess != 0) {
      await txn.insert('kme_ds_return_effects', {'recon_id': rid, 'date': today, 'stock_value': stockValue, 'credit_applied': applied, 'credit_excess': excess, 'vat': vatBack});
    }
  }

  /// `proposal.periodKey` is just the calendar month ('YYYY-MM'); this
  /// picks the actual, DISTINCT `direct_sell_reconciliations.period_key`
  /// this posting will use -- the plain month if nothing has posted
  /// under it yet, else `YYYY-MM#2`, `YYYY-MM#3`, ... (the `UNIQUE
  /// (period_type, period_key)` constraint is what actually enforces
  /// "never the same posting twice"; this just finds the next free slot
  /// so a SECOND posting of leftover bills in an already-posted month
  /// isn't blocked by the first one).
  Future<String> _nextPostingKey(DatabaseExecutor exec, String monthKey, [String type = 'MONTH']) async {
    final plain = await exec.query(
      'direct_sell_reconciliations',
      where: 'period_type = ? AND period_key = ?',
      whereArgs: [type, monthKey],
    );
    if (plain.isEmpty) return monthKey;
    var n = 2;
    while (true) {
      final candidate = '$monthKey#$n';
      final rows = await exec.query(
        'direct_sell_reconciliations',
        where: 'period_type = ? AND period_key = ?',
        whereArgs: [type, candidate],
      );
      if (rows.isEmpty) return candidate;
      n++;
    }
  }

  Future<List<DsReconciliation>> listPosted() async {
    final db = await _db;
    final rows = await db.query('direct_sell_reconciliations', orderBy: 'period_key DESC, id DESC', limit: 200);
    return rows
        .map((r) => DsReconciliation(
              id: r['id'] as int,
              periodKey: r['period_key'] as String? ?? '',
              finalSales: (r['final_sales'] as num?)?.toDouble() ?? 0,
              actualCost: (r['actual_cost'] as num?)?.toDouble() ?? 0,
              adjExpense: (r['adj_expense'] as num?)?.toDouble() ?? 0,
              adjDiscount: (r['adj_discount'] as num?)?.toDouble() ?? 0,
              cashReceived: (r['cash_received'] as num?)?.toDouble() ?? 0,
              estProfit: (r['est_profit'] as num?)?.toDouble() ?? 0,
              postedAt: r['posted_at'] as String? ?? '',
            ))
        .toList();
  }

  /// VAT inside this reconciliation = the VAT ratio of the included
  /// bills, scaled onto whatever `finalSales` the user actually posts
  /// (which may differ slightly from the raw sum if they hand-adjusted
  /// it) -- exact port of `kme_ds_recon_vat`'s formula (source
  /// ~line 38688), including the DS-returns subtraction term when the
  /// proposal contains returns.
  Future<double> _vatForPeriod(DatabaseExecutor exec, List<int> billIds, double finalSales, [List<int> retIds = const []]) async {
    if (billIds.isEmpty && retIds.isEmpty) return 0.0;
    var gross = 0.0, vat = 0.0;
    if (billIds.isNotEmpty) {
      final ph = List.filled(billIds.length, '?').join(',');
      final row = await exec.rawQuery('SELECT COALESCE(SUM(total),0) AS gross, COALESCE(SUM(vat_amount),0) AS vat FROM sales WHERE id IN ($ph)', billIds);
      gross = (row.first['gross'] as num?)?.toDouble() ?? 0;
      vat = (row.first['vat'] as num?)?.toDouble() ?? 0;
    }
    if (retIds.isNotEmpty) {
      final ph = List.filled(retIds.length, '?').join(',');
      final r = await exec.rawQuery(
          'SELECT COALESCE(SUM(d.refund_amount+d.due_adjust),0) AS g, COALESCE(SUM((d.refund_amount+d.due_adjust) * CASE WHEN x.total>0 THEN COALESCE(x.vat_amount,0)/x.total ELSE 0 END),0) AS v '
          'FROM direct_sell_returns d LEFT JOIN sales x ON x.bill_no=d.original_bill_no WHERE d.id IN ($ph)',
          retIds);
      gross -= (r.first['g'] as num?)?.toDouble() ?? 0;
      vat -= (r.first['v'] as num?)?.toDouble() ?? 0;
    }
    if (gross.abs() < 0.005) return double.parse(vat.toStringAsFixed(2));
    return double.parse((finalSales * vat / gross).toStringAsFixed(2));
  }

  /// Posts one period -- inserts the `direct_sell_reconciliations` row
  /// (under its own distinct `period_key`, via `_nextPostingKey`, so
  /// posting the same month a second time for newly-arrived bills is
  /// fine, never a conflict), stamps every included bill's
  /// `ds_recon_period` with that same key (locking it out of any future
  /// proposal, same spirit as kme.py's `UPDATE sales SET
  /// ds_recon_period=?`), and posts one balanced GL journal to account
  /// 1230 -- exact port of the journal-building formula in
  /// `kme_gl_sync`'s Direct Sell reconciliation block (source
  /// ~line 38810-38828): every line's sign is `(debit, credit) =
  /// (max(v,0), max(-v,0))` for a signed amount `v`, and 1230 is the
  /// plug that always makes debit == credit, whichever way the other
  /// lines land.
  Future<void> post({
    required DsReconProposal proposal,
    required double actualCost,
    required double adjExpense,
    required double adjDiscount,
    required double cashReceived,
    required String notes,
    required String createdBy,
    Map<String, double>? channels,
    double? finalSalesOverride,
    List<DsPurchaseRow> purchases = const [],
  }) async {
    // Desktop blocks a proposal with no bills, collections, returns,
    // expenses or advances. A non-empty proposal may still have no purchase
    // rows when actual cost is entered manually.
    final hasActivity = proposal.billIds.isNotEmpty || proposal.collIds.isNotEmpty ||
        proposal.retIds.isNotEmpty || proposal.expIds.isNotEmpty || proposal.advIds.isNotEmpty;
    if (!hasActivity) throw StateError('Empty Direct Sell proposal cannot be posted.');
    final bad = validatePurchases(purchases);
    if (bad != null) throw StateError(bad);
    final numericInputs = <double>[
      actualCost,
      adjExpense,
      adjDiscount,
      cashReceived,
      if (finalSalesOverride != null) finalSalesOverride,
      if (channels != null) ...channels.values,
    ];
    if (numericInputs.any((v) => !v.isFinite)) {
      throw ArgumentError('Reconciliation amounts must be finite numbers.');
    }
    final vatProfile = await VatProfileRepository().load();
    final db = await _db;
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final dateStr = '${now.year}-${two(now.month)}-${two(now.day)}';
    final finalSales = finalSalesOverride ?? proposal.finalSales;
    final chMap = channels == null ? null : {for (final e in channels.entries) if (e.value.abs() > 0.004) dsNormChannel(e.key): e.value};
    if (chMap != null) cashReceived = double.parse(chMap.values.fold<double>(0, (a, b) => a + b).toStringAsFixed(2));
    final profit = double.parse((finalSales - actualCost - adjExpense - adjDiscount).toStringAsFixed(2));

    await db.transaction((txn) async {
      // A proposal is a snapshot. Before writing, prove that none of its
      // rows has been swept into another reconciliation since it was built.
      // This makes a repeated/stale Post roll back instead of double-counting
      // the same bill, collection, return, expense, or advance.
      Future<void> ensureUnposted(String table, List<int> ids) async {
        if (ids.isEmpty) return;
        final placeholders = List.filled(ids.length, '?').join(',');
        final rows = await txn.rawQuery(
            "SELECT id, COALESCE(ds_recon_period,'') rp FROM $table WHERE id IN ($placeholders)",
            ids);
        final byId = <int, String>{
          for (final r in rows) r['id'] as int: "${r['rp']}"
        };
        if (ids.any((id) => !byId.containsKey(id) || byId[id]!.isNotEmpty)) {
          throw StateError('Direct Sell reconciliation rows changed; rebuild the proposal before posting.');
        }
      }

      await ensureUnposted('sales', proposal.billIds);
      await ensureUnposted('direct_sell_collections', proposal.collIds);
      await ensureUnposted('direct_sell_returns', proposal.retIds);
      await ensureUnposted('direct_sell_expenses', proposal.expIds);
      await ensureUnposted('direct_sell_advances', proposal.advIds);

      final postingKey = await _nextPostingKey(txn, proposal.periodKey, proposal.periodType);
      final modified = (finalSales - proposal.finalSales).abs() > 0.004;
      final reconId = await txn.insert('direct_sell_reconciliations', {
        'period_type': proposal.periodType,
        'period_key': postingKey,
        'final_sales': finalSales,
        'actual_cost': double.parse(actualCost.toStringAsFixed(2)),
        'adj_expense': double.parse(adjExpense.toStringAsFixed(2)),
        'adj_discount': double.parse(adjDiscount.toStringAsFixed(2)),
        'cash_received': double.parse(cashReceived.toStringAsFixed(2)),
        'due_outstanding': proposal.dueOutstanding,
        'est_profit': profit,
        'notes': notes,
        'included_months': proposal.includedMonthsText.isEmpty ? proposal.periodKey : proposal.includedMonthsText,
        'channel_json': jsonEncode(chMap ?? {'Cash': cashReceived}),
        'modified': modified ? 1 : 0,
        'proposal_json': jsonEncode({'gross_sales': proposal.grossSales, 'returns': proposal.returns, 'collections': proposal.collections, 'expenses': proposal.expenses, 'adv_received': proposal.advReceived, 'net_sales': proposal.finalSales, 'est_cost': proposal.estCost, 'channels': proposal.channels}),
        'posted_at': '$dateStr ${two(now.hour)}:${two(now.minute)}:${two(now.second)}',
        'posted_by': createdBy,
        'status': 'POSTED',
      });

      if (proposal.billIds.isNotEmpty) {
        final placeholders = List.filled(proposal.billIds.length, '?').join(',');
        await txn.rawUpdate(
          'UPDATE sales SET ds_recon_period = ? WHERE id IN ($placeholders)',
          [postingKey, ...proposal.billIds],
        );
      }

      // Stamp every other piece of activity this period swept up.
      Future<void> stamp(String table, List<int> ids) async {
        if (ids.isEmpty) return;
        await txn.rawUpdate("UPDATE $table SET ds_recon_period = ? WHERE id IN (${List.filled(ids.length, '?').join(',')})", [postingKey, ...ids]);
      }
      await stamp('direct_sell_collections', proposal.collIds);
      await stamp('direct_sell_returns', proposal.retIds);
      await stamp('direct_sell_expenses', proposal.expIds);
      await stamp('direct_sell_advances', proposal.advIds);

      final vat = await _vatForPeriod(txn, proposal.billIds, finalSales, proposal.retIds);
      final base = double.parse((finalSales - vat).toStringAsFixed(2));
      final lines = <GlLineInput>[
        if (chMap != null)
          for (final e in chMap.entries)
            GlLineInput(
              accountCode: GlRepository.payAcct(e.key),
              debit: e.value > 0 ? e.value : 0,
              credit: e.value < 0 ? -e.value : 0,
              memo: 'DS ${e.key}',
            )
        else if (cashReceived.abs() > 0.004)
          GlLineInput(
            accountCode: GlRepository.payAcct('Cash'),
            debit: cashReceived > 0 ? cashReceived : 0,
            credit: cashReceived < 0 ? -cashReceived : 0,
            memo: 'DS cash received',
          ),
        if (adjExpense.abs() > 0.004)
          GlLineInput(
            accountCode: '5310',
            debit: adjExpense > 0 ? adjExpense : 0,
            credit: adjExpense < 0 ? -adjExpense : 0,
            memo: 'DS expense',
          ),
        if (adjDiscount > 0.004) GlLineInput(accountCode: '5210', debit: adjDiscount, memo: 'DS discount'),
        GlLineInput(
          accountCode: '4110',
          debit: base < 0 ? -base : 0,
          credit: base > 0 ? base : 0,
          memo: 'DS sales (net of VAT)',
        ),
        if (vat.abs() > 0.004)
          GlLineInput(accountCode: '2110', debit: vat < 0 ? -vat : 0, credit: vat > 0 ? vat : 0, memo: 'DS output VAT'),
      ];
      final debitSum = lines.fold<double>(0, (s, l) => s + l.debit);
      final creditSum = lines.fold<double>(0, (s, l) => s + l.credit);
      final gap = double.parse((creditSum - debitSum).toStringAsFixed(2));
      lines.add(GlLineInput(
        accountCode: '1230',
        debit: gap > 0 ? gap : 0,
        credit: gap < 0 ? -gap : 0,
        memo: 'DS receivable / advance',
      ));

      final glResult = await gl.postWithExecutor(
        txn,
        jdate: dateStr,
        period: proposal.periodType == 'YEAR' ? '${proposal.periodKey}-12' : proposal.periodKey,
        srcType: 'DSRECON',
        srcNo: 'DSR-$reconId',
        description: 'Direct Sell reconciliation $postingKey',
        lines: lines,
        createdBy: createdBy,
        note: '${proposal.billsCount} bills',
      );
      await logLedger(txn, entryType: 'DIRECT_SELL_RECON', refNo: postingKey, partyType: 'DIRECT_SELL', partyName: 'Direct Sell',
          debit: 0, credit: finalSales, method: 'Reconciliation', note: 'DS reconciliation ${proposal.periodKey}');
      // Purchase impact: GRN (DS_RECON, no stock effect) per sold item, then
      // return effects -- all inside this same transaction.
      final purJson = <Map<String, Object?>>[];
      final grnRepo = GrnRepository(gl: gl);
      for (final r in purchases) {
        if (r.qty <= 0.0001) continue;
        final wm = r.warrantyMonths;
        final g = await grnRepo.save(
          vendorName: r.vendor.trim(), vendorPhone: '', invoiceNo: '', challanNo: '',
          lines: [GrnCartLine(code: r.code, name: r.name, qty: r.qty, rate: r.rate, warrantyMonths: wm, warrantyStart: dateStr)],
          discount: 0, paidAmount: r.paid, date: dateStr, payMethod: r.method == 'Due' ? 'Due' : r.method,
          source: 'DS_RECON', stockEffect: false, reconId: reconId, inTxn: txn, vatProfile: vatProfile,
          note: 'DS-RECON $postingKey',
        );
        purJson.add(r.toJson(g.grnNo));
        if (wm > 0 && proposal.billIds.isNotEmpty) {
          final bq = List.filled(proposal.billIds.length, '?').join(',');
          final sold = await txn.rawQuery(
              "SELECT id, sale_bill_no FROM product_serials WHERE product_id=? AND status='SOLD' AND COALESCE(warranty_start,'')='' AND sale_bill_no IN (SELECT bill_no FROM sales WHERE id IN ($bq))",
              [r.code, ...proposal.billIds]);
          for (final sr in sold) {
            final d = await txn.rawQuery('SELECT MIN(date) d FROM sales WHERE bill_no=?', ['${sr['sale_bill_no']}']);
            final st = ('${d.first['d'] ?? ''}'.length >= 10 ? '${d.first['d']}' : dateStr).substring(0, 10);
            await txn.update('product_serials', {'warranty_start': st, 'warranty_end': GrnRepository.addMonths(st, wm)}, where: 'id=?', whereArgs: [sr['id']]);
          }
        }
      }
      if (purJson.isNotEmpty) {
        await txn.update('direct_sell_reconciliations', {'purchase_json': jsonEncode(purJson)}, where: 'id=?', whereArgs: [reconId]);
      }
      await applyReturnEffects(txn, reconId, proposal, purJson);
      // The 5-line-plus-1230-plug formula above always balances by
      // construction, so a failure here should never actually happen --
      // but if it ever does (an unknown account code, say), throwing
      // inside this transaction rolls back the reconciliation row and the
      // ds_recon_period stamp too, so nothing is left half-posted.
      if (!glResult.ok) {
        throw StateError('Direct Sell reconciliation GL post failed: ${glResult.message}');
      }
    });
  }
}
