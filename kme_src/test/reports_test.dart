// Reports Center test: seeds REAL data through the real repositories
// (GRN with serials, a credit sale, an expense), then runs EVERY report of
// the catalog against the real schema and checks the numbers.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/billing/sale_repository.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/direct_sell/direct_sell_reconciliation_screen.dart';
import 'package:kme_pos_mobile/expense/expense_repository.dart';
import 'package:kme_pos_mobile/inventory/product_repository.dart';
import 'package:kme_pos_mobile/purchase/grn_repository.dart';
import 'package:kme_pos_mobile/reports/report_catalog.dart';
import 'package:kme_pos_mobile/reports/report_center_screen.dart';
import 'package:kme_pos_mobile/reports/report_table_screen.dart';
import 'package:kme_pos_mobile/reports/reports_screen.dart';
import 'package:kme_pos_mobile/warranty/warranty_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> settle(WidgetTester t, {int rounds = 8}) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 120)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmer');
  DatabaseHelper.testPath = '${tmp.path}/r.db';

  tearDownAll(() async {
    await (await DatabaseHelper.instance.database).close();
  });

  testWidgets('seed real data, then every report runs and shows the right numbers', (t) async {
    await t.runAsync(() async {
      final grn = await GrnRepository().save(
        vendorName: 'Rep Vendor',
        vendorPhone: '01700000000',
        invoiceNo: 'INV-R1',
        challanNo: '',
        lines: const [
          GrnCartLine(code: 'REP-1', name: 'Rep Item', qty: 3, rate: 100, warrantyMonths: 12, serials: ['R1', 'R2', 'R3']),
        ],
        discount: 0,
        paidAmount: 100,
        payMethod: 'Cash',
      );
      expect(grn.grnNo, isNotEmpty);
      final hit = (await ProductRepository().list(query: 'REP-1')).first;
      final line = CartLine(hit, 1)..serials.add('R2');
      final sale = await SaleRepository().checkout(
        cart: [line],
        customerName: 'Rep Customer',
        customerPhone: '01811111111',
        discount: 0,
        paidAmount: 50,
        paymentMethod: 'Cash',
        createdBy: 'qa',
      );
      expect(sale.billNo, isNotEmpty);
      await ExpenseRepository().add(category: 'Rent', amount: 70, paymentMethod: 'Cash', payee: 'Landlord', description: 'test rent');

      final db = await DatabaseHelper.instance.database;
      final day = DateTime.now().toIso8601String().substring(0, 10);
      final sw = Stopwatch();
      var ran = 0;
      final failures = <String>[];
      for (final d in reportCatalog) {
        if (d.run == null) continue;
        sw.reset();
        sw.start();
        try {
          final r = await d.run!(db, '2000-01-01', day);
          for (final row in r.rows) {
            expect(row.length, d.cols.length, reason: '${d.id}: every row has one cell per column');
          }
          print('REPORT ${d.id.padRight(18)} rows=${r.rows.length.toString().padLeft(3)}  ${sw.elapsedMilliseconds} ms');
          ran++;
        } catch (e) {
          failures.add('${d.id}: $e');
        }
      }
      expect(failures, isEmpty, reason: failures.join('\n'));
      final screenBacked = reportCatalog.where((d) => d.run == null).toList();
      expect(screenBacked.map((d) => d.id).toSet(),
          equals(<String>{'dashboard', 'warranty_mgmt', 'ds_recon'}),
          reason: 'screen-backed reports are intentional and remain in the catalog');
      for (final d in screenBacked) expect(d.open, isNotNull, reason: '${d.id} has its screen');
      expect(reportCatalog.length, 50, reason: 'all 50 Reports Center entries exist');
      print('REPORTS ran=$ran of ${reportCatalog.length}');

      Future<ReportData> run(String id) => reportCatalog.firstWhere((d) => d.id == id).run!(db, '2000-01-01', day);

      final sales = await run('sales');
      expect(sales.rows.any((r) => r[0] == sale.billNo && r[2] == 'Rep Customer'), isTrue);
      expect(sales.summary, contains('Bills: 1'));

      final due = await run('client_due');
      expect(due.rows.length, 1, reason: 'one invoice with due');
      expect(due.rows.first[6], '50.00', reason: '100 bill - 50 paid');

      final pnl = await run('pnl');
      final byName = {for (final r in pnl.rows) r[0]: r[2]};
      expect(byName['Net Invoice Sales'], '100.00');
      expect(byName['2. FIFO Cost of Goods Sold (Sold)'], '100.00');
      expect(byName['Expense: Rent'], '70.00');
      expect(byName['Less: Output VAT collected'], '-6.98');
      expect(byName['NET PROFIT / LOSS'], '-76.98');

      final exp = await run('exp_register');
      expect(exp.rows.length, 1);
      expect(exp.rows.first[4], '70.00');

      final grnReg = await run('grn_register');
      expect(grnReg.rows.length, 1);
      expect(grnReg.rows.first[4], '300.00');
      expect((await run('grn_outstanding')).rows.first[5], '200.00');

      final ser = await run('serial_inventory');
      expect(ser.rows.length, 3);
      expect(ser.summary, contains('In stock: 2'));
      expect(ser.rows.where((r) => r[0] == 'R2').first[2], 'SOLD');

      final war = await run('product_warranty');
      expect(war.rows.length, 1);
      expect(war.rows.first[3], 'R2');
      expect(war.rows.first[5], '12');
      expect(war.rows.first[8], 'Rep Vendor', reason: 'vendor clock shows the vendor');

      final stock = await run('stock_valuation');
      expect(stock.rows.any((r) => r[0] == 'REP-1' && r[2] == '2'), isTrue);

      final pay = await run('collection');
      expect(pay.summary, contains('In: 50.00'));
    });
  });

  testWidgets('screen-backed reports open their real screens', (t) async {
    final screens = <String, Type>{
      'dashboard': ReportsScreen,
      'warranty_mgmt': WarrantyScreen,
      'ds_recon': DirectSellReconciliationScreen,
    };
    for (final id in screens.keys) {
      final report = reportCatalog.firstWhere((d) => d.id == id);
      expect(report.open, isNotNull);
      await t.pumpWidget(MaterialApp(home: report.open!()));
      await settle(t, rounds: 2);
      expect(find.byType(Scaffold), findsOneWidget, reason: '$id should render its real screen');
      expect(find.byType(screens[id]!), findsOneWidget, reason: '$id should open ${screens[id]}');
      expect(t.takeException(), isNull, reason: '$id screen initialization should not throw');
    }
  });

  testWidgets('Reports Center screen lists all 50 and a report opens and scrolls', (t) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: ReportCenterScreen()));
    await settle(t, rounds: 2);
    expect(find.text('Reports Center (50)'), findsOneWidget);
    final sc = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
    // scroll down through the whole list and make sure the last entries exist
    await t.scrollUntilVisible(find.byKey(const ValueKey('report-ds_statement')), 300, scrollable: sc);
    expect(find.byKey(const ValueKey('report-ds_statement')), findsOneWidget);
    await t.scrollUntilVisible(find.byKey(const ValueKey('report-sales')), -300, scrollable: sc);
    await t.ensureVisible(find.byKey(const ValueKey('report-sales')));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const ValueKey('report-sales')));
    for (var i = 0; i < 60 && find.byType(ReportTableScreen).evaluate().isEmpty; i++) {
      await settle(t, rounds: 1);
    }
    await settle(t, rounds: 10);
    expect(find.byType(ReportTableScreen), findsOneWidget);
    expect(find.text('Total Sales Report'), findsWidgets);
    expect(find.text('Rep Customer'), findsOneWidget, reason: 'seeded sale is shown in the opened report');
    expect(tester(t), isNull);
  });
}

Object? tester(WidgetTester t) => t.takeException();
