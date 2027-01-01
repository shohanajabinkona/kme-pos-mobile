import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';
import 'amount_words.dart';
import 'doc_spec.dart';

String _money(double v) => v.toStringAsFixed(2).replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (m) => ',',
    );

/// Mobile port of kme.py's `kme_sale_to_doc_spec` (source ~line 22076),
/// default/Invoice branch only -- "exact INV-1004_Aligned_A4 structure"
/// in desktop's own words: same column set, same info-row labels, same
/// totals block, same "Amount in Words" summary strip.
///
/// Line items come from `sales_details` (the per-batch rows written by
/// SaleRepository) rather than desktop's `items_data` JSON blob --
/// mobile never writes that column, sales_details is this port's own
/// source of truth for a bill's lines, and it carries the same fields
/// (code/name/qty/unit_price/serial) the desktop JSON would have.
///
/// Company name / hotline: desktop reads these from its Settings
/// screen (`kme_company_name()` / `kme_shop_profile()`). Mobile has no
/// Settings screen yet (a real, separately-tracked gap -- see the
/// parity audit's "Settings screen" item), so these fall back to the
/// `meta` table under keys `company_name` / `shop_phone` /
/// `shop_address` / `shop_footer`, with plain defaults if unset.
Future<DocSpec> buildInvoiceDocSpec(String billNo) async {
  final db = await DatabaseHelper.instance.database;

  final saleRows = await db.query('sales', where: 'bill_no = ?', whereArgs: [billNo], limit: 1);
  if (saleRows.isEmpty) throw Exception('Invoice $billNo not found.');
  final sale = saleRows.first;

  final lineRows = await db.query('sales_details', where: 'bill_no = ?', whereArgs: [billNo], orderBy: 'id ASC');

  final company = await _metaOr(db, 'company_name', 'KME POS');
  final hotline = await _metaOr(db, 'shop_phone', '');

  final dateStr = (sale['date'] as String?) ?? '';
  final cname = (sale['customer_name'] as String?)?.trim().isNotEmpty == true ? sale['customer_name'] as String : 'Walking Customer';
  final cphone = (sale['customer_phone'] as String?)?.trim().isNotEmpty == true ? sale['customer_phone'] as String : 'N/A';
  final caddr = (sale['customer_address'] as String?)?.trim().isNotEmpty == true ? sale['customer_address'] as String : 'Local Counter Delivery';
  final pmethod = (sale['payment_method'] as String?) ?? 'Cash';
  final subtotal = (sale['subtotal'] as num?)?.toDouble() ?? 0;
  final disc = (sale['discount'] as num?)?.toDouble() ?? 0;
  final net = (sale['total'] as num?)?.toDouble() ?? 0;
  final paid = (sale['paid_amount'] as num?)?.toDouble() ?? 0;
  final due = (sale['due_amount'] as num?)?.toDouble() ?? 0;
  final directSell = (sale['sale_mode'] as String?) == 'DIRECT_SELL';

  double totUnits = 0;
  final tableRows = <List<String>>[];
  for (var i = 0; i < lineRows.length; i++) {
    final r = lineRows[i];
    final q = (r['qty'] as num?)?.toDouble() ?? 0;
    final pr = (r['unit_price'] as num?)?.toDouble() ?? 0;
    totUnits += q;
    tableRows.add([
      '${i + 1}',
      (r['product_id'] as String?) ?? '',
      (r['name'] as String?) ?? '',
      (r['serial_no'] as String?)?.trim().isNotEmpty == true ? r['serial_no'] as String : '-',
      'pcs',
      _qty(q),
      _money(pr),
      _money(q * pr),
    ]);
  }

  return DocSpec(
    company: company.toUpperCase(),
    subtitle: 'RETAIL & ENTERPRISE CASH MEMO / INVOICE' + (directSell ? '  |  DIRECT SELL (non-stock)' : ''),
    hotline: hotline,
    generated: _nowStr(),
    infoRows: [
      DocInfoRow('Invoice No :', billNo, 'Date :', dateStr),
      DocInfoRow('Customer Name :', cname, 'Phone :', cphone),
      DocInfoRow('Address :', caddr, 'Payment Method :', pmethod),
    ],
    columns: const [
      DocColumn('Sl', 25, DocColAlign.center),
      DocColumn('Code', 40, DocColAlign.center),
      DocColumn('Item Description', 193, DocColAlign.left),
      DocColumn('Serial / S/N', 107, DocColAlign.center),
      DocColumn('UOM', 36, DocColAlign.center),
      DocColumn('Qty', 31, DocColAlign.center),
      DocColumn('Rate', 38, DocColAlign.right),
      DocColumn('Total', 41, DocColAlign.right),
    ],
    tableRows: tableRows,
    boldCol: 2,
    totals: [
      DocTotalLine('Subtotal Amount :', '${_money(subtotal)} BDT'),
      DocTotalLine('Discount Allowed :', '${_money(disc)} BDT'),
      DocTotalLine('Net Payable :', '${_money(net)} BDT', highlight: true),
      DocTotalLine('Paid Amount :', '${_money(paid)} BDT'),
      DocTotalLine('Remaining Due Balance :', '${_money(due)} BDT'),
    ],
    summaryStrip: 'Total Items: ${lineRows.length} Items (${_qty(totUnits)} Units)  |  Amount in Words: ${amountToWords(net)}',
    notesTitle: 'Terms & Conditions:',
    notesLines: const [
      '1. Goods once sold will be warranty-serviced as per manufacturer terms.',
      '2. Physical damage, burn case or broken serial seal will void product warranty.',
    ],
    signatures: const ['Customer Signature', 'Store In-Charge Sign', 'Authorized Signature'],
  );
}

String _qty(double q) => q == q.roundToDouble() ? q.toInt().toString() : q.toString();

String _nowStr() {
  final n = DateTime.now();
  String p2(int v) => v.toString().padLeft(2, '0');
  return '${n.year}-${p2(n.month)}-${p2(n.day)} ${p2(n.hour)}:${p2(n.minute)}';
}

Future<String> _metaOr(Database db, String key, String fallback) async {
  final rows = await db.query('meta', where: 'key = ?', whereArgs: [key], limit: 1);
  if (rows.isEmpty) return fallback;
  final v = (rows.first['value'] as String?) ?? '';
  return v.trim().isEmpty ? fallback : v;
}
