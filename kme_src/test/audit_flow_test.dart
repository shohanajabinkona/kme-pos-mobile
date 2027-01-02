// End-to-end audit: one real stock bill, one real Direct Sell bill, a return and
// a reconciliation. After each step the stock, the Accounts ledger, the GL and the
// reports are read back and compared with what the desktop does.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/accounts/accounts_repository.dart';
import 'package:kme_pos_mobile/barcode/barcode_resolver.dart';
import 'package:kme_pos_mobile/billing/return_repository.dart';
import 'package:kme_pos_mobile/billing/sale_repository.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/direct_sell/direct_sell_reconciliation_repository.dart';
import 'package:kme_pos_mobile/inventory/product_repository.dart';
import 'package:kme_pos_mobile/printing/doc_spec_pdf.dart';
import 'package:kme_pos_mobile/printing/sale_doc_spec.dart';
import 'package:kme_pos_mobile/purchase/grn_repository.dart';
import 'package:kme_pos_mobile/reports/report_catalog.dart';
import 'package:kme_pos_mobile/reports/report_pdf.dart';
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmeaud');
  DatabaseHelper.testPath = '${tmp.path}/a.db';
  final day = DateTime.now().toIso8601String().substring(0, 10);
  final month = day.substring(0, 7);

  Future<ReportData> run(String id) async {
    final db = await DatabaseHelper.instance.database;
    return reportCatalog.firstWhere((d) => d.id == id).run!(db, '2000-01-01', day);
  }

  Future<double> stock(String code) async {
    final db = await DatabaseHelper.instance.database;
    final r = await db.query('products', where: 'code=?', whereArgs: [code]);
    return (r.first['stock'] as num).toDouble();
  }

  Future<int> journals() async {
    final db = await DatabaseHelper.instance.database;
    return Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM kme_gl_journal'))!;
  }

  tearDownAll(() async {
    await (await DatabaseHelper.instance.database).close();
  });

  test('audit: stock bill, direct sell bill, return, reconciliation, print', () async {
    final problems = <String>[];
    void check(bool ok, String what) {
      if (!ok) problems.add(what);
      print('${ok ? "OK  " : "FAIL"} $what');
    }

    await GrnRepository().save(
      vendorName: 'Aud Vendor', vendorPhone: '01700000001', invoiceNo: 'INV-A1', challanNo: '',
      lines: const [GrnCartLine(code: 'AUD-1', name: 'Audit Item', qty: 10, rate: 100)],
      discount: 0, paidAmount: 1000, payMethod: 'Cash',
    );
    final prod = (await ProductRepository().list(query: 'AUD-1')).first;
    final price = prod.price;
    check(await stock('AUD-1') == 10, 'GRN put 10 in stock');

    // ---------- 1. normal (stock) sale ----------
    final j0 = await journals();
    final sale = await SaleRepository().checkout(
      cart: [CartLine(prod, 2)], customerName: 'Stock Cust', customerPhone: '01811111111',
      discount: 0, paidAmount: price * 2, paymentMethod: 'Cash', createdBy: 'qa',
    );
    check(await stock('AUD-1') == 8, 'stock sale: stock 10 -> 8');
    check((await run('sales')).rows.any((r) => r[0] == sale.billNo), 'stock sale: appears in Sales report');
    check((await AccountsRepository().movements('2000-01-01', day)).any((m) => m.ref == sale.billNo && m.channel == 'Cash' && m.inflow > 0),
        'stock sale: Cash inflow in Accounts ledger');
    check(await journals() > j0, 'stock sale: GL journal posted');
    final pnl1 = {for (final r in (await run('pnl')).rows) r[0]: r[2]};

    // ---------- 2. Direct Sell bill ----------
    final j1 = await journals();
    final ds = await SaleRepository().checkout(
      cart: [CartLine(prod, 3)], customerName: 'DS Cust', customerPhone: '01922222222',
      discount: 0, paidAmount: price, paymentMethod: 'bKash', createdBy: 'qa', directSell: true,
    );
    final db = await DatabaseHelper.instance.database;
    final dsRow = (await db.query('sales', where: 'bill_no=?', whereArgs: [ds.billNo])).first;
    check(dsRow['sale_mode'] == 'DIRECT_SELL', 'DS bill: sale_mode DIRECT_SELL');
    check(await stock('AUD-1') == 8, 'DS bill: stock NOT reduced (non-stock track)');
    check(!(await run('sales')).rows.any((r) => r[0] == ds.billNo), 'DS bill: NOT in normal Sales report');
    check(!(await run('client_due')).rows.any((r) => r.join('|').contains(ds.billNo)), 'DS bill: NOT in Client Due report');
    check(!(await run('collection')).rows.any((r) => r.join('|').contains(ds.billNo)), 'DS bill: NOT in Collection report');
    check(!(await AccountsRepository().movements('2000-01-01', day)).any((m) => m.ref == ds.billNo), 'DS bill: NOT in Accounts ledger before reconciliation');
    check(await journals() == j1, 'DS bill: no GL journal before reconciliation');
    final pnl2 = {for (final r in (await run('pnl')).rows) r[0]: r[2]};
    check(pnl2.toString() == pnl1.toString(), 'DS bill: P&L unchanged before reconciliation');
    check((await run('ds_bills')).rows.any((r) => r.join('|').contains(ds.billNo)), 'DS bill: shown in Direct Sell Bills report');
    final ch = (await run('ds_channel')).rows.where((r) => r[0] == 'bKash').toList();
    check(ch.isNotEmpty && ch.first[1].replaceAll(',', '') == price.toStringAsFixed(2) && ch.first[7] == '1', 'DS bill: bKash received shown in Channel Watch (bill paid = ${price.toStringAsFixed(2)})');

    // ---------- 3. normal return ----------
    final cashBefore = (await AccountsRepository().movements('2000-01-01', day)).fold<double>(0, (s, m) => s + (m.channel == 'Cash' ? m.inflow - m.outflow : 0));
    final j2 = await journals();
    final retNo = await ReturnRepository().processReturn(
      originalBillNo: sale.billNo, lines: [ReturnLineRequest(prod.code, 1)], refundMode: 'Cash Refund');
    check(retNo.isNotEmpty, 'return: processed ($retNo)');
    check(await stock('AUD-1') == 9, 'return: stock back +1');
    final cashAfter = (await AccountsRepository().movements('2000-01-01', day)).fold<double>(0, (s, m) => s + (m.channel == 'Cash' ? m.inflow - m.outflow : 0));
    check((cashBefore - cashAfter - price).abs() < 0.01, 'return: Cash account down by refund');
    check(await journals() > j2, 'return: GL journal posted');
    var over = false;
    try {
      await ReturnRepository().processReturn(originalBillNo: sale.billNo, lines: [ReturnLineRequest(prod.code, 5)], refundMode: 'Cash Refund');
    } catch (_) {
      over = true;
    }
    check(over, 'return: more than sold is refused');

    // ---------- 4. reconciliation ----------
    final repo = DirectSellReconciliationRepository();
    final prop = await repo.buildProposal(month);
    check(prop != null && prop.billsCount == 1 && (prop.finalSales - ds.total).abs() < 0.01, 'recon: proposal has the DS bill, final sales = bill total');
    final j3 = await journals();
    await repo.post(proposal: prop!, actualCost: 300, adjExpense: 0, adjDiscount: 0, cashReceived: price, notes: 'audit', createdBy: 'qa');
    check(await journals() == j3 + 1, 'recon: one GL journal posted');
    check((await repo.buildProposal(month)) == null, 'recon: bill swept, nothing left to reconcile');
    final posted = (await db.query('sales', where: 'bill_no=?', whereArgs: [ds.billNo])).first;
    check('${posted['ds_recon_period']}'.isNotEmpty, 'recon: bill stamped with its period');
    final adj = await run('ds_adjusted');
    check(adj.rows.isNotEmpty, 'recon: Final/Adjusted summary shows the posted period');
    final pnl3 = {for (final r in (await run('pnl')).rows) r[0]: r[2]};
    check(pnl3.toString() != pnl1.toString(), 'recon: P&L now includes Direct Sell result');
    final gl = await db.rawQuery("SELECT SUM(debit) d, SUM(credit) c FROM kme_gl_line");
    check(((gl.first['d'] as num) - (gl.first['c'] as num)).abs() < 0.01, 'GL: total debit == total credit');
    print('PNL before DS: $pnl1');
    print('PNL after recon: $pnl3');

    // ---------- 5. scanner (barcode resolver) ----------
    check((await BarcodeResolver().resolve('AUD-1')) != null, 'scan: product code resolves');
    check((await BarcodeResolver().resolve('NOPE-000')) == null, 'scan: unknown code gives nothing (no crash)');

    // ---------- 6. print / PDF ----------
    final spec = await buildInvoiceDocSpec(sale.billNo);
    final a4 = await buildDocSpecPdfA4(spec);
    final th = await buildDocSpecPdfThermal(spec);
    check(a4.length > 1000 && String.fromCharCodes(a4.sublist(0, 4)) == '%PDF', 'print: invoice A4 PDF built');
    check(th.length > 800 && String.fromCharCodes(th.sublist(0, 4)) == '%PDF', 'print: invoice thermal PDF built');
    final sales = await run('sales');
    final input = ReportPdfInput(
      company: 'Aud Co', hotline: '017', title: 'Total Sales Report', period: '2000 to $day',
      headers: ['Bill', 'Date', 'Customer', 'Total'], right: [false, false, false, true],
      rows: sales.rows.map((r) => r.take(4).toList()).toList(), summary: sales.summary, generated: '$day 10:00:00');
    final ra4 = await buildReportPdfA4(input);
    final rth = await buildReportPdfThermal(input);
    final r58 = await buildReportPdfThermal(input, mm58: true);
    check(String.fromCharCodes(ra4.sublist(0, 4)) == '%PDF', 'print: report A4 PDF built');
    check(String.fromCharCodes(rth.sublist(0, 4)) == '%PDF' && String.fromCharCodes(r58.sublist(0, 4)) == '%PDF', 'print: report 80mm and 58mm PDF built');
    final lines = reportThermalLines(input, maxChars: 34);
    check(lines.first == 'AUD CO' && lines.any((l) => l.contains(sale.billNo)) && lines.every((l) => l.length <= 34), 'print: thermal blocks - company caps, bill present, nothing wider than the paper');
    check(!reportNeedsLandscape(['A', 'B', 'C']) && reportNeedsLandscape(List.filled(14, 'Long Heading Text')), 'print: landscape only when headings do not fit');

    expect(problems, isEmpty, reason: problems.join('\n'));
  });
}
