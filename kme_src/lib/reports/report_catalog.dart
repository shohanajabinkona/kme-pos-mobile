import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart';

import '../direct_sell/direct_sell_reconciliation_screen.dart';
import '../direct_sell/ds_channel.dart';
import '../warranty/warranty_screen.dart';
import 'reports_screen.dart';

// ---------------------------------------------------------------------------
// Reports Center catalog -- all 50 entries, including the three screen-backed screens.
// Every report here is a read-only SQL query over the real schema. Each
// SQL text is written as a raw ''' string passed to _q() so a script can
// extract and check every one against assets/schema.sql.
// ---------------------------------------------------------------------------

typedef Rec = Map<String, Object?>;

class RCol {
  final String label;
  final double width;
  final bool right;
  const RCol(this.label, this.width, {this.right = false});
}

class ReportData {
  final List<List<String>> rows;
  final String summary;
  const ReportData(this.rows, [this.summary = '']);
}

typedef ReportRunner = Future<ReportData> Function(Database db, String from, String to);

class ReportDef {
  final String id;
  final String group;
  final String icon;
  final String title;
  final bool hasDate;
  final bool locked;
  final List<RCol> cols;
  final ReportRunner? run;
  final Widget Function()? open; // opens an existing mobile screen instead

  const ReportDef({
    required this.id,
    required this.group,
    required this.icon,
    required this.title,
    this.hasDate = true,
    this.locked = false,
    this.cols = const [],
    this.run,
    this.open,
  });
}

// ----------------------------- helpers -------------------------------------

String _q(String sql) => sql;

double _d(Object? v) => v is num ? v.toDouble() : (double.tryParse('${v ?? ''}') ?? 0);

String fmt(Object? v, [int dp = 2]) {
  final x = _d(v);
  final neg = x < 0;
  final s = x.abs().toStringAsFixed(dp);
  final parts = s.split('.');
  final ip = parts[0];
  final b = StringBuffer();
  for (var i = 0; i < ip.length; i++) {
    if (i > 0 && (ip.length - i) % 3 == 0) b.write(',');
    b.write(ip[i]);
  }
  return '${neg ? '-' : ''}$b${dp > 0 ? '.${parts[1]}' : ''}';
}

String qty(Object? v) {
  final x = _d(v);
  return x == x.truncateToDouble() ? x.toStringAsFixed(0) : x.toStringAsFixed(2);
}

String t(Object? v) => v == null ? '' : '$v';

String d10(Object? v) {
  final s = t(v);
  return s.length >= 10 ? s.substring(0, 10) : s;
}

typedef Cell = String Function(Rec r);

ReportData _table(List<Rec> rows, List<Cell> cells, [String summary = '']) =>
    ReportData([for (final r in rows) [for (final c in cells) c(r)]], summary);

Cell _k(String key) => (r) => t(r[key]);
Cell _m(String key) => (r) => fmt(r[key]);
Cell _n(String key) => (r) => qty(r[key]);
Cell _dt(String key) => (r) => d10(r[key]);

double _sum(List<Rec> rows, String key) => rows.fold(0.0, (a, r) => a + _d(r[key]));

double _round2(double value) => double.parse(value.toStringAsFixed(2));

/// Build the same inclusive, date-only range used by the desktop reports.
/// Empty bounds mean All Time; non-empty bounds include the whole To day.
String _reportDateWhere(String column, String from, String to, List<Object?> args) {
  final conditions = <String>[];
  if (from.isNotEmpty) {
    conditions.add('substr($column,1,10) >= ?');
    args.add(from);
  }
  if (to.isNotEmpty) {
    conditions.add('substr($column,1,10) <= ?');
    args.add(to);
  }
  return conditions.isEmpty ? '1=1' : conditions.join(' AND ');
}

Future<double> _reportOne(Database db, String sql, List<Object?> args) async {
  final rows = await db.rawQuery(sql, args);
  return rows.isEmpty ? 0 : _d(rows.first.values.first);
}

String _reportPeriod(String from, String to) =>
    (from.isEmpty && to.isEmpty) ? 'All Time' : '${from.isEmpty ? 'Start' : from} to ${to.isEmpty ? 'Today' : to}';

List<dynamic> _reportJsonList(Object? raw) {
  try {
    final value = jsonDecode('${raw ?? ''}');
    return value is List ? value : const <dynamic>[];
  } catch (_) {
    return const <dynamic>[];
  }
}

/// Desktop uses the materialized KPIs only when meta.rollup_v2 is enabled.
/// Keep the same daily/monthly selection and fall back to source rows otherwise.
Future<Map<String, double>?> _dailyRollupKpis(Database db, String from, String to) async {
  try {
    final meta = await db.rawQuery("SELECT value FROM meta WHERE key='rollup_v2'");
    if (meta.isEmpty || t(meta.first['value']) != '1') return null;
    final fromDate = DateTime.tryParse(from);
    final toDate = DateTime.tryParse(to);
    final fullMonth = fromDate != null && toDate != null && from.length == 10 && to.length == 10 &&
        fromDate.day == 1 && fromDate.year == toDate.year && fromDate.month == toDate.month &&
        toDate.day == DateTime(toDate.year, toDate.month + 1, 0).day;
    final allTime = from.isEmpty && to.isEmpty;
    final singleDay = from.isNotEmpty && from == to;
    final table = (allTime || fullMonth) ? 'monthly_summary_rollup' : 'daily_summary_rollup';
    final args = <Object?>[];
    final conditions = <String>[];
    if (allTime) {
      // No predicate: sum the complete monthly rollup.
    } else if (fullMonth) {
      conditions.add('month_key = ?');
      args.add(from.substring(0, 7));
    } else if (singleDay) {
      conditions.add('day_key = ?');
      args.add(from);
    } else {
      if (from.isNotEmpty) {
        conditions.add('day_key >= ?');
        args.add(from);
      }
      if (to.isNotEmpty) {
        conditions.add('day_key <= ?');
        args.add(to);
      }
    }
    final where = conditions.isEmpty ? '' : ' WHERE ${conditions.join(' AND ')}';
    final rows = await db.rawQuery('''
      SELECT COALESCE(SUM(due_collected),0) AS collected,
             COALESCE(SUM(due_discount),0) AS discount,
             COALESCE(SUM(return_refund),0) AS refund
      FROM $table$where
    ''', args);
    if (rows.isEmpty) return null;
    return {
      'due_collected': _d(rows.first['collected']),
      'due_discount': _d(rows.first['discount']),
      'return_refund': _d(rows.first['refund']),
    };
  } catch (_) {
    return null;
  }
}

/// Daily Income is a cash/income statement, not a day-wise COGS report.
/// These are the visible rows and totals from desktop kme_compute_daily_income.
Future<ReportData> _runDailyIncome(Database db, String from, String to) async {
  final salesArgs = <Object?>[];
  final salesWhere = _reportDateWhere('s.date', from, to, salesArgs);
  final salesAgg = await db.rawQuery('''
    SELECT COUNT(*) AS cnt, COALESCE(SUM(s.total),0) AS total,
           COALESCE(SUM(s.discount),0) AS discount,
           COALESCE(SUM(s.paid_amount),0) AS paid,
           COALESCE(SUM(s.due_amount),0) AS due
    FROM sales s
    WHERE COALESCE(s.sale_mode,'STOCK_SELL')='STOCK_SELL'
      AND COALESCE(s.status,'Completed')!='Cancelled' AND $salesWhere
  ''', salesArgs);
  final aggregate = salesAgg.isEmpty ? <String, Object?>{} : salesAgg.first;
  final invoiceCount = _d(aggregate['cnt']).toInt();
  final totalSales = _d(aggregate['total']);
  final totalDiscount = _d(aggregate['discount']);
  final totalPaid = _d(aggregate['paid']);
  final totalDue = _d(aggregate['due']);

  final paymentRows = await db.rawQuery('''
    SELECT s.payment_method, COALESCE(SUM(s.paid_amount),0) AS amount
    FROM sales s
    WHERE COALESCE(s.sale_mode,'STOCK_SELL')='STOCK_SELL'
      AND COALESCE(s.status,'Completed')!='Cancelled' AND $salesWhere
    GROUP BY s.payment_method
  ''', salesArgs);
  var cashSales = 0.0, mobileSales = 0.0, cardSales = 0.0;
  void addChannel(String channel, double amount) {
    switch (channel) {
      case 'cash': cashSales += amount;
      case 'mobile': mobileSales += amount;
      case 'card': cardSales += amount;
      default: break; // Other tenders remain in Immediate Sales Payments Received.
    }
  }
  for (final row in paymentRows) {
    final method = t(row['payment_method']).isEmpty ? 'Cash' : t(row['payment_method']);
    final paid = _d(row['amount']);
    final low = method.toLowerCase();
    if (method.contains('+') || method.contains('(')) {
      var matched = 0.0;
      for (final rawPart in method.split('+')) {
        final part = rawPart.trim();
        final match = RegExp(r'\(([\d,]+(?:\.\d+)?)\)').firstMatch(part);
        final value = match == null
            ? 0.0
            : (double.tryParse(match.group(1)!.replaceAll(',', '')) ?? 0.0);
        final partLow = part.toLowerCase();
        var recognized = false;
        if (partLow.contains('cash')) {
          addChannel('cash', value);
          recognized = true;
        } else if (partLow.contains('bkash') || partLow.contains('nagad') || partLow.contains('rocket')) {
          addChannel('mobile', value);
          recognized = true;
        } else if (partLow.contains('card') || partLow.contains('pos') || partLow.contains('bank')) {
          addChannel('card', value);
          recognized = true;
        } else if (partLow.contains('storecredit')) {
          addChannel('other', value);
          recognized = true;
        }
        if (recognized) matched += value;
      }
      if (matched <= 0.001 && paid > 0) addChannel('cash', paid);
    } else if (low.contains('cash')) {
      addChannel('cash', paid);
    } else if (low.contains('bkash') || low.contains('nagad') || low.contains('rocket')) {
      addChannel('mobile', paid);
    } else if (low.contains('card') || low.contains('pos') || low.contains('bank')) {
      addChannel('card', paid);
    } else {
      addChannel('other', paid);
    }
  }

  final dueArgs = <Object?>[];
  final dueWhere = _reportDateWhere('date', from, to, dueArgs);
  final dueRows = await db.rawQuery('''
    SELECT COALESCE(SUM(amount_paid),0) AS collected,
           COALESCE(SUM(COALESCE(due_discount,0)),0) AS discount
    FROM customer_due_collections WHERE $dueWhere
  ''', dueArgs);
  final directDueCollected = dueRows.isEmpty ? 0.0 : _d(dueRows.first['collected']);
  final directDueDiscount = dueRows.isEmpty ? 0.0 : _d(dueRows.first['discount']);

  final returnArgs = <Object?>[];
  final returnWhere = _reportDateWhere('date', from, to, returnArgs);
  final directReturnRefund = await _reportOne(db, '''
    SELECT COALESCE(SUM(refund_amount),0) FROM sales_returns WHERE $returnWhere
  ''', returnArgs);
  final rollup = await _dailyRollupKpis(db, from, to);
  final dueCollected = rollup?['due_collected'] ?? directDueCollected;
  final dueDiscount = rollup?['due_discount'] ?? directDueDiscount;
  final returnRefund = rollup?['return_refund'] ?? directReturnRefund;

  final serviceArgs = <Object?>[];
  final serviceWhere = _reportDateWhere("COALESCE(NULLIF(delivery_date,''), date)", from, to, serviceArgs);
  double servicePaid;
  try {
    servicePaid = await _reportOne(db, '''
      SELECT COALESCE(SUM(paid_amount),0) FROM service_tickets
      WHERE status='Delivered' AND $serviceWhere
    ''', serviceArgs);
  } catch (_) {
    // Older imported databases may not have the service delivery columns.
    servicePaid = 0;
  }

  final expenseArgs = <Object?>[];
  final expenseWhere = _reportDateWhere('date', from, to, expenseArgs);
  final expenseRows = await db.rawQuery('''
    SELECT category, COALESCE(SUM(amount),0) AS amount
    FROM expenses WHERE COALESCE(voided,0)=0 AND $expenseWhere
    GROUP BY category ORDER BY SUM(amount) DESC
  ''', expenseArgs);
  var totalExpense = 0.0;
  for (final row in expenseRows) totalExpense += _d(row['amount']);

  final netCashInflow = totalPaid + dueCollected + servicePaid;
  final netBalance = netCashInflow - totalExpense - returnRefund;
  final period = _reportPeriod(from, to);
  final rows = <List<String>>[
    ['Sales Invoices Count', '$invoiceCount active invoice(s)', '$invoiceCount'],
    ['Gross Sales (Before Discount)', 'Product billing before discount', fmt(totalSales + totalDiscount)],
    ['Less: Invoice Discounts Given', 'Sales discount', fmt(totalDiscount)],
    ['Net Sales Realized', 'After invoice discount', fmt(totalSales)],
    ['Immediate Sales Payments Received', 'Collected on invoices', fmt(totalPaid)],
    ['New Customer Due Arising', 'Credit balance from invoices', fmt(totalDue)],
    ['Direct Cash Sales Received', 'Cash Counter', fmt(cashSales)],
    ['Mobile Banking Sales', 'bKash / Nagad / Rocket', fmt(mobileSales)],
    ['Card & Bank Transfer Sales', 'Card / POS / Bank', fmt(cardSales)],
    ['Previous Due Recoveries Collected', 'Due discount given: ${fmt(dueDiscount)}', fmt(dueCollected)],
    ['Service & Repair Payments Received', 'Delivered service tickets', fmt(servicePaid)],
    ['Less: Cash Refunds on Returns', 'Sales returns cash payout', fmt(returnRefund)],
  ];
  for (final row in expenseRows) {
    rows.add(['Expense: ${t(row['category'])}', 'Operating Expense', fmt(row['amount'])]);
  }
  return ReportData(rows,
      'Period: $period  |  Inflow: ${fmt(netCashInflow)}  |  Expense+Refund: ${fmt(totalExpense + returnRefund)}  |  Net Surplus: ${fmt(netBalance)} BDT');
}


class _ItemProfitBucket {
  final String code;
  final String name;
  double qty = 0;
  double sales = 0;
  double cost = 0;
  _ItemProfitBucket(this.code, this.name);
}

String _itemKey(String code, String name) => '$code\u001f$name';

/// Item wise Profit: desktop kme_items_in_range, including detail-less
/// legacy invoices and the return-side quantity/sales/FIFO-cost reversal.
Future<ReportData> _runItemProfit(Database db, String from, String to) async {
  final productRows = await db.rawQuery('SELECT code, purchase_price FROM products');
  final productCosts = <String, double>{
    for (final row in productRows) t(row['code']): _d(row['purchase_price']),
  };
  final buckets = <String, _ItemProfitBucket>{};
  _ItemProfitBucket bucketFor(String code, String name) => buckets.putIfAbsent(
      _itemKey(code, name), () => _ItemProfitBucket(code, name));

  final salesArgs = <Object?>[];
  final salesWhere = _reportDateWhere('s.date', from, to, salesArgs);
  final detailRows = await db.rawQuery('''
    SELECT sd.product_id AS code, sd.name AS name,
           COALESCE(SUM(sd.qty),0) AS qty,
           COALESCE(SUM(sd.line_total * (1 - CASE WHEN s.total>0 THEN COALESCE(s.vat_amount,0)/s.total ELSE 0 END)),0) AS sales,
           COALESCE(SUM(sd.qty*sd.cost_price),0) AS cost
    FROM sales_details sd JOIN sales s ON s.id=sd.sale_id
    WHERE COALESCE(s.sale_mode,'STOCK_SELL')='STOCK_SELL'
      AND COALESCE(s.status,'Completed')!='Cancelled' AND $salesWhere
    GROUP BY sd.product_id, sd.name
  ''', salesArgs);
  for (final row in detailRows) {
    final bucket = bucketFor(t(row['code']), t(row['name']));
    bucket.qty += _d(row['qty']);
    bucket.sales += _d(row['sales']);
    bucket.cost += _d(row['cost']);
  }

  // Detail-less invoices predate sales_details. Their JSON is the only
  // item-level source, so retain the desktop discount-ratio and product-cost
  // fallback instead of silently dropping these sales.
  final legacyRows = await db.rawQuery('''
    SELECT s.id, s.items_data, s.subtotal, s.discount
    FROM sales s
    WHERE COALESCE(s.sale_mode,'STOCK_SELL')='STOCK_SELL'
      AND COALESCE(s.status,'Completed')!='Cancelled' AND $salesWhere
      AND NOT EXISTS (SELECT 1 FROM sales_details sd WHERE sd.sale_id=s.id)
  ''', salesArgs);
  for (final row in legacyRows) {
    final subtotal = _d(row['subtotal']);
    final discount = _d(row['discount']);
    final rawRatio = subtotal > 0 ? (subtotal - discount) / subtotal : 1.0;
    final ratio = rawRatio < 0 ? 0.0 : rawRatio;
    for (final dynamic item in _reportJsonList(row['items_data'])) {
      if (item is! Map) continue;
      final code = t(item['code']);
      final name = t(item['name']);
      final itemQty = _d(item['qty']);
      final price = _d(item['price']);
      final enteredCost = _d(item['purchase_price']);
      final unitCost = enteredCost == 0 ? (productCosts[code] ?? 0) : enteredCost;
      final bucket = bucketFor(code, name);
      bucket.qty += itemQty;
      bucket.sales += itemQty * price * ratio;
      bucket.cost += itemQty * unitCost;
    }
  }

  final returnArgs = <Object?>[];
  final returnWhere = _reportDateWhere('sr.date', from, to, returnArgs);
  final returnRows = await db.rawQuery('''
    SELECT sri.product_id AS pid, sri.name AS name, sri.qty AS qty,
           sri.line_total AS line_total, sr.original_bill_no AS bill
    FROM sales_return_items sri
    JOIN sales_returns sr ON sr.id=sri.return_id
    WHERE $returnWhere
      AND NOT EXISTS (SELECT 1 FROM sales sx WHERE sx.bill_no=sr.original_bill_no AND sx.status='Cancelled')
  ''', returnArgs);
  final bills = returnRows
      .map((row) => t(row['bill']))
      .where((bill) => bill.isNotEmpty)
      .toSet()
      .toList();
  final originalCosts = <String, double>{};
  final originalVatRatios = <String, double>{};
  if (bills.isNotEmpty) {
    final placeholders = List.filled(bills.length, '?').join(',');
    final costRows = await db.rawQuery('''
      SELECT bill_no, product_id,
             COALESCE(SUM(qty*cost_price)/NULLIF(SUM(qty),0),0) AS unit_cost
      FROM sales_details WHERE bill_no IN ($placeholders)
      GROUP BY bill_no, product_id
    ''', bills);
    for (final row in costRows) {
      originalCosts[_itemKey(t(row['bill_no']), t(row['product_id']))] = _d(row['unit_cost']);
    }
    final vatRows = await db.rawQuery('''
      SELECT bill_no, CASE WHEN total>0 THEN COALESCE(vat_amount,0)/total ELSE 0 END AS vat_ratio
      FROM sales WHERE bill_no IN ($placeholders)
    ''', bills);
    for (final row in vatRows) originalVatRatios[t(row['bill_no'])] = _d(row['vat_ratio']);
  }
  for (final row in returnRows) {
    final pid = t(row['pid']);
    final bill = t(row['bill']);
    final returnQty = _d(row['qty']);
    var unitCost = originalCosts[_itemKey(bill, pid)] ?? 0.0;
    if (unitCost <= 0) unitCost = productCosts[pid] ?? 0.0;
    String? matchingKey;
    for (final entry in buckets.entries) {
      if (entry.value.code == pid) {
        matchingKey = entry.key;
        break;
      }
    }
    final key = matchingKey ?? _itemKey(pid, t(row['name']));
    final bucket = buckets.putIfAbsent(key, () => _ItemProfitBucket(pid, t(row['name'])));
    bucket.qty -= returnQty;
    bucket.sales -= _d(row['line_total']) * (1 - (originalVatRatios[bill] ?? 0));
    bucket.cost -= returnQty * unitCost;
  }

  final result = buckets.values
      .where((bucket) => bucket.qty.abs() > 1e-6 || bucket.sales.abs() > 1e-6)
      .toList();
  result.sort((a, b) => b.sales.compareTo(a.sales));
  var totalSales = 0.0, totalCost = 0.0;
  final rows = <List<String>>[];
  for (final bucket in result) {
    final profit = bucket.sales - bucket.cost;
    final margin = bucket.sales == 0 ? 0.0 : profit / bucket.sales * 100;
    totalSales += bucket.sales;
    totalCost += bucket.cost;
    rows.add([
      bucket.code,
      bucket.name,
      qty(bucket.qty),
      fmt(bucket.sales),
      fmt(bucket.cost),
      fmt(profit),
      '${margin.toStringAsFixed(1)}%',
    ]);
  }
  return ReportData(rows,
      'Period: ${_reportPeriod(from, to)}   |   Net Sales: ${fmt(totalSales)}   |   FIFO Cost: ${fmt(totalCost)}   |   Profit: ${fmt(totalSales - totalCost)} BDT');
}


Future<Map<String, double>> _dsReconTotals(Database db, String from, String to) async {
  final reconArgs = <Object?>[];
  final reconWhere = _reportDateWhere('r.posted_at', from, to, reconArgs);
  final reconRows = await db.rawQuery('''
    SELECT COALESCE(SUM(r.final_sales),0) AS sales,
           COALESCE(SUM(r.adj_expense),0) AS expense,
           COALESCE(SUM(r.adj_discount),0) AS discount
    FROM direct_sell_reconciliations r
    WHERE COALESCE(r.status,'POSTED')='POSTED' AND $reconWhere
  ''', reconArgs);
  final sales = reconRows.isEmpty ? 0.0 : _d(reconRows.first['sales']);
  final expense = reconRows.isEmpty ? 0.0 : _d(reconRows.first['expense']);
  final discount = reconRows.isEmpty ? 0.0 : _d(reconRows.first['discount']);

  final effectArgs = <Object?>[];
  final effectWhere = _reportDateWhere('date', from, to, effectArgs);
  final effectRows = await db.rawQuery('''
    SELECT COALESCE(SUM(stock_value),0) AS stock,
           COALESCE(SUM(credit_applied+credit_excess),0) AS credit,
           COALESCE(SUM(vat),0) AS vat
    FROM kme_ds_return_effects WHERE $effectWhere
  ''', effectArgs);
  final stock = effectRows.isEmpty ? 0.0 : _d(effectRows.first['stock']);
  final credit = effectRows.isEmpty ? 0.0 : _d(effectRows.first['credit']);
  final vat = effectRows.isEmpty ? 0.0 : _d(effectRows.first['vat']);
  final costBack = _round2(stock + credit - vat);

  final grnArgs = <Object?>[];
  final grnWhere = _reportDateWhere('r.posted_at', from, to, grnArgs);
  final grnCost = await _reportOne(db, '''
    SELECT COALESCE(SUM(h.total - COALESCE((
      SELECT amount FROM kme_doc_vat v WHERE v.kind='GRN' AND v.doc_id=h.id
    ),0)),0)
    FROM grn_header h
    JOIN direct_sell_reconciliations r ON r.id=h.ds_recon_id
    WHERE h.source='DS_RECON' AND COALESCE(r.status,'POSTED')='POSTED' AND $grnWhere
  ''', grnArgs);
  final cost = _round2(-costBack + grnCost);
  return {
    'sales': _round2(sales),
    'cost': cost,
    'expense': _round2(expense),
    'discount': _round2(discount),
    'profit': _round2(sales - cost - expense - discount),
  };
}

Future<double> _dsReconVat(Database db, String period, double finalSales) async {
  final saleRows = await db.rawQuery('''
    SELECT COALESCE(SUM(total),0) AS total, COALESCE(SUM(vat_amount),0) AS vat
    FROM sales WHERE sale_mode='DIRECT_SELL' AND ds_recon_period=?
  ''', [period]);
  final returnRows = await db.rawQuery('''
    SELECT COALESCE(SUM(d.refund_amount+d.due_adjust),0) AS returned,
           COALESCE(SUM((d.refund_amount+d.due_adjust) * CASE WHEN x.total>0
             THEN COALESCE(x.vat_amount,0)/x.total ELSE 0 END),0) AS vat
    FROM direct_sell_returns d LEFT JOIN sales x ON x.bill_no=d.original_bill_no
    WHERE d.ds_recon_period=?
  ''', [period]);
  final saleTotal = saleRows.isEmpty ? 0.0 : _d(saleRows.first['total']);
  final saleVat = saleRows.isEmpty ? 0.0 : _d(saleRows.first['vat']);
  final returned = returnRows.isEmpty ? 0.0 : _d(returnRows.first['returned']);
  final returnedVat = returnRows.isEmpty ? 0.0 : _d(returnRows.first['vat']);
  final gross = saleTotal - returned;
  final vat = saleVat - returnedVat;
  if (gross.abs() < 0.005) return _round2(vat);
  return _round2(finalSales * vat / gross);
}

Future<double> _outputVat(Database db, String from, String to) async {
  final settingRows = await db.rawQuery("SELECT value FROM meta WHERE key='vat_books_from'");
  final start = settingRows.isEmpty ? '' : t(settingRows.first['value']);
  var lower = from;
  if (start.isNotEmpty && (lower.isEmpty || start.compareTo(lower) > 0)) lower = start;

  final billArgs = <Object?>[];
  final billWhere = _reportDateWhere('date', lower, to, billArgs);
  final bills = await _reportOne(db, '''
    SELECT COALESCE(SUM(vat_amount),0) FROM sales
    WHERE COALESCE(sale_mode,'STOCK_SELL')='STOCK_SELL'
      AND COALESCE(status,'Completed')!='Cancelled' AND $billWhere
  ''', billArgs);

  final returnArgs = <Object?>[];
  final returnWhere = _reportDateWhere('r.date', lower, to, returnArgs);
  final returns = await _reportOne(db, '''
    SELECT COALESCE(SUM(ROUND(r.subtotal * CASE WHEN x.total>0
      THEN COALESCE(x.vat_amount,0)/x.total ELSE 0 END,2)),0)
    FROM sales_returns r JOIN sales x ON x.bill_no=r.original_bill_no
    WHERE COALESCE(x.status,'Completed')!='Cancelled' AND $returnWhere
  ''', returnArgs);

  final reconArgs = <Object?>[];
  final reconWhere = _reportDateWhere('posted_at', lower, to, reconArgs);
  final reconRows = await db.rawQuery('''
    SELECT period_key, final_sales FROM direct_sell_reconciliations
    WHERE COALESCE(status,'POSTED')='POSTED' AND $reconWhere
  ''', reconArgs);
  var directSellVat = 0.0;
  for (final row in reconRows) {
    directSellVat += await _dsReconVat(db, t(row['period_key']), _d(row['final_sales']));
  }
  return _round2(bills - returns + directSellVat);
}

Future<Map<String, double>> _taxAdjustments(Database db, String from, String to) async {
  final args = <Object?>[];
  final where = _reportDateWhere('j.jdate', from, to, args);
  final rows = await db.rawQuery('''
    SELECT l.account_code, SUM(l.debit-l.credit) AS amount
    FROM kme_gl_line l JOIN kme_gl_journal j ON j.id=l.journal_id
    LEFT JOIN kme_gl_journal o ON o.id=j.reversal_of
    WHERE COALESCE(o.src_type,j.src_type)='TAX_PERIOD'
      AND COALESCE(o.description,j.description) NOT LIKE 'VAT settlement%' AND $where
    GROUP BY l.account_code
  ''', args);
  final result = <String, double>{};
  for (final row in rows) {
    final amount = _round2(_d(row['amount']));
    if (amount.abs() > 0.004) result[t(row['account_code'])] = amount;
  }
  return result;
}


/// Profit & Loss: desktop _kme_compute_profit_and_loss_uncached followed by
/// its Direct Sell, AMC, and tax wrappers. All amounts are read from the
/// existing mobile tables; this runner does not post or alter any document.
Future<ReportData> _runPnl(Database db, String from, String to) async {
  final productRows = await db.rawQuery('SELECT code, purchase_price FROM products');
  final productCosts = <String, double>{
    for (final row in productRows) t(row['code']): _d(row['purchase_price']),
  };

  final salesArgs = <Object?>[];
  final salesWhere = _reportDateWhere('s.date', from, to, salesArgs);
  final salesAgg = await db.rawQuery('''
    SELECT COUNT(*) AS cnt, COALESCE(SUM(s.total),0) AS total,
           COALESCE(SUM(s.discount),0) AS discount
    FROM sales s
    WHERE COALESCE(s.sale_mode,'STOCK_SELL')='STOCK_SELL'
      AND COALESCE(s.status,'Completed')!='Cancelled' AND $salesWhere
  ''', salesArgs);
  final invoiceCount = salesAgg.isEmpty ? 0 : _d(salesAgg.first['cnt']).toInt();
  final salesNetInvoice = salesAgg.isEmpty ? 0.0 : _d(salesAgg.first['total']);
  final salesDiscount = salesAgg.isEmpty ? 0.0 : _d(salesAgg.first['discount']);

  final returnArgs = <Object?>[];
  final returnWhere = _reportDateWhere('sr.date', from, to, returnArgs);
  final returnSubtotal = await _reportOne(db, '''
    SELECT COALESCE(SUM(sr.subtotal),0) FROM sales_returns sr
    WHERE $returnWhere
      AND NOT EXISTS (SELECT 1 FROM sales sx WHERE sx.bill_no=sr.original_bill_no AND sx.status='Cancelled')
  ''', returnArgs);
  final netProductSales = salesNetInvoice - returnSubtotal;

  final detailCogs = await _reportOne(db, '''
    SELECT COALESCE(SUM(sd.qty*sd.cost_price),0)
    FROM sales_details sd JOIN sales s ON s.id=sd.sale_id
    WHERE COALESCE(s.sale_mode,'STOCK_SELL')='STOCK_SELL'
      AND COALESCE(s.status,'Completed')!='Cancelled' AND $salesWhere
  ''', salesArgs);
  var legacyCogs = 0.0;
  final legacyRows = await db.rawQuery('''
    SELECT s.items_data FROM sales s
    WHERE COALESCE(s.sale_mode,'STOCK_SELL')='STOCK_SELL'
      AND COALESCE(s.status,'Completed')!='Cancelled' AND $salesWhere
      AND NOT EXISTS (SELECT 1 FROM sales_details sd WHERE sd.sale_id=s.id)
  ''', salesArgs);
  for (final row in legacyRows) {
    for (final dynamic item in _reportJsonList(row['items_data'])) {
      if (item is! Map) continue;
      final itemQty = _d(item['qty']);
      final enteredCost = _d(item['purchase_price']);
      final unitCost = enteredCost == 0 ? (productCosts[t(item['code'])] ?? 0) : enteredCost;
      legacyCogs += itemQty * unitCost;
    }
  }
  final soldCogs = detailCogs + legacyCogs;

  final returnedItems = await db.rawQuery('''
    SELECT sri.product_id AS pid, sri.qty AS qty, sr.original_bill_no AS bill,
           sri.cost_total AS exact_cost
    FROM sales_return_items sri JOIN sales_returns sr ON sr.id=sri.return_id
    WHERE $returnWhere
      AND NOT EXISTS (SELECT 1 FROM sales sx WHERE sx.bill_no=sr.original_bill_no AND sx.status='Cancelled')
  ''', returnArgs);
  final bills = returnedItems
      .map((row) => t(row['bill']))
      .where((bill) => bill.isNotEmpty)
      .toSet()
      .toList();
  final originalCosts = <String, double>{};
  if (bills.isNotEmpty) {
    final placeholders = List.filled(bills.length, '?').join(',');
    final costRows = await db.rawQuery('''
      SELECT bill_no, product_id,
             COALESCE(SUM(qty*cost_price)/NULLIF(SUM(qty),0),0) AS unit_cost
      FROM sales_details WHERE bill_no IN ($placeholders)
      GROUP BY bill_no, product_id
    ''', bills);
    for (final row in costRows) {
      originalCosts[_itemKey(t(row['bill_no']), t(row['product_id']))] = _d(row['unit_cost']);
    }
  }
  var returnedCogs = 0.0;
  for (final row in returnedItems) {
    final pid = t(row['pid']);
    final bill = t(row['bill']);
    final returnQty = _d(row['qty']);
    var unitCost = originalCosts[_itemKey(bill, pid)] ?? 0.0;
    if (unitCost <= 0) unitCost = productCosts[pid] ?? 0.0;
    returnedCogs += row['exact_cost'] == null ? returnQty * unitCost : _d(row['exact_cost']);
  }
  final actualCogs = soldCogs - returnedCogs < 0 ? 0.0 : soldCogs - returnedCogs;

  var serviceRevenue = 0.0, servicePartsCost = 0.0;
  try {
    final serviceArgs = <Object?>[];
    final serviceWhere = _reportDateWhere("COALESCE(NULLIF(delivery_date,''), date)", from, to, serviceArgs);
    serviceRevenue = await _reportOne(db, '''
      SELECT COALESCE(SUM(final_amount),0) FROM service_tickets
      WHERE status='Delivered' AND $serviceWhere
    ''', serviceArgs);

    final partArgs = <Object?>[];
    final partWhere = _reportDateWhere(
        "COALESCE(NULLIF(st.delivery_date,''), st.date)", from, to, partArgs);
    final partColumns = await db.rawQuery('PRAGMA table_info(service_parts)');
    final hasCostTotal = partColumns.any((column) => t(column['name']) == 'cost_total');
    final costExpression = hasCostTotal
        ? 'CASE WHEN COALESCE(sp.cost_total,0)>0 THEN sp.cost_total ELSE sp.qty*COALESCE(p.purchase_price,0) END'
        : 'sp.qty*COALESCE(p.purchase_price,0)';
    servicePartsCost = await _reportOne(db, '''
      SELECT COALESCE(SUM($costExpression),0)
      FROM service_parts sp JOIN service_tickets st ON st.id=sp.ticket_id
      LEFT JOIN products p ON p.code=sp.code
      WHERE st.status='Delivered' AND $partWhere
    ''', partArgs);
  } catch (_) {
    // Match desktop's best-effort behavior for old/incomplete service schemas.
    serviceRevenue = 0;
    servicePartsCost = 0;
  }
  final grossProfit = (netProductSales + serviceRevenue) - (actualCogs + servicePartsCost);

  final expenseArgs = <Object?>[];
  final expenseWhere = _reportDateWhere('date', from, to, expenseArgs);
  final expenseRows = await db.rawQuery('''
    SELECT category, COALESCE(SUM(amount),0) AS amount
    FROM expenses WHERE COALESCE(voided,0)=0 AND $expenseWhere
    GROUP BY category ORDER BY SUM(amount) DESC
  ''', expenseArgs);
  var totalExpense = 0.0;
  for (final row in expenseRows) totalExpense += _d(row['amount']);
  final dueDiscount = await _reportOne(db, '''
    SELECT COALESCE(SUM(COALESCE(due_discount,0)),0)
    FROM customer_due_collections WHERE $expenseWhere
  ''', expenseArgs);
  var netProfit = grossProfit - (totalExpense + dueDiscount);

  final rows = <List<String>>[
    ['1. Gross Product Sales (Before Discount)', '$invoiceCount non-cancelled invoice(s)', fmt(salesNetInvoice + salesDiscount)],
    ['Less: Invoice Sales Discounts', 'Allowed on invoices', fmt(-salesDiscount)],
    ['Net Invoice Sales', 'After invoice discounts', fmt(salesNetInvoice)],
    ['Less: Sales Returns', 'Returned product subtotal', fmt(-returnSubtotal)],
    ['NET PRODUCT SALES', 'Sales minus Returns', fmt(netProductSales)],
    ['Service & Repair Revenue', 'Delivered service tickets', fmt(serviceRevenue)],
    ['TOTAL OPERATING REVENUE', 'Net Product Sales + Service Revenue', fmt(netProductSales + serviceRevenue)],
    ['2. FIFO Cost of Goods Sold (Sold)', 'From sales_details (batch FIFO cost)', fmt(soldCogs)],
    ['Less: Returned Goods COGS', 'FIFO cost of returned items', fmt(-returnedCogs)],
    ['ACTUAL FIFO COGS', 'Net Cost of Goods Sold', fmt(actualCogs)],
    ['Service Spare Parts Cost', 'Parts used on delivered tickets', fmt(servicePartsCost)],
    ['GROSS PROFIT / MARGIN', 'Total Revenue - (Actual COGS + Parts)', fmt(grossProfit)],
    ['3. Due Discounts Given', 'Discounts on customer due collection', fmt(dueDiscount)],
  ];
  for (final row in expenseRows) {
    rows.add(['Expense: ${t(row['category'])}', 'Operating Expense (OPEX)', fmt(row['amount'])]);
  }
  rows.addAll([
    ['TOTAL OPEX + DUE DISCOUNTS', 'All operating deductions', fmt(totalExpense + dueDiscount)],
    ['NET PROFIT / LOSS', 'Gross Profit - (OPEX + Due Discounts)', fmt(netProfit)],
  ]);

  void insertBeforeNet(List<List<String>> additions) => rows.insertAll(rows.length - 1, additions);
  void refreshNet() => rows[rows.length - 1] = [rows.last[0], rows.last[1], fmt(netProfit)];

  // kme_pl_add_direct_sell: posted reconciliations only; unreconciled DS bills
  // remain isolated and do not affect this statement.
  final ds = await _dsReconTotals(db, from, to);
  if (ds['sales']!.abs() > 0.004 || ds['cost']!.abs() > 0.004 ||
      ds['expense']!.abs() > 0.004 || ds['discount']!.abs() > 0.004) {
    insertBeforeNet([
      ['4. Direct Sell Sales (reconciled)', 'Posted reconciliations', fmt(ds['sales'])],
      ['Less: Direct Sell Purchase Cost', 'DS-RECON GRN', fmt(-ds['cost']!)],
      ['Less: Direct Sell Expense + Discount', 'Reconciliation form', fmt(-(ds['expense']! + ds['discount']!))],
      ['DIRECT SELL PROFIT', 'Added to net profit', fmt(ds['profit'])],
    ]);
    netProfit = _round2(netProfit + ds['profit']!);
  }

  // kme_pl_add_amc: receipts are income when received; parts on cancelled
  // jobs are a separate loss, not silently included in delivered-job COGS.
  final amcArgs = <Object?>[];
  final amcWhere = _reportDateWhere('date', from, to, amcArgs);
  final amc = _round2(await _reportOne(db, '''
    SELECT COALESCE(SUM(amount),0) FROM kme_income
    WHERE kind='AMC' AND $amcWhere
  ''', amcArgs));
  final lostArgs = <Object?>[];
  final lostWhere = _reportDateWhere('p.date', from, to, lostArgs);
  double lostParts = 0;
  try {
    lostParts = _round2(await _reportOne(db, '''
      SELECT COALESCE(SUM(p.cost_total),0)
      FROM service_parts p JOIN service_tickets t ON t.id=p.ticket_id
      WHERE t.status='Cancelled' AND $lostWhere
    ''', lostArgs));
  } catch (_) {
    lostParts = 0;
  }
  if (amc.abs() > 0.004 || lostParts.abs() > 0.004) {
    insertBeforeNet([
      ['AMC contract income', 'Received', fmt(amc)],
      ['Less: parts lost on cancelled jobs', 'Service', fmt(-lostParts)],
    ]);
    netProfit = _round2(netProfit + amc - lostParts);
  }

  // kme_pl_add_tax: use the VAT/tax values already recorded by the documents;
  // this report does not attempt to capture VAT or post a new journal.
  final outputVat = await _outputVat(db, from, to);
  final adjustments = await _taxAdjustments(db, from, to);
  var otherTax = 0.0;
  for (final entry in adjustments.entries) {
    if (entry.key.isNotEmpty && (entry.key[0] == '5' || entry.key[0] == '6' || entry.key[0] == '7')) {
      otherTax -= entry.value;
    }
  }
  otherTax = _round2(otherTax);
  final inputVatCredit = _round2(await _reportOne(db, '''
    SELECT COALESCE(SUM(COALESCE((
      SELECT amount FROM kme_doc_vat v WHERE v.kind='EXP' AND v.doc_id=expenses.id
    ),0)),0)
    FROM expenses WHERE COALESCE(voided,0)=0 AND $expenseWhere
  ''', expenseArgs));
  if (outputVat.abs() > 0.004 || otherTax.abs() > 0.004 || inputVatCredit.abs() > 0.004) {
    insertBeforeNet([
      ['Less: Output VAT collected', 'Belongs to NBR, not income', fmt(-outputVat)],
      ['Add: Input VAT on expenses', 'Recoverable, not a cost', fmt(inputVatCredit)],
      ['Posted tax / FX / cash-count entries', 'Period POST', fmt(otherTax)],
    ]);
    netProfit = _round2(netProfit - outputVat + otherTax + inputVatCredit);
  }
  refreshNet();

  return ReportData(rows,
      'Period: ${_reportPeriod(from, to)}  |  Net Sales+Svc: ${fmt(netProductSales + serviceRevenue)}  |  COGS+Parts: ${fmt(actualCogs + servicePartsCost)}  |  Gross Profit: ${fmt(grossProfit)}  |  Net Profit: ${fmt(netProfit)} BDT');
}


ReportRunner _simple(String sql, List<Cell> cells, {int dateParams = 2, String Function(List<Rec>)? summary}) {
  return (db, f, to) async {
    final args = dateParams == 2 ? [f, to] : <Object?>[];
    final rows = await db.rawQuery(sql, args);
    return _table(rows, cells, summary == null ? '${rows.length} rows' : summary(rows));
  };
}

String _today() => DateTime.now().toIso8601String().substring(0, 10);

int _daysLeft(String end) {
  final e = DateTime.tryParse(end.length >= 10 ? end.substring(0, 10) : end);
  if (e == null) return 0;
  final n = DateTime.now();
  return e.difference(DateTime(n.year, n.month, n.day)).inDays;
}

// ----------------------------- catalog -------------------------------------

final List<ReportDef> reportCatalog = [
  // ---- Sales & purchase ----
  ReportDef(
    id: 'dashboard', group: 'Overview', icon: '📊', title: 'Dashboard', hasDate: false,
    open: () => const ReportsScreen(),
  ),
  ReportDef(
    id: 'sales', group: 'Sales & Purchase', icon: '🧾', title: 'Total Sales Report',
    cols: const [
      RCol('Bill No', 110), RCol('Date', 90), RCol('Customer', 140), RCol('Phone', 100),
      RCol('Net Bill', 90, right: true), RCol('Paid', 90, right: true), RCol('Due', 90, right: true), RCol('Payment', 80),
    ],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT bill_no, substr(date,1,10) AS d, customer_name, customer_phone, total, paid_amount, due_amount,
               payment_method, status
        FROM sales
        WHERE COALESCE(sale_mode,'STOCK_SELL')='STOCK_SELL' AND substr(date,1,10) BETWEEN ? AND ?
        ORDER BY date DESC, id DESC'''), [f, to]);
      final ok = rows.where((r) => t(r['status']) != 'Cancelled').toList();
      return _table(rows, [_k('bill_no'), _k('d'), _k('customer_name'), _k('customer_phone'), _m('total'), _m('paid_amount'), _m('due_amount'), _k('payment_method')],
          'Bills: ${ok.length}   Net: ${fmt(_sum(ok, 'total'))}   Paid: ${fmt(_sum(ok, 'paid_amount'))}   Due: ${fmt(_sum(ok, 'due_amount'))}');
    },
  ),
  ReportDef(
    id: 'purchase', group: 'Sales & Purchase', icon: '📥', title: 'Purchase Report',
    cols: const [
      RCol('Date', 90), RCol('Code', 80), RCol('Item', 170), RCol('Vendor', 130),
      RCol('Rate', 80, right: true), RCol('Qty', 60, right: true), RCol('Total', 90, right: true), RCol('GRN', 100),
    ],
    run: _simple(_q(r'''
        SELECT substr(date,1,10) AS d, code, name, vendor_name, purchase_price, qty, total, grn_no
        FROM purchases WHERE substr(date,1,10) BETWEEN ? AND ? ORDER BY date DESC, id DESC'''),
        [_k('d'), _k('code'), _k('name'), _k('vendor_name'), _m('purchase_price'), _n('qty'), _m('total'), _k('grn_no')],
        summary: (r) => 'Lines: ${r.length}   Total: ${fmt(_sum(r, 'total'))}'),
  ),
  ReportDef(
    id: 'grn_register', group: 'Sales & Purchase', icon: '🧾', title: 'GRN Register (Purchase)',
    cols: const [
      RCol('GRN No', 110), RCol('Date', 90), RCol('Vendor', 140), RCol('Invoice', 90),
      RCol('Total', 90, right: true), RCol('Paid', 90, right: true), RCol('Due', 90, right: true), RCol('Status', 70), RCol('Source', 70),
    ],
    run: _simple(_q(r'''
        SELECT grn_no, substr(date,1,10) AS d, vendor_name, invoice_no, total, paid_amount, due_amount, status, source
        FROM grn_header WHERE substr(date,1,10) BETWEEN ? AND ? ORDER BY date DESC, id DESC'''),
        [_k('grn_no'), _k('d'), _k('vendor_name'), _k('invoice_no'), _m('total'), _m('paid_amount'), _m('due_amount'), _k('status'), _k('source')],
        summary: (r) => 'GRNs: ${r.length}   Total: ${fmt(_sum(r, 'total'))}   Paid: ${fmt(_sum(r, 'paid_amount'))}   Due: ${fmt(_sum(r, 'due_amount'))}'),
  ),
  ReportDef(
    id: 'grn_payments', group: 'Sales & Purchase', icon: '💵', title: 'GRN-wise Vendor Payment',
    cols: const [
      RCol('Date', 90), RCol('GRN No', 110), RCol('Amount', 90, right: true), RCol('Method', 80), RCol('Reference', 110), RCol('Note', 140),
    ],
    run: _simple(_q(r'''
        SELECT substr(date,1,10) AS d, grn_no, amount, method, reference, note
        FROM grn_payments WHERE substr(date,1,10) BETWEEN ? AND ? ORDER BY date DESC, id DESC'''),
        [_k('d'), _k('grn_no'), _m('amount'), _k('method'), _k('reference'), _k('note')],
        summary: (r) => 'Payments: ${r.length}   Paid: ${fmt(_sum(r, 'amount'))}'),
  ),
  ReportDef(
    id: 'grn_outstanding', group: 'Sales & Purchase', icon: '⚠️', title: 'GRN Outstanding Payable', hasDate: false,
    cols: const [
      RCol('GRN No', 110), RCol('Date', 90), RCol('Vendor', 150),
      RCol('Total', 90, right: true), RCol('Paid', 90, right: true), RCol('Due', 90, right: true),
    ],
    run: _simple(_q(r'''
        SELECT grn_no, substr(date,1,10) AS d, vendor_name, total, paid_amount, due_amount
        FROM grn_header WHERE due_amount>0.005 AND UPPER(COALESCE(status,'')) NOT IN ('CANCELLED','VOID')
        ORDER BY date, id'''),
        [_k('grn_no'), _k('d'), _k('vendor_name'), _m('total'), _m('paid_amount'), _m('due_amount')],
        dateParams: 0,
        summary: (r) => 'Open GRNs: ${r.length}   Payable: ${fmt(_sum(r, 'due_amount'))}'),
  ),
  ReportDef(
    id: 'collection', group: 'Sales & Purchase', icon: '💰', title: 'Collection / Payment',
    cols: const [
      RCol('Date', 90), RCol('Type', 120), RCol('Ref', 110), RCol('Party', 140), RCol('Amount', 100, right: true), RCol('Method', 80),
    ],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT d, kind, ref, party, amount, method FROM (
          SELECT substr(date,1,10) AS d, 'Sale collection' AS kind, bill_no AS ref, customer_name AS party,
                 paid_amount AS amount, payment_method AS method
            FROM sales WHERE COALESCE(sale_mode,'STOCK_SELL')='STOCK_SELL' AND COALESCE(status,'Completed')!='Cancelled' AND paid_amount>0
          UNION ALL
          SELECT substr(date,1,10), 'Due collection', receipt_no, customer_name, amount_paid, payment_method
            FROM customer_due_collections
          UNION ALL
          SELECT substr(date,1,10), 'Vendor payment (GRN)', grn_no, '', -amount, method FROM grn_payments
          UNION ALL
          SELECT substr(p.date,1,10), 'Expense payment', COALESCE(e.voucher_no,''), COALESCE(e.payee,''), -p.amount, p.method
            FROM expense_payments p LEFT JOIN expenses e ON e.id=p.expense_id
        ) WHERE d BETWEEN ? AND ? ORDER BY d DESC'''), [f, to]);
      var inn = 0.0, out = 0.0;
      for (final r in rows) {
        final a = _d(r['amount']);
        if (a >= 0) { inn += a; } else { out += -a; }
      }
      return _table(rows, [_k('d'), _k('kind'), _k('ref'), _k('party'), _m('amount'), _k('method')],
          'In: ${fmt(inn)}   Out: ${fmt(out)}   Net: ${fmt(inn - out)}');
    },
  ),
  ReportDef(
    id: 'sales_returns', group: 'Sales & Purchase', icon: '↩', title: 'Sales Return / Refund Report',
    cols: const [
      RCol('Return No', 130), RCol('Date', 90), RCol('Original Invoice', 120), RCol('Customer', 140),
      RCol('Cash Refund', 100, right: true), RCol('Due Adjust', 100, right: true), RCol('Store Credit', 100, right: true), RCol('Mode', 90),
    ],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT return_no, substr(date,1,10) AS d, original_bill_no, customer_name, refund_amount, adjust_due_amount, store_credit_amount, refund_mode
        FROM sales_returns WHERE substr(date,1,10) BETWEEN ? AND ? ORDER BY id DESC LIMIT 2000'''), [f, to]);
      final tot = _sum(rows, 'refund_amount') + _sum(rows, 'adjust_due_amount') + _sum(rows, 'store_credit_amount');
      return _table(rows, [_k('return_no'), _k('d'), _k('original_bill_no'), _k('customer_name'), _m('refund_amount'), _m('adjust_due_amount'), _m('store_credit_amount'), _k('refund_mode')],
          'Returns: ${rows.length}   Total impact: ${fmt(tot)}');
    },
  ),
  ReportDef(
    id: 'due_collections', group: 'Sales & Purchase', icon: '💳', title: 'Due Collection & Due Discount Report',
    cols: const [
      RCol('Date', 90), RCol('Receipt', 150), RCol('Customer', 140), RCol('Phone', 100),
      RCol('Collected', 100, right: true), RCol('Due Discount', 100, right: true), RCol('Method', 80), RCol('Note', 150),
    ],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT substr(date,1,10) AS d, receipt_no, customer_name, customer_phone, amount_paid, COALESCE(due_discount,0) AS due_discount, payment_method, COALESCE(notes,'') AS notes
        FROM customer_due_collections WHERE substr(date,1,10) BETWEEN ? AND ? ORDER BY id DESC LIMIT 2000'''), [f, to]);
      return _table(rows, [_k('d'), _k('receipt_no'), _k('customer_name'), _k('customer_phone'), _m('amount_paid'), _m('due_discount'), _k('payment_method'), _k('notes')],
          'Rows: ${rows.length}   Collected: ${fmt(_sum(rows, 'amount_paid'))}   Discount: ${fmt(_sum(rows, 'due_discount'))}');
    },
  ),
  ReportDef(
    id: 'txn_ledger', group: 'Documents & Logs', icon: '📜', title: 'Transaction Ledger / Audit Breakdown',
    cols: const [
      RCol('Time', 130), RCol('Type', 120), RCol('Ref', 130), RCol('Customer/Vendor', 130), RCol('Phone', 100),
      RCol('Debit', 90, right: true), RCol('Credit', 90, right: true), RCol('Due Δ', 90, right: true), RCol('Due Disc.', 90, right: true),
      RCol('Balance', 90, right: true), RCol('Method', 80), RCol('Note', 160),
    ],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT substr(ts,1,19) AS ts, entry_type, ref_no, party_name, party_phone, debit, credit, due_delta, due_discount, balance_after, method, note
        FROM transaction_ledger WHERE substr(ts,1,10) BETWEEN ? AND ? ORDER BY id DESC LIMIT 2000'''), [f, to]);
      return _table(rows, [_k('ts'), _k('entry_type'), _k('ref_no'), _k('party_name'), _k('party_phone'), _m('debit'), _m('credit'), _m('due_delta'), _m('due_discount'), _m('balance_after'), _k('method'), _k('note')],
          '${rows.length} ledger entries (immutable audit trail)');
    },
  ),
  ReportDef(
    id: 'client_due', group: 'Sales & Purchase', icon: '💳', title: 'Client Due Statement (invoice-wise)', hasDate: false,
    cols: const [
      RCol('Bill No', 110), RCol('Date', 90), RCol('Customer', 150), RCol('Phone', 100),
      RCol('Net Bill', 90, right: true), RCol('Paid', 90, right: true), RCol('Due', 90, right: true),
    ],
    run: _simple(_q(r'''
        SELECT bill_no, substr(date,1,10) AS d, customer_name, customer_phone, total, paid_amount, due_amount
        FROM sales WHERE COALESCE(sale_mode,'STOCK_SELL')='STOCK_SELL' AND due_amount>0.005 AND COALESCE(status,'Completed')!='Cancelled' ORDER BY customer_name, date'''),
        [_k('bill_no'), _k('d'), _k('customer_name'), _k('customer_phone'), _m('total'), _m('paid_amount'), _m('due_amount')],
        dateParams: 0,
        summary: (r) => 'Invoices: ${r.length}   Total due: ${fmt(_sum(r, 'due_amount'))}'),
  ),

  // ---- Expense ----
  ReportDef(
    id: 'exp_register', group: 'Expense', icon: '💸', title: 'Expense Register (voucher-wise)',
    cols: const [
      RCol('Voucher', 100), RCol('Date', 90), RCol('Category', 120), RCol('Payee', 120),
      RCol('Amount', 90, right: true), RCol('Paid', 90, right: true), RCol('Due', 90, right: true), RCol('Method', 80), RCol('Description', 160),
    ],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT voucher_no, substr(date,1,10) AS d, category, payee, amount, paid_amount, amount-paid_amount AS due,
               payment_method, description
        FROM expenses WHERE COALESCE(voided,0)=0 AND substr(date,1,10) BETWEEN ? AND ?
        ORDER BY date DESC, id DESC'''), [f, to]);
      return _table(rows, [_k('voucher_no'), _k('d'), _k('category'), _k('payee'), _m('amount'), _m('paid_amount'), _m('due'), _k('payment_method'), _k('description')],
          'Vouchers: ${rows.length}   Amount: ${fmt(_sum(rows, 'amount'))}   Paid: ${fmt(_sum(rows, 'paid_amount'))}   Due: ${fmt(_sum(rows, 'due'))}');
    },
  ),
  ReportDef(
    id: 'exp_category', group: 'Expense', icon: '💸', title: 'Expense Category Summary + Budget vs Actual',
    cols: const [
      RCol('Category', 150), RCol('Vouchers', 70, right: true), RCol('Actual', 100, right: true),
      RCol('Monthly Budget', 110, right: true), RCol('Budget - Actual', 110, right: true),
    ],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT e.category AS category, COUNT(*) AS cnt, SUM(e.amount) AS actual, COALESCE(MAX(c.monthly_budget),0) AS budget,
               COALESCE(MAX(c.monthly_budget),0)-SUM(e.amount) AS diff
        FROM expenses e LEFT JOIN expense_categories c ON c.name=e.category
        WHERE COALESCE(e.voided,0)=0 AND substr(e.date,1,10) BETWEEN ? AND ?
        GROUP BY e.category ORDER BY actual DESC'''), [f, to]);
      return _table(rows, [_k('category'), _n('cnt'), _m('actual'), _m('budget'), _m('diff')],
          'Total expense: ${fmt(_sum(rows, 'actual'))}   (budget is per month)');
    },
  ),
  ReportDef(
    id: 'exp_monthly', group: 'Expense', icon: '💸', title: 'Expense Monthly Trend',
    cols: const [RCol('Month', 90), RCol('Vouchers', 80, right: true), RCol('Amount', 110, right: true), RCol('Paid', 110, right: true), RCol('Due', 110, right: true)],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT substr(date,1,7) AS m, COUNT(*) AS cnt, SUM(amount) AS amount, SUM(paid_amount) AS paid, SUM(amount-paid_amount) AS due
        FROM expenses WHERE COALESCE(voided,0)=0 AND substr(date,1,10) BETWEEN ? AND ?
        GROUP BY m ORDER BY m DESC'''), [f, to]);
      return _table(rows, [_k('m'), _n('cnt'), _m('amount'), _m('paid'), _m('due')], 'Total: ${fmt(_sum(rows, 'amount'))}');
    },
  ),
  ReportDef(
    id: 'exp_payee', group: 'Expense', icon: '💸', title: 'Expense Payee / Vendor Summary',
    cols: const [RCol('Payee', 170), RCol('Vouchers', 80, right: true), RCol('Amount', 110, right: true), RCol('Paid', 110, right: true), RCol('Due', 110, right: true)],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT COALESCE(NULLIF(payee,''),'(no payee)') AS payee, COUNT(*) AS cnt, SUM(amount) AS amount, SUM(paid_amount) AS paid,
               SUM(amount-paid_amount) AS due
        FROM expenses WHERE COALESCE(voided,0)=0 AND substr(date,1,10) BETWEEN ? AND ?
        GROUP BY 1 ORDER BY amount DESC'''), [f, to]);
      return _table(rows, [_k('payee'), _n('cnt'), _m('amount'), _m('paid'), _m('due')], 'Total: ${fmt(_sum(rows, 'amount'))}');
    },
  ),
  ReportDef(
    id: 'exp_method', group: 'Expense', icon: '💸', title: 'Expense Payment-Method (cash-out) Summary',
    cols: const [RCol('Method', 140), RCol('Payments', 80, right: true), RCol('Cash-out', 120, right: true)],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT COALESCE(NULLIF(p.method,''),'(none)') AS method, COUNT(*) AS cnt, SUM(p.amount) AS amount
        FROM expense_payments p WHERE substr(p.date,1,10) BETWEEN ? AND ?
        GROUP BY 1 ORDER BY amount DESC'''), [f, to]);
      return _table(rows, [_k('method'), _n('cnt'), _m('amount')], 'Total cash-out: ${fmt(_sum(rows, 'amount'))}');
    },
  ),
  ReportDef(
    id: 'exp_payable', group: 'Expense', icon: '💸', title: 'Expense Payable (Due) Statement', hasDate: false,
    cols: const [
      RCol('Voucher', 100), RCol('Date', 90), RCol('Category', 120), RCol('Payee', 130),
      RCol('Amount', 90, right: true), RCol('Paid', 90, right: true), RCol('Due', 90, right: true),
    ],
    run: _simple(_q(r'''
        SELECT voucher_no, substr(date,1,10) AS d, category, payee, amount, paid_amount, amount-paid_amount AS due
        FROM expenses WHERE COALESCE(voided,0)=0 AND amount-paid_amount>0.005 ORDER BY date, id'''),
        [_k('voucher_no'), _k('d'), _k('category'), _k('payee'), _m('amount'), _m('paid_amount'), _m('due')],
        dateParams: 0,
        summary: (r) => 'Unpaid vouchers: ${r.length}   Payable: ${fmt(_sum(r, 'due'))}'),
  ),
  ReportDef(
    id: 'exp_payments', group: 'Expense', icon: '💸', title: 'Expense Payments Ledger (cash-out audit)',
    cols: const [
      RCol('Date', 90), RCol('Voucher', 100), RCol('Payee', 130), RCol('Amount', 90, right: true), RCol('Method', 80), RCol('Ref', 100), RCol('Notes', 140),
    ],
    run: _simple(_q(r'''
        SELECT substr(p.date,1,10) AS d, e.voucher_no AS voucher_no, e.payee AS payee, p.amount AS amount, p.method AS method,
               p.ref AS ref, p.notes AS notes
        FROM expense_payments p LEFT JOIN expenses e ON e.id=p.expense_id
        WHERE substr(p.date,1,10) BETWEEN ? AND ? ORDER BY p.date DESC, p.id DESC'''),
        [_k('d'), _k('voucher_no'), _k('payee'), _m('amount'), _k('method'), _k('ref'), _k('notes')],
        summary: (r) => 'Payments: ${r.length}   Total: ${fmt(_sum(r, 'amount'))}'),
  ),

  // ---- Stock & profit ----
  ReportDef(
    id: 'item_profit', group: 'Stock & Profit', icon: '📈', title: 'Item wise Profit',
    cols: const [
      RCol('Code', 80), RCol('Item', 190), RCol('Qty', 60, right: true), RCol('Net Sales (ex-VAT)', 100, right: true),
      RCol('FIFO Cost', 100, right: true), RCol('Profit', 100, right: true), RCol('Margin', 70, right: true),
    ],
    run: _runItemProfit,
  ),
  ReportDef(
    id: 'stock_valuation', group: 'Stock & Profit', icon: '📦', title: 'Stock Valuation', hasDate: false,
    cols: const [
      RCol('Code', 80), RCol('Item', 190), RCol('Stock', 60, right: true), RCol('Cost', 80, right: true), RCol('Sell', 80, right: true),
      RCol('Cost Value', 100, right: true), RCol('Sell Value', 100, right: true),
    ],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT code, name, stock, purchase_price, price, stock*purchase_price AS cv, stock*price AS sv
        FROM products WHERE COALESCE(is_active,1)=1 AND COALESCE(item_type,'')!='Service' AND stock>0
        ORDER BY cv DESC'''));
      return _table(rows, [_k('code'), _k('name'), _n('stock'), _m('purchase_price'), _m('price'), _m('cv'), _m('sv')],
          'Items: ${rows.length}   Cost value: ${fmt(_sum(rows, 'cv'))}   Sell value: ${fmt(_sum(rows, 'sv'))}');
    },
  ),
  ReportDef(
    id: 'low_stock', group: 'Stock & Profit', icon: '🔻', title: 'Low Stock List', hasDate: false,
    cols: const [RCol('Code', 80), RCol('Item', 200), RCol('Stock', 70, right: true), RCol('Reorder', 70, right: true), RCol('Cost', 80, right: true)],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT code, name, stock, COALESCE(reorder_level,0) AS reorder_level, purchase_price
        FROM products WHERE COALESCE(is_active,1)=1 AND COALESCE(item_type,'')!='Service'
          AND stock <= CASE WHEN COALESCE(reorder_level,0)>0 THEN reorder_level ELSE 5 END
        ORDER BY stock, name'''));
      return _table(rows, [_k('code'), _k('name'), _n('stock'), _n('reorder_level'), _m('purchase_price')], 'Low items: ${rows.length}');
    },
  ),
  ReportDef(
    id: 'price_history', group: 'Stock & Profit', icon: '🏷️', title: 'Price History',
    cols: const [
      RCol('Date', 90), RCol('Code', 80), RCol('Old Buy', 80, right: true), RCol('New Buy', 80, right: true),
      RCol('Old Sell', 80, right: true), RCol('New Sell', 80, right: true), RCol('Note', 140),
    ],
    run: _simple(_q(r'''
        SELECT substr(date,1,10) AS d, code, old_buy, new_buy, old_sell, new_sell, note
        FROM price_history WHERE substr(date,1,10) BETWEEN ? AND ? ORDER BY date DESC, id DESC'''),
        [_k('d'), _k('code'), _m('old_buy'), _m('new_buy'), _m('old_sell'), _m('new_sell'), _k('note')]),
  ),

  // ---- Day close / accounts ----
  ReportDef(
    id: 'day_close', group: 'Day Close & Accounts', icon: '📅', title: 'Day Close / Cash',
    cols: const [
      RCol('Day', 90), RCol('Track', 70), RCol('Status', 80), RCol('Closed At', 140), RCol('By', 80),
      RCol('Cash Variance', 100, right: true), RCol('Override Reason', 160),
    ],
    run: _simple(_q(r'''
        SELECT day_key, track, status, closed_at, closed_by, cash_variance, override_reason
        FROM day_closes WHERE day_key BETWEEN ? AND ? ORDER BY day_key DESC, id DESC'''),
        [_k('day_key'), _k('track'), _k('status'), _k('closed_at'), _k('closed_by'), _m('cash_variance'), _k('override_reason')]),
  ),
  ReportDef(
    id: 'eod_summary', group: 'Day Close & Accounts', icon: '🌙', title: 'EOD Close Summary (day-wise)',
    cols: const [
      RCol('Date', 90), RCol('Bills', 60, right: true), RCol('Sales', 100, right: true), RCol('Collected', 100, right: true),
      RCol('Expense', 100, right: true), RCol('Net Cash', 100, right: true),
    ],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT d, SUM(bills) AS bills, SUM(sales) AS sales, SUM(coll) AS coll, SUM(exp) AS exp, SUM(coll)-SUM(exp) AS net FROM (
          SELECT substr(date,1,10) AS d, 1 AS bills, total AS sales, paid_amount AS coll, 0 AS exp
            FROM sales WHERE COALESCE(sale_mode,'STOCK_SELL')='STOCK_SELL' AND COALESCE(status,'Completed')!='Cancelled'
          UNION ALL SELECT substr(date,1,10), 0, 0, amount_paid, 0 FROM customer_due_collections
          UNION ALL SELECT substr(date,1,10), 0, 0, 0, amount FROM expenses WHERE COALESCE(voided,0)=0
        ) WHERE d BETWEEN ? AND ? GROUP BY d ORDER BY d DESC'''), [f, to]);
      return _table(rows, [_k('d'), _n('bills'), _m('sales'), _m('coll'), _m('exp'), _m('net')],
          'Days: ${rows.length}   Sales: ${fmt(_sum(rows, 'sales'))}   Collected: ${fmt(_sum(rows, 'coll'))}   Expense: ${fmt(_sum(rows, 'exp'))}');
    },
  ),
  ReportDef(
    id: 'eod_fixlog', group: 'Day Close & Accounts', icon: '🌙', title: 'EOD Fix Log (AUTO_RECONCILE)',
    cols: const [RCol('Created', 140), RCol('Day', 90), RCol('Track', 70), RCol('Rule', 120), RCol('Target', 110), RCol('Detail', 200), RCol('Source', 80)],
    run: _simple(_q(r'''
        SELECT created_at, day_key, track, rule, target, detail, source
        FROM eod_fix_logs WHERE substr(created_at,1,10) BETWEEN ? AND ? ORDER BY id DESC'''),
        [_k('created_at'), _k('day_key'), _k('track'), _k('rule'), _k('target'), _k('detail'), _k('source')]),
  ),
  ReportDef(
    id: 'daily_income', group: 'Day Close & Accounts', icon: '📋', title: 'Daily Income Statement',
    cols: const [
      RCol('Particulars / Account Head', 240), RCol('Details / Channel', 160), RCol('Amount (BDT)', 111, right: true),
    ],
    run: _runDailyIncome,
  ),
  ReportDef(
    id: 'pnl', group: 'Day Close & Accounts', icon: '💹', title: 'Profit & Loss (P&L)',
    cols: const [
      RCol('Account Head', 230), RCol('Category / Notes', 170), RCol('Amount (BDT)', 111, right: true),
    ],
    run: _runPnl,
  ),
  ReportDef(
    id: 'balance_sheet', group: 'Day Close & Accounts', icon: '⚖️', title: 'Balance Sheet (GL, as of To date)',
    cols: const [RCol('Code', 70), RCol('Account', 190), RCol('Class', 90), RCol('Debit', 100, right: true), RCol('Credit', 100, right: true), RCol('Balance', 110, right: true)],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT a.code AS code, a.name AS name, a.aclass AS aclass, a.normal AS normal,
               COALESCE(SUM(l.debit),0) AS dr, COALESCE(SUM(l.credit),0) AS cr
        FROM kme_gl_accounts a
        LEFT JOIN kme_gl_line l ON l.account_code=a.code
          AND l.journal_id IN (SELECT id FROM kme_gl_journal WHERE status IN ('POSTED','REVERSED') AND jdate<=?)
        GROUP BY a.code, a.name, a.aclass, a.normal ORDER BY a.code'''), [to]);
      var assets = 0.0, liab = 0.0, eq = 0.0, inc = 0.0, ex = 0.0;
      final out = <List<String>>[];
      for (final r in rows) {
        final dr = _d(r['dr']), cr = _d(r['cr']);
        if (dr == 0 && cr == 0) continue;
        final bal = t(r['normal']) == 'CR' ? cr - dr : dr - cr;
        switch (t(r['aclass'])) {
          case 'ASSET': assets += bal;
          case 'LIABILITY': liab += bal;
          case 'EQUITY': eq += bal;
          case 'INCOME': inc += bal;
          case 'EXPENSE': ex += bal;
          default: break;
        }
        out.add([t(r['code']), t(r['name']), t(r['aclass']), fmt(dr), fmt(cr), fmt(bal)]);
      }
      final profit = inc - ex;
      return ReportData(out, 'Assets: ${fmt(assets)}   Liabilities: ${fmt(liab)}   Equity: ${fmt(eq)}   Profit to date: ${fmt(profit)}');
    },
  ),
  ReportDef(
    id: 'cash_bank', group: 'Day Close & Accounts', icon: '🏦', title: 'Cash & Bank Ledger',
    cols: const [
      RCol('Date', 90), RCol('Source', 90), RCol('Ref', 110), RCol('Account', 140),
      RCol('Debit', 90, right: true), RCol('Credit', 90, right: true), RCol('Memo', 160),
    ],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT j.jdate AS d, j.src_type AS src, j.src_no AS ref, a.name AS account, l.debit AS debit, l.credit AS credit, l.memo AS memo
        FROM kme_gl_line l JOIN kme_gl_journal j ON j.id=l.journal_id JOIN kme_gl_accounts a ON a.code=l.account_code
        WHERE (LOWER(a.name) LIKE '%cash%' OR LOWER(a.name) LIKE '%bank%') AND j.status IN ('POSTED','REVERSED')
          AND substr(j.jdate,1,10) BETWEEN ? AND ?
        ORDER BY j.jdate DESC, j.id DESC'''), [f, to]);
      return _table(rows, [_dt('d'), _k('src'), _k('ref'), _k('account'), _m('debit'), _m('credit'), _k('memo')],
          'In (debit): ${fmt(_sum(rows, 'debit'))}   Out (credit): ${fmt(_sum(rows, 'credit'))}');
    },
  ),

  // ---- Documents, serials, logs ----
  ReportDef(
    id: 'quotations', group: 'Documents & Logs', icon: '📄', title: 'Quotations / Estimate',
    cols: const [
      RCol('Quote No', 110), RCol('Date', 90), RCol('Valid Until', 90), RCol('Customer', 140),
      RCol('Total', 100, right: true), RCol('Status', 80), RCol('Bill No', 100),
    ],
    run: _simple(_q(r'''
        SELECT quote_no, substr(date,1,10) AS d, valid_until, customer_name, total, status, converted_bill_no
        FROM quotations WHERE substr(date,1,10) BETWEEN ? AND ? ORDER BY date DESC, id DESC'''),
        [_k('quote_no'), _k('d'), _k('valid_until'), _k('customer_name'), _m('total'), _k('status'), _k('converted_bill_no')],
        summary: (r) => 'Quotations: ${r.length}   Total: ${fmt(_sum(r, 'total'))}'),
  ),
  ReportDef(
    id: 'serial_inventory', group: 'Documents & Logs', icon: '🔢', title: 'Serial Inventory', hasDate: false,
    cols: const [
      RCol('Serial', 140), RCol('Item', 180), RCol('Status', 80), RCol('GRN', 100), RCol('Sold Bill', 110),
      RCol('Warranty Start', 100), RCol('Warranty End', 100),
    ],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT s.serial_no AS serial_no, COALESCE(p.name,s.product_id) AS name, s.status AS status, s.grn_no AS grn_no,
               s.sale_bill_no AS sale_bill_no, s.warranty_start AS ws, s.warranty_end AS we
        FROM product_serials s LEFT JOIN products p ON p.code=s.product_id ORDER BY s.id DESC LIMIT 5000'''));
      final inStock = rows.where((r) => t(r['status']) == 'IN_STOCK').length;
      return _table(rows, [_k('serial_no'), _k('name'), _k('status'), _k('grn_no'), _k('sale_bill_no'), _dt('ws'), _dt('we')],
          'Serials: ${rows.length}   In stock: $inStock   Sold: ${rows.length - inStock}');
    },
  ),
  ReportDef(
    id: 'audit_log', group: 'Documents & Logs', icon: '📝', title: 'Audit Log',
    cols: const [RCol('Date', 140), RCol('Action', 140), RCol('Detail', 260)],
    run: _simple(_q(r'''
        SELECT date, action, detail FROM audit_log WHERE substr(date,1,10) BETWEEN ? AND ? ORDER BY id DESC LIMIT 5000'''),
        [_k('date'), _k('action'), _k('detail')]),
  ),
  ReportDef(
    id: 'barcode_scans', group: 'Documents & Logs', icon: '📷', title: 'Barcode Scan Log',
    cols: const [RCol('Time', 140), RCol('Payload', 160), RCol('Context', 100), RCol('Matched Code', 110), RCol('Action', 100)],
    run: _simple(_q(r'''
        SELECT ts, payload, context, matched_code, action FROM barcode_scans
        WHERE substr(ts,1,10) BETWEEN ? AND ? ORDER BY scan_id DESC LIMIT 5000'''),
        [_k('ts'), _k('payload'), _k('context'), _k('matched_code'), _k('action')]),
  ),
  ReportDef(
    id: 'barcode_labels', group: 'Documents & Logs', icon: '🏷️', title: 'Barcode Labels (Sticker list)', hasDate: false,
    cols: const [RCol('Code', 80), RCol('Item', 200), RCol('Barcode', 140), RCol('Price', 90, right: true)],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT code, name, COALESCE(NULLIF(primary_barcode,''),code) AS barcode, price
        FROM products WHERE COALESCE(is_active,1)=1 AND COALESCE(item_type,'')!='Service' ORDER BY name'''));
      return _table(rows, [_k('code'), _k('name'), _k('barcode'), _m('price')], 'Labels: ${rows.length}');
    },
  ),
  ReportDef(
    id: 'pack_barcodes', group: 'Documents & Logs', icon: '📦', title: 'Pack / Extra Barcodes', hasDate: false,
    cols: const [RCol('Code', 80), RCol('Item', 200), RCol('Extra Barcode', 150), RCol('Label', 120)],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT b.product_id AS code, COALESCE(p.name,'') AS name, b.barcode_value AS barcode, b.label AS label
        FROM product_barcodes b LEFT JOIN products p ON p.code=b.product_id ORDER BY b.id DESC'''));
      return _table(rows, [_k('code'), _k('name'), _k('barcode'), _k('label')], 'Extra barcodes: ${rows.length}');
    },
  ),

  // ---- Service / warranty / AMC ----
  ReportDef(
    id: 'service_summary', group: 'Service & Warranty', icon: '🛠️', title: 'Service Summary',
    cols: const [
      RCol('Status', 110), RCol('Tickets', 70, right: true), RCol('Billed', 100, right: true),
      RCol('Paid', 100, right: true), RCol('Due', 100, right: true),
    ],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT COALESCE(NULLIF(status,''),'(none)') AS status, COUNT(*) AS cnt, SUM(final_amount) AS billed,
               SUM(paid_amount) AS paid, SUM(due_amount) AS due
        FROM service_tickets WHERE substr(date,1,10) BETWEEN ? AND ? GROUP BY 1 ORDER BY cnt DESC'''), [f, to]);
      return _table(rows, [_k('status'), _n('cnt'), _m('billed'), _m('paid'), _m('due')],
          'Tickets: ${rows.fold<int>(0, (a, r) => a + _d(r['cnt']).toInt())}   Billed: ${fmt(_sum(rows, 'billed'))}   Due: ${fmt(_sum(rows, 'due'))}');
    },
  ),
  ReportDef(
    id: 'warranty_vs_paid', group: 'Service & Warranty', icon: '🛡️', title: 'Warranty vs Paid',
    cols: const [
      RCol('Service Type', 130), RCol('Tickets', 70, right: true), RCol('Billed', 100, right: true),
      RCol('Paid', 100, right: true), RCol('Due', 100, right: true),
    ],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT COALESCE(NULLIF(service_type,''),'(none)') AS stype, COUNT(*) AS cnt, SUM(final_amount) AS billed,
               SUM(paid_amount) AS paid, SUM(due_amount) AS due
        FROM service_tickets WHERE substr(date,1,10) BETWEEN ? AND ? GROUP BY 1 ORDER BY cnt DESC'''), [f, to]);
      return _table(rows, [_k('stype'), _n('cnt'), _m('billed'), _m('paid'), _m('due')], 'Types: ${rows.length}');
    },
  ),
  ReportDef(
    id: 'warranty_mgmt', group: 'Service & Warranty', icon: '🛠', title: 'Warranty Management', hasDate: false,
    open: () => const WarrantyScreen(),
  ),
  ReportDef(
    id: 'product_warranty', group: 'Service & Warranty', icon: '🛡️', title: 'Product Warranty Details (customer + vendor)',
    cols: const [
      RCol('Bill', 100), RCol('Sold', 90), RCol('Item', 160), RCol('Serial', 110), RCol('Customer', 130), RCol('Months', 60, right: true),
      RCol('Cust. End', 90), RCol('Cust. Left', 80, right: true), RCol('Vendor', 120), RCol('Bought', 90), RCol('Vendor End', 90), RCol('Vendor Left', 80, right: true),
    ],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT bill_no, substr(sale_date,1,10) AS sd, product, serial, customer, months, end_date, vendor, purchase_date, vendor_end
        FROM kme_warranty WHERE substr(sale_date,1,10) BETWEEN ? AND ? ORDER BY id DESC'''), [f, to]);
      var active = 0;
      final out = <List<String>>[];
      for (final r in rows) {
        final cl = t(r['end_date']).isEmpty ? '' : _daysLeft(t(r['end_date']));
        final vl = t(r['vendor_end']).isEmpty ? '' : _daysLeft(t(r['vendor_end']));
        if (cl is int && cl >= 0) active++;
        out.add([
          t(r['bill_no']), t(r['sd']), t(r['product']), t(r['serial']), t(r['customer']), qty(r['months']), d10(r['end_date']),
          cl is int ? (cl >= 0 ? '$cl d' : 'Expired') : '', t(r['vendor']), d10(r['purchase_date']), d10(r['vendor_end']),
          vl is int ? (vl >= 0 ? '$vl d' : 'Expired') : '',
        ]);
      }
      return ReportData(out, 'Warranties: ${rows.length}   Customer warranty active: $active');
    },
  ),
  ReportDef(
    id: 'amc', group: 'Service & Warranty', icon: '📄', title: 'AMC & Maintenance', hasDate: false,
    cols: const [
      RCol('Contract', 100), RCol('Client', 140), RCol('Product', 150), RCol('Start', 90), RCol('End', 90),
      RCol('Visits', 70, right: true), RCol('Amount', 90, right: true), RCol('Paid', 90, right: true), RCol('Active', 60),
    ],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT contract_no, client_name, product_name, start_date, end_date, visits_done || '/' || visits_total AS visits,
               amount, paid_amount, CASE WHEN COALESCE(active,1)=1 THEN 'Yes' ELSE 'No' END AS active
        FROM amc_contracts ORDER BY id DESC'''));
      return _table(rows, [_k('contract_no'), _k('client_name'), _k('product_name'), _dt('start_date'), _dt('end_date'), _k('visits'), _m('amount'), _m('paid_amount'), _k('active')],
          'Contracts: ${rows.length}   Amount: ${fmt(_sum(rows, 'amount'))}   Paid: ${fmt(_sum(rows, 'paid_amount'))}');
    },
  ),
  ReportDef(
    id: 'spare_parts', group: 'Service & Warranty', icon: '🔧', title: 'Spare Parts Usage',
    cols: const [RCol('Code', 90), RCol('Part', 190), RCol('Qty', 60, right: true), RCol('Billed', 100, right: true), RCol('Cost', 100, right: true)],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT code, name, SUM(qty) AS qty, SUM(total) AS total, SUM(cost_total) AS cost
        FROM service_parts WHERE substr(date,1,10) BETWEEN ? AND ? GROUP BY code, name ORDER BY total DESC'''), [f, to]);
      return _table(rows, [_k('code'), _k('name'), _n('qty'), _m('total'), _m('cost')], 'Parts: ${rows.length}   Billed: ${fmt(_sum(rows, 'total'))}');
    },
  ),
  ReportDef(
    id: 'technician', group: 'Service & Warranty', icon: '👨‍🔧', title: 'Technician Performance',
    cols: const [RCol('Technician', 150), RCol('Tickets', 70, right: true), RCol('Billed', 100, right: true), RCol('Paid', 100, right: true)],
    run: (db, f, to) async {
      final rows = await db.rawQuery(_q(r'''
        SELECT COALESCE(NULLIF(technician,''),'(unassigned)') AS tech, COUNT(*) AS cnt, SUM(final_amount) AS billed, SUM(paid_amount) AS paid
        FROM service_tickets WHERE substr(date,1,10) BETWEEN ? AND ? GROUP BY 1 ORDER BY cnt DESC'''), [f, to]);
      return _table(rows, [_k('tech'), _n('cnt'), _m('billed'), _m('paid')], 'Technicians: ${rows.length}');
    },
  ),
  ReportDef(
    id: 'client_service', group: 'Service & Warranty', icon: '📜', title: 'Client Service History',
    cols: const [
      RCol('Ticket', 100), RCol('Date', 90), RCol('Client', 140), RCol('Product', 150), RCol('Serial', 110),
      RCol('Type', 80), RCol('Status', 90), RCol('Billed', 90, right: true), RCol('Due', 90, right: true),
    ],
    run: _simple(_q(r'''
        SELECT ticket_no, substr(date,1,10) AS d, client_name, product_name, serial, service_type, status, final_amount, due_amount
        FROM service_tickets WHERE substr(date,1,10) BETWEEN ? AND ? ORDER BY date DESC, id DESC'''),
        [_k('ticket_no'), _k('d'), _k('client_name'), _k('product_name'), _k('serial'), _k('service_type'), _k('status'), _m('final_amount'), _m('due_amount')],
        summary: (r) => 'Tickets: ${r.length}   Billed: ${fmt(_sum(r, 'final_amount'))}   Due: ${fmt(_sum(r, 'due_amount'))}'),
  ),

  // ---- Direct sell (isolated) ----
  ReportDef(
    id: 'ds_bills', group: 'Direct Sell', icon: '🧾', title: 'Direct Sell Bills (isolated)',
    cols: const [
      // Keep the APK's original columns and append the desktop v7.68 fields.
      RCol('Bill No', 110), RCol('Date', 90), RCol('Customer', 170), RCol('Mode', 90),
      RCol('Net Bill', 90, right: true), RCol('Paid', 90, right: true), RCol('Due', 90, right: true),
      RCol('Items', 55), RCol('Live Due', 85, right: true), RCol('Return (direct)', 90, right: true),
      RCol('Channel', 80), RCol('Est. Profit', 85, right: true), RCol('Recon Period', 90),
      RCol('VAT (DS)', 75, right: true),
    ],
    run: (db, f, to) async {
      // ds_bills_rows: only DIRECT_SELL, not every non-stock sale mode. The
      // collection map includes legacy rows and return due_adjust, just like
      // the desktop Bills and Due Collection windows.
      final collected = await dsCollectedMap(db);
      final returned = <String, double>{};
      for (final r in await db.rawQuery(
          'SELECT original_bill_no, SUM(COALESCE(refund_amount,0)+COALESCE(due_adjust,0)) ret '
          'FROM direct_sell_returns GROUP BY 1')) {
        final bill = t(r['original_bill_no']);
        if (bill.isNotEmpty) returned[bill] = _d(r['ret']);
      }
      final rows = <Rec>[];
      for (final r in await db.rawQuery(_q(r'''
        SELECT bill_no, substr(date,1,10) AS d, COALESCE(customer_name,'') n, COALESCE(customer_phone,'') p,
               COALESCE(sale_mode,'STOCK_SELL') mode, COALESCE(items_count,0) items, COALESCE(total,0) total,
               COALESCE(paid_amount,0) paid, COALESCE(due_amount,0) due, COALESCE(payment_method,'') pm,
               COALESCE(ds_recon_period,'') rp, COALESCE(vat_amount,0) vat,
               COALESCE((SELECT SUM(sd.cost_price*sd.qty) FROM sales_details sd WHERE sd.sale_id=sales.id),0) cost
        FROM sales WHERE COALESCE(sale_mode,'STOCK_SELL')='DIRECT_SELL'
          AND COALESCE(status,'Completed')!='Cancelled' AND substr(date,1,10) BETWEEN ? AND ?
        ORDER BY date, id'''), [f, to])) {
        final bill = t(r['bill_no']);
        final live = _round2(_d(r['due']) - (collected[bill] ?? 0));
        rows.add({
          'd': r['d'], 'bill': bill, 'cust': '${t(r['n'])} ${t(r['p'])}'.trim(), 'mode': r['mode'],
          'items': r['items'], 'total': r['total'], 'paid': r['paid'], 'due': r['due'],
          'live': live < 0 ? 0 : live, 'ret': returned[bill] ?? 0,
          'ch': dsNormChannel(t(r['pm'])), 'profit': _d(r['total']) - _d(r['cost']),
          'rp': t(r['rp']).isEmpty ? 'অমীমাংসিত' : r['rp'], 'vat': r['vat'],
        });
      }
      final gross = _sum(rows, 'total');
      final ret = _sum(rows, 'ret');
      return _table(rows, [
        _k('bill'), _dt('d'), _k('cust'), _k('mode'), _m('total'), _m('paid'), _m('due'),
        _n('items'), _m('live'), _m('ret'), _k('ch'), _m('profit'), _k('rp'), _m('vat'),
      ], 'Bills: ${rows.length}   |   Net: ${fmt(gross)}   |   Paid: ${fmt(_sum(rows, 'paid'))}   |   '
          'Due: ${fmt(_sum(rows, 'due'))}   |   Live due: ${fmt(_sum(rows, 'live'))}   |   '
          'Return: ${fmt(ret)}   |   Net after returns: ${fmt(gross - ret)}   |   VAT (DS): ${fmt(_sum(rows, 'vat'))}   |   '
          'Est. profit: ${fmt(_sum(rows, 'profit'))} BDT   |   '
          'No main stock/P&L/balance-sheet effect before Reconciliation Post.');
    },
  ),
  ReportDef(
    id: 'ds_channel', group: 'Direct Sell', icon: '📡', title: 'Direct Sell Channel Watch',
    cols: const [
      RCol('Channel', 90), RCol('Bill Paid (in)', 100, right: true), RCol('Collection cash', 100, right: true),
      RCol('Advance (in)', 95, right: true), RCol('Refund (out)', 95, right: true), RCol('Expense (out)', 95, right: true),
      RCol('Net Received', 100, right: true), RCol('Paid Bills', 70, right: true),
    ],
    run: (db, f, to) async {
      final m = await dsChannelSplit(db, f, to);
      final rows = <List<String>>[];
      var bp = 0.0, co = 0.0, ad = 0.0, rf = 0.0, ex = 0.0, net = 0.0;
      m.forEach((ch, v) {
        if (v.empty) return;
        bp += v.billPaid; co += v.collection; ad += v.advance; rf += v.refund; ex += v.expense; net += v.net;
        rows.add([ch, fmt(v.billPaid), fmt(v.collection), fmt(v.advance), fmt(v.refund), fmt(v.expense), fmt(v.net), '${v.bills}']);
      });
      return ReportData(rows,
          'Bill ${fmt(bp)} + Collection ${fmt(co)} + Advance ${fmt(ad)} - Refund ${fmt(rf)} - Expense ${fmt(ex)} = Net received ${fmt(net)}');
    },
  ),
  ReportDef(
    id: 'ds_adjusted', group: 'Direct Sell', icon: '📑', title: 'Direct Sell Adjusted Summary 🔒', locked: true, hasDate: true,
    cols: const [
      // Original APK columns first; the additional posted-layer fields are
      // additive, so no existing report option is removed.
      RCol('Type', 70), RCol('Period', 90), RCol('Final Sales', 100, right: true), RCol('Actual Cost', 100, right: true),
      RCol('Adj Expense', 100, right: true), RCol('Adj Discount', 100, right: true), RCol('Est. Profit', 100, right: true), RCol('Status', 80),
      RCol('Included bill-months', 150), RCol('Cash Received', 100, right: true), RCol('Due (direct)', 100, right: true),
      RCol('Main Stock Sales', 110, right: true), RCol('Grand total', 100, right: true), RCol('Modified?', 80),
      RCol('Posted At', 120), RCol('Posted By', 100),
    ],
    run: (db, f, to) async {
      final rows = <Rec>[];
      for (final r in await db.rawQuery(_q(r'''
        SELECT period_type, period_key, final_sales, actual_cost, adj_expense, adj_discount, est_profit, status,
               included_months, cash_received, due_outstanding, posted_at, posted_by, modified
        FROM direct_sell_reconciliations ORDER BY period_key DESC, id DESC'''))) {
        final key = t(r['period_key']);
        final parts = key.split('-');
        final year = int.tryParse(parts.first) ?? 0;
        if (year <= 0) continue;
        final parsedMonth = parts.length > 1 ? int.tryParse(parts[1]) ?? 1 : 1;
        final month = parsedMonth < 1 ? 1 : parsedMonth > 12 ? 12 : parsedMonth;
        final start = parts.length > 1 ? '$key-01' : '$key-01-01';
        // Use UTC only as a calendar formatter; local midnight converted to
        // UTC would otherwise move the period end back one day in UTC+6.
        final endDate = parts.length > 1 ? DateTime.utc(year, month + 1, 0) : DateTime.utc(year, 12, 31);
        final end = endDate.toIso8601String().substring(0, 10);
        // A posted period overlaps the report range when either its start or
        // its end falls inside the range (or the range contains the period).
        if (f.isNotEmpty && end.compareTo(f) < 0) continue;
        if (to.isNotEmpty && start.compareTo(to) > 0) continue;
        final main = await db.rawQuery(_q(r'''
          SELECT COALESCE(SUM(total),0) sales FROM sales
          WHERE COALESCE(sale_mode,'STOCK_SELL')='STOCK_SELL'
            AND substr(date,1,10) BETWEEN ? AND ?'''), [start, end]);
        final mainSales = main.isEmpty ? 0.0 : _d(main.first['sales']);
        final finalSales = _d(r['final_sales']);
        rows.add({
          ...r,
          'included': t(r['included_months']).isEmpty ? key : r['included_months'],
          'main': mainSales,
          'grand': mainSales + finalSales,
          'modified_text': ((r['modified'] as num?)?.toInt() ?? 0) != 0 ? 'Yes ⚠' : 'No',
          'posted_short': t(r['posted_at']).length > 16 ? t(r['posted_at']).substring(0, 16) : t(r['posted_at']),
        });
      }
      return _table(rows, [
        _k('period_type'), _k('period_key'), _m('final_sales'), _m('actual_cost'), _m('adj_expense'),
        _m('adj_discount'), _m('est_profit'), _k('status'), _k('included'), _m('cash_received'),
        _m('due_outstanding'), _m('main'), _m('grand'), _k('modified_text'), _k('posted_short'), _k('posted_by'),
      ], 'Periods: ${rows.length}   Est. profit: ${fmt(_sum(rows, 'est_profit'))}   |   '
          'Direct Sell adjusted sales: ${fmt(_sum(rows, 'final_sales'))}   |   cost: ${fmt(_sum(rows, 'actual_cost'))}   |   '
          'expense: ${fmt(_sum(rows, 'adj_expense'))}   |   discount: ${fmt(_sum(rows, 'adj_discount'))}   |   '
          'channel receipts: ${fmt(_sum(rows, 'cash_received'))}   |   main (stock) sales: ${fmt(_sum(rows, 'main'))}   |   '
          'Grand total: ${fmt(_sum(rows, 'grand'))} BDT');
    },
  ),
  ReportDef(
    id: 'ds_recon', group: 'Direct Sell', icon: '🧮', title: 'Direct Sell Reconciliation 🔒', locked: true, hasDate: false,
    open: () => const DirectSellReconciliationScreen(),
  ),
  ReportDef(
    id: 'ds_expense', group: 'Direct Sell', icon: '💸', title: 'Direct Sell Expense (isolated)',
    cols: const [RCol('Date', 90), RCol('Category', 130), RCol('Amount', 100, right: true), RCol('Method', 80), RCol('Note', 180), RCol('Period', 80)],
    run: _simple(_q(r'''
        SELECT substr(date,1,10) AS d, category, amount, payment_method, note, ds_recon_period
        FROM direct_sell_expenses WHERE substr(date,1,10) BETWEEN ? AND ? ORDER BY date DESC, id DESC'''),
        [_k('d'), _k('category'), _m('amount'), _k('payment_method'), _k('note'), _k('ds_recon_period')],
        summary: (r) => 'Entries: ${r.length}   Total: ${fmt(_sum(r, 'amount'))}'),
  ),
  ReportDef(
    id: 'ds_advance', group: 'Direct Sell', icon: '🧾', title: 'Direct Sell Advance (isolated)',
    cols: const [RCol('Date', 90), RCol('Customer', 150), RCol('Phone', 100), RCol('Amount', 100, right: true), RCol('Method', 80), RCol('Applied', 80, right: true), RCol('Status', 80)],
    run: _simple(_q(r'''
        SELECT substr(date,1,10) AS d, customer_name, customer_phone, amount, payment_method, applied, status
        FROM direct_sell_advances WHERE substr(date,1,10) BETWEEN ? AND ? ORDER BY date DESC, id DESC'''),
        [_k('d'), _k('customer_name'), _k('customer_phone'), _m('amount'), _k('payment_method'), _m('applied'), _k('status')],
        summary: (r) => 'Advances: ${r.length}   Total: ${fmt(_sum(r, 'amount'))}'),
  ),
  ReportDef(
    id: 'ds_statement', group: 'Direct Sell', icon: '📄', title: 'Direct Sell Client Statement',
    cols: const [
      RCol('Date', 90), RCol('Client', 130), RCol('Type', 130), RCol('Bill / Receipt', 120), RCol('Channel', 90),
      RCol('In (bill/adv)', 100, right: true), RCol('Settled/Refund', 100, right: true),
      RCol('Cash part', 90, right: true), RCol('Due / Open', 100, right: true),
    ],
    run: (db, f, to) async {
      // Same ledger as desktop ds_customer_statement: bills, collections,
      // refunds, advances and separate DS expenses. The generic report search
      // box filters the client/name/phone columns without another query.
      final rows = <Rec>[];
      for (final r in await db.rawQuery(_q(r'''
          SELECT substr(date,1,10) d, customer_name nm, customer_phone ph, bill_no ref, payment_method pm,
                 total, paid_amount, due_amount
          FROM sales WHERE COALESCE(sale_mode,'STOCK_SELL')='DIRECT_SELL' AND COALESCE(status,'Completed')!='Cancelled'
            AND substr(date,1,10) BETWEEN ? AND ?'''), [f, to])) {
        rows.add({'d': r['d'], 'who': '${t(r['nm'])} ${t(r['ph'])}'.trim(), 'type': 'Bill', 'ref': r['ref'],
            'ch': dsNormChannel(t(r['pm'])), 'in': r['total'], 'set': null, 'cash': r['paid_amount'], 'due': r['due_amount']});
      }
      for (final r in await db.rawQuery(_q(r'''
          SELECT substr(date,1,10) d, customer_name nm, customer_phone ph, bill_no ref, payment_method pm,
                 amount, cash_part, advance_part
          FROM direct_sell_collections WHERE substr(date,1,10) BETWEEN ? AND ?'''), [f, to])) {
        rows.add({'d': r['d'], 'who': '${t(r['nm'])} ${t(r['ph'])}'.trim(),
            'type': t(r['pm']) == 'Advance' ? 'Collection (advance)' : 'Collection', 'ref': r['ref'],
            'ch': dsNormChannel(t(r['pm'])), 'in': null, 'set': r['amount'], 'cash': r['cash_part'], 'due': r['advance_part']});
      }
      for (final r in await db.rawQuery(_q(r'''
          SELECT substr(date,1,10) d, customer_name nm, customer_phone ph, return_no ref, refund_mode pm, refund_amount
          FROM direct_sell_returns WHERE substr(date,1,10) BETWEEN ? AND ?'''), [f, to])) {
        rows.add({'d': r['d'], 'who': '${t(r['nm'])} ${t(r['ph'])}'.trim(), 'type': 'Return (refund)', 'ref': r['ref'],
            'ch': dsNormChannel(t(r['pm'])), 'in': null, 'set': r['refund_amount'], 'cash': null, 'due': null});
      }
      for (final r in await db.rawQuery(_q(r'''
          SELECT substr(date,1,10) d, id, customer_name nm, customer_phone ph, payment_method pm, amount, applied
          FROM direct_sell_advances WHERE substr(date,1,10) BETWEEN ? AND ?'''), [f, to])) {
        final open = _d(r['amount']) - _d(r['applied']);
        rows.add({'d': r['d'], 'who': '${t(r['nm'])} ${t(r['ph'])}'.trim(), 'type': 'Advance received',
            'ref': 'DSA-${r['id']}', 'ch': dsNormChannel(t(r['pm'])), 'in': r['amount'], 'set': null, 'cash': null,
            'due': open < 0 ? 0 : open});
      }
      for (final r in await db.rawQuery(_q(r'''
          SELECT substr(date,1,10) d, category, amount, payment_method pm
          FROM direct_sell_expenses WHERE substr(date,1,10) BETWEEN ? AND ?'''), [f, to])) {
        rows.add({'d': r['d'], 'who': '', 'type': 'Expense', 'ref': r['category'],
            'ch': dsNormChannel(t(r['pm'])), 'in': null, 'set': r['amount'], 'cash': null, 'due': null});
      }
      rows.sort((a, b) => '${a['d']}'.compareTo('${b['d']}'));
      String mm(Object? v) => v == null ? '' : fmt(v);
      final bills = rows.where((r) => r['type'] == 'Bill').toList();
      final billT = bills.fold<double>(0, (a, r) => a + _d(r['in']));
      final paidT = bills.fold<double>(0, (a, r) => a + _d(r['cash']));
      final dueT = bills.fold<double>(0, (a, r) => a + _d(r['due']));
      final setT = rows.where((r) => '${r['type']}'.startsWith('Collection'))
          .fold<double>(0, (a, r) => a + _d(r['set']));
      final retT = rows.where((r) => r['type'] == 'Return (refund)')
          .fold<double>(0, (a, r) => a + _d(r['set']));
      final advT = rows.where((r) => r['type'] == 'Advance received')
          .fold<double>(0, (a, r) => a + _d(r['in']));
      final openAdvT = rows.where((r) => r['type'] == 'Advance received')
          .fold<double>(0, (a, r) => a + _d(r['due']));
      final returnAdjust = <String, double>{};
      for (final r in await db.rawQuery(
          'SELECT original_bill_no, SUM(COALESCE(due_adjust,0)) adj FROM direct_sell_returns GROUP BY 1')) {
        returnAdjust[t(r['original_bill_no'])] = _d(r['adj']);
      }
      final backT = bills.fold<double>(0, (a, r) => a + (returnAdjust[t(r['ref'])] ?? 0));
      final live = dueT - setT - backT;
      return _table(rows, [(r) => t(r['d']), (r) => t(r['who']), (r) => t(r['type']), (r) => t(r['ref']),
          (r) => t(r['ch']), (r) => mm(r['in']), (r) => mm(r['set']), (r) => mm(r['cash']), (r) => mm(r['due'])],
          'Bills: ${fmt(billT)}   Paid at sale: ${fmt(paidT)}   Collection/advance settlement: ${fmt(setT)}   '
          'Refunds: ${fmt(retT)}   Advances: ${fmt(advT)} (unused ${fmt(openAdvT)})   '
          'Live due: ${fmt(live < 0 ? 0 : live)} BDT');
    },
  ),
];

String reportToday() => _today();
