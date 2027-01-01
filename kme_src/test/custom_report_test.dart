// Custom Report Builder with real entries: whitelisted columns, filter,
// search, sums, bad input refused, Direct Sell never appears, screen previews.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/billing/sale_repository.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/expense/expense_repository.dart';
import 'package:kme_pos_mobile/inventory/product_repository.dart';
import 'package:kme_pos_mobile/purchase/grn_repository.dart';
import 'package:kme_pos_mobile/reports/custom_report.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmecrb');
  DatabaseHelper.testPath = '${tmp.path}/c.db';
  tearDownAll(() async => (await DatabaseHelper.instance.database).close());

  Future<void> settle(WidgetTester t, {int rounds = 10}) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 120)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  test('custom report: columns, filter, search, sums, safety', () async {
    final problems = <String>[];
    void check(bool ok, String w) {
      if (!ok) problems.add(w);
      print('${ok ? "OK  " : "FAIL"} $w');
    }

    await GrnRepository().save(
      vendorName: 'CV', vendorPhone: '01700000006', invoiceNo: 'C1', challanNo: '',
      lines: const [GrnCartLine(code: 'CRB-1', name: 'Crb Item', qty: 10, rate: 50)],
      discount: 0, paidAmount: 500, payMethod: 'Cash');
    final hit = (await ProductRepository().list(query: 'CRB-1')).first;
    final repo = SaleRepository();
    await repo.checkout(cart: [CartLine(hit, 2)], customerName: 'Rahim', customerPhone: '01944444441', discount: 0, paidAmount: 100, paymentMethod: 'Cash', createdBy: 'qa');
    await repo.checkout(cart: [CartLine(hit, 1)], customerName: 'Karim', customerPhone: '01944444442', discount: 0, paidAmount: 0, paymentMethod: 'Cash', createdBy: 'qa');
    await repo.checkout(cart: [CartLine(hit, 1)], customerName: 'DS Man', customerPhone: '01944444443', discount: 0, paidAmount: 0, paymentMethod: 'Cash', createdBy: 'qa', directSell: true);
    await ExpenseRepository().add(category: 'Rent', amount: 70, paymentMethod: 'Cash', payee: 'Landlord', description: 'x');
    final db = await DatabaseHelper.instance.database;
    const f = '2000-01-01', t = '2999-12-31';

    var r = await crbFetch(db, 'Sales', ['bill_no', 'customer_name', 'total', 'due_amount'], from: f, to: t);
    check(r.rows.length == 2 && r.rows.every((x) => x.length == 4), 'Sales: 2 bills, 4 chosen columns each');
    check(!r.rows.any((x) => x.contains('DS Man')), 'Direct Sell bill is NOT in the custom report');
    check(r.summary.contains('Σ Total') && r.summary.contains('Σ Due'), 'summary has sums for the number columns');
    r = await crbFetch(db, 'Sales', ['customer_name', 'total'], from: f, to: t, filterCol: 'customer_name', filterVal: 'rah');
    check(r.rows.length == 1 && r.rows.first.first == 'Rahim', 'filter: customer contains "rah" -> Rahim only');
    r = await crbFetch(db, 'Sales', ['customer_name', 'payment_method'], from: f, to: t, search: 'karim');
    check(r.rows.length == 1 && r.rows.first.first == 'Karim', 'search across selected columns finds Karim');
    r = await crbFetch(db, 'Sales Items', ['bill_no', 'name', 'qty', 'line_total'], from: f, to: t);
    check(r.rows.length == 2 && r.rows.any((x) => x[2] == '2.00'), 'Sales Items: 2 lines, one with qty 2');
    r = await crbFetch(db, 'Expenses', ['payee', 'amount'], from: f, to: t);
    check(r.rows.length == 1 && r.rows.first.first == 'Landlord' && r.rows.first[1] == '70.00', 'Expenses: Landlord 70.00');
    r = await crbFetch(db, 'Due Collections', ['receipt_no'], from: f, to: t);
    check(r.rows.isEmpty, 'Due Collections: empty is fine');
    r = await crbFetch(db, 'Sales', ['bill_no'], from: '2999-01-01', to: '2999-12-31');
    check(r.rows.isEmpty, 'date range outside the data -> no rows');
    var err = '';
    try { await crbFetch(db, 'Sales', ['no_such_col']); } catch (e) { err = '$e'; }
    check(err.contains('Select at least one'), 'unknown column refused');
    err = '';
    try { await crbFetch(db, 'Secrets', ['x']); } catch (e) { err = '$e'; }
    check(err.contains('Unknown dataset'), 'unknown dataset refused');
    err = '';
    try { await crbFetch(db, 'Sales', ['bill_no'], filterCol: 'id; DROP TABLE sales', filterVal: 'x'); } catch (e) { err = '$e'; }
    check(err.contains('Unknown filter column'), 'injected filter column refused');
    r = await crbFetch(db, 'Sales', ['bill_no'], from: f, to: t, search: "x' OR '1'='1");
    check(r.rows.isEmpty, "quote in search is data, not SQL");
    expect(problems, isEmpty, reason: problems.join('; '));
  });

  testWidgets('Custom Report Builder screen: pick columns, preview opens the table', (t) async {
    t.view.physicalSize = const Size(500, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: CustomReportBuilderScreen()));
    await settle(t, rounds: 3);
    await t.tap(find.byKey(const Key('crb-none')));
    await settle(t, rounds: 2);
    await t.tap(find.byKey(const Key('crb-col-bill_no')));
    await t.tap(find.byKey(const Key('crb-col-total')));
    await settle(t, rounds: 2);
    await t.ensureVisible(find.byKey(const Key('crb-preview')));
    await t.tap(find.byKey(const Key('crb-preview')));
    await settle(t, rounds: 25);
    expect(find.textContaining('Custom Report - Sales'), findsWidgets);
    expect(find.textContaining('Rows: 2'), findsWidgets);
    print('OK   screen: builder preview shows the custom table');
  });
}
