// Custom Report Builder -- port of the desktop's CRB_DATASETS / kme_crb_fetch:
// pick a dataset, tick columns from a whitelist, add a filter or search, and
// preview it in the same table screen every other report uses (print / PDF /
// Excel come with it). Read-only; Direct Sell never appears here.
import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';

import 'report_catalog.dart';
import 'report_table_screen.dart';

class CrbCol {
  final String key, expr, label;
  final double width;
  final String kind; // T text, D date, N number
  const CrbCol(this.key, this.expr, this.label, this.width, this.kind);
}

class CrbDataset {
  final String title, base, dateExpr;
  final List<CrbCol> cols;
  const CrbDataset(this.title, this.base, this.dateExpr, this.cols);
}

const int kCrbLimit = 5000;

const Map<String, CrbDataset> kCrbDatasets = {
  'Sales': CrbDataset(
    'Custom Report - Sales',
    "FROM sales WHERE COALESCE(sale_mode,'STOCK_SELL')='STOCK_SELL' AND COALESCE(status,'Completed')!='Cancelled'",
    'date',
    [
      CrbCol('bill_no', 'bill_no', 'Bill No', 120, 'T'),
      CrbCol('date', 'substr(date,1,19)', 'Date', 135, 'D'),
      CrbCol('customer_name', 'customer_name', 'Customer', 150, 'T'),
      CrbCol('customer_phone', 'customer_phone', 'Phone', 115, 'T'),
      CrbCol('subtotal', 'subtotal', 'Subtotal', 95, 'N'),
      CrbCol('discount', 'discount', 'Discount', 85, 'N'),
      CrbCol('total', 'total', 'Total', 95, 'N'),
      CrbCol('paid_amount', 'paid_amount', 'Paid', 95, 'N'),
      CrbCol('due_amount', 'due_amount', 'Due', 95, 'N'),
      CrbCol('payment_method', 'payment_method', 'Method', 110, 'T'),
    ],
  ),
  'Sales Items': CrbDataset(
    'Custom Report - Sales Items',
    "FROM sales_details sd JOIN sales s ON s.bill_no=sd.bill_no WHERE COALESCE(s.sale_mode,'STOCK_SELL')='STOCK_SELL' AND COALESCE(s.status,'Completed')!='Cancelled'",
    's.date',
    [
      CrbCol('bill_no', 'sd.bill_no', 'Bill No', 120, 'T'),
      CrbCol('date', 'substr(s.date,1,19)', 'Date', 135, 'D'),
      CrbCol('product_id', 'sd.product_id', 'Product ID', 95, 'T'),
      CrbCol('name', 'sd.name', 'Item Name', 200, 'T'),
      CrbCol('qty', 'sd.qty', 'Qty', 70, 'N'),
      CrbCol('line_total', 'sd.line_total', 'Line Total', 100, 'N'),
      CrbCol('cost_price', 'sd.cost_price', 'Cost', 90, 'N'),
      CrbCol('barcode', 'sd.barcode', 'Barcode', 120, 'T'),
    ],
  ),
  'Due Collections': CrbDataset(
    'Custom Report - Due Collections',
    'FROM customer_due_collections WHERE 1=1',
    'date',
    [
      CrbCol('receipt_no', 'receipt_no', 'Receipt No', 130, 'T'),
      CrbCol('date', 'substr(date,1,19)', 'Date', 135, 'D'),
      CrbCol('customer_name', 'customer_name', 'Customer', 160, 'T'),
      CrbCol('customer_phone', 'customer_phone', 'Phone', 115, 'T'),
      CrbCol('amount_paid', 'amount_paid', 'Collected', 100, 'N'),
      CrbCol('due_discount', 'due_discount', 'Due Disc', 90, 'N'),
      CrbCol('payment_method', 'payment_method', 'Method', 110, 'T'),
      CrbCol('notes', 'notes', 'Note', 180, 'T'),
    ],
  ),
  'Expenses': CrbDataset(
    'Custom Report - Expenses',
    'FROM expenses WHERE COALESCE(voided,0)=0',
    'date',
    [
      CrbCol('voucher_no', 'voucher_no', 'Voucher', 120, 'T'),
      CrbCol('date', 'substr(date,1,19)', 'Date', 135, 'D'),
      CrbCol('category', 'category', 'Category', 130, 'T'),
      CrbCol('payee', 'payee', 'Payee', 140, 'T'),
      CrbCol('description', 'description', 'Description', 200, 'T'),
      CrbCol('amount', 'amount', 'Amount', 100, 'N'),
      CrbCol('payment_method', 'payment_method', 'Method', 100, 'T'),
      CrbCol('ref_no', 'ref_no', 'Ref No', 110, 'T'),
    ],
  ),
};

/// Whitelist-only parameterised query (only dataset literals reach the SQL text).
Future<ReportData> crbFetch(
  Database db,
  String dataset,
  List<String> selected, {
  String from = '',
  String to = '',
  String filterCol = '',
  String filterVal = '',
  String search = '',
}) async {
  final ds = kCrbDatasets[dataset];
  if (ds == null) throw ArgumentError('Unknown dataset');
  final colmap = {for (final c in ds.cols) c.key: c};
  final keys = [for (final k in selected) if (colmap.containsKey(k)) k];
  if (keys.isEmpty) throw ArgumentError('Select at least one column');
  final where = <String>[ds.base];
  final args = <Object?>[];
  if (from.isNotEmpty) {
    where.add('substr(${ds.dateExpr},1,10) >= ?');
    args.add(from.substring(0, 10));
  }
  if (to.isNotEmpty) {
    where.add('substr(${ds.dateExpr},1,10) <= ?');
    args.add(to.substring(0, 10));
  }
  if (filterCol.isNotEmpty && filterVal.trim().isNotEmpty) {
    final c = colmap[filterCol];
    if (c == null) throw ArgumentError('Unknown filter column');
    where.add('LOWER(CAST(${c.expr} AS TEXT)) LIKE ?');
    args.add('%${filterVal.trim().toLowerCase()}%');
  }
  if (search.trim().isNotEmpty) {
    final sp = '%${search.trim().toLowerCase()}%';
    where.add('(${keys.map((k) => 'LOWER(CAST(${colmap[k]!.expr} AS TEXT)) LIKE ?').join(' OR ')})');
    for (final _ in keys) {
      args.add(sp);
    }
  }
  final sql = 'SELECT ${keys.map((k) => '${colmap[k]!.expr} AS c_$k').join(', ')} ${where.join(' AND ')} ORDER BY ${ds.dateExpr} DESC LIMIT $kCrbLimit';
  final raw = await db.rawQuery(sql, args);
  final sums = {for (final k in keys) if (colmap[k]!.kind == 'N') k: 0.0};
  final rows = <List<String>>[];
  for (final r in raw) {
    final out = <String>[];
    for (final k in keys) {
      final v = r['c_$k'];
      if (colmap[k]!.kind == 'N') {
        final n = (v as num?)?.toDouble() ?? 0.0;
        sums[k] = sums[k]! + n;
        out.add(n.toStringAsFixed(2));
      } else {
        out.add(v == null ? '' : '$v');
      }
    }
    rows.add(out);
  }
  final parts = ['Rows: ${rows.length}${rows.length >= kCrbLimit ? ' (capped)' : ''}'];
  sums.forEach((k, v) => parts.add('Σ ${colmap[k]!.label}: ${v.toStringAsFixed(2)}'));
  return ReportData(rows, parts.join('   |   '));
}

class CustomReportBuilderScreen extends StatefulWidget {
  const CustomReportBuilderScreen({super.key});
  @override
  State<CustomReportBuilderScreen> createState() => _CustomReportBuilderScreenState();
}

class _CustomReportBuilderScreenState extends State<CustomReportBuilderScreen> {
  String _ds = 'Sales';
  final Set<String> _sel = {};
  String _fcol = '';
  final _fval = TextEditingController();
  final _search = TextEditingController();

  CrbDataset get _d => kCrbDatasets[_ds]!;

  @override
  void initState() {
    super.initState();
    _all();
  }

  void _all() => _sel
    ..clear()
    ..addAll(_d.cols.map((c) => c.key));

  void _preview() {
    if (_sel.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('কমপক্ষে একটি কলাম বাছুন')));
      return;
    }
    final keys = [for (final c in _d.cols) if (_sel.contains(c.key)) c.key];
    final ds = _ds, fc = _fcol, fv = _fval.text, sq = _search.text;
    final def = ReportDef(
      id: 'custom_report',
      group: 'Custom',
      icon: '🧩',
      title: _d.title,
      cols: [for (final c in _d.cols) if (_sel.contains(c.key)) RCol(c.label, c.width, right: c.kind == 'N')],
      run: (db, f, t) => crbFetch(db, ds, keys, from: f, to: t, filterCol: fc, filterVal: fv, search: sq),
    );
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ReportTableScreen(def: def)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('🧩 Custom Report Builder')),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        DropdownButtonFormField<String>(
          key: const Key('crb-dataset'),
          value: _ds,
          decoration: const InputDecoration(labelText: 'Dataset', border: OutlineInputBorder(), isDense: true),
          items: [for (final k in kCrbDatasets.keys) DropdownMenuItem(value: k, child: Text(k))],
          onChanged: (v) => setState(() {
            _ds = v ?? _ds;
            _fcol = '';
            _all();
          }),
        ),
        const SizedBox(height: 8),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text('Columns (whitelist)', style: TextStyle(fontWeight: FontWeight.bold)),
            TextButton(key: const Key('crb-all'), onPressed: () => setState(_all), child: const Text('All')),
            TextButton(key: const Key('crb-none'), onPressed: () => setState(_sel.clear), child: const Text('None')),
          ],
        ),
        for (final c in _d.cols)
          CheckboxListTile(
            key: Key('crb-col-${c.key}'),
            dense: true,
            value: _sel.contains(c.key),
            title: Text('${c.label}  (${c.kind})'),
            onChanged: (v) => setState(() => v == true ? _sel.add(c.key) : _sel.remove(c.key)),
          ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          key: const Key('crb-fcol'),
          value: _fcol.isEmpty ? null : _fcol,
          decoration: const InputDecoration(labelText: 'Filter column', border: OutlineInputBorder(), isDense: true),
          items: [for (final c in _d.cols) if (c.kind != 'N') DropdownMenuItem(value: c.key, child: Text(c.label))],
          onChanged: (v) => setState(() => _fcol = v ?? ''),
        ),
        const SizedBox(height: 8),
        TextField(key: const Key('crb-fval'), controller: _fval, decoration: const InputDecoration(labelText: 'contains', border: OutlineInputBorder(), isDense: true)),
        const SizedBox(height: 8),
        TextField(key: const Key('crb-search'), controller: _search, decoration: const InputDecoration(labelText: 'Search (all selected columns)', border: OutlineInputBorder(), isDense: true)),
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Text('Read-only — কোনো ডেটা বদলায় না। শুধু whitelist-এর টেবিল/কলাম; Direct Sell এখানে আসে না।',
              style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic)),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            key: const Key('crb-preview'),
            onPressed: _preview,
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('🔍 Preview Report (Print / PDF / Excel)', textAlign: TextAlign.center, softWrap: true),
            ),
          ),
        ),
      ]),
    );
  }
}
