// Print Invoice by date: find bills of a date, select, build one PDF with all.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/billing/sale_repository.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/inventory/product_repository.dart';
import 'package:kme_pos_mobile/printing/bill_finder.dart';
import 'package:kme_pos_mobile/printing/doc_spec_pdf.dart';
import 'package:kme_pos_mobile/printing/invoice_print_screen.dart';
import 'package:kme_pos_mobile/printing/sale_doc_spec.dart';
import 'package:kme_pos_mobile/purchase/grn_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmepf');
  DatabaseHelper.testPath = '${tmp.path}/p.db';
  final day = DateTime.now().toIso8601String().substring(0, 10);
  tearDownAll(() async => (await DatabaseHelper.instance.database).close());
  final bills = <String>[];

  test('find by date, search text, and one PDF for many bills', () async {
    await GrnRepository().save(
      vendorName: 'PV', vendorPhone: '01700000099', invoiceNo: 'P1', challanNo: '',
      lines: const [GrnCartLine(code: 'PF-1', name: 'Print Item', qty: 10, rate: 50)],
      discount: 0, paidAmount: 500, payMethod: 'Cash');
    final hit = (await ProductRepository().list(query: 'PF-1')).first;
    for (final n in [('Rahim', '01811111111'), ('Karim', '01822222222')]) {
      final s = await SaleRepository().checkout(
        cart: [CartLine(hit, 1)], customerName: n.$1, customerPhone: n.$2,
        discount: 0, paidAmount: 100, paymentMethod: 'Cash', createdBy: 'qa');
      bills.add(s.billNo);
    }
    final all = await findBills(day, day);
    expect(all.length, 2);
    expect((await findBills('2000-01-01', '2000-01-02')), isEmpty);
    final one = await findBills(day, day, q: 'Karim');
    expect(one.length, 1);
    expect(one.first.billNo, bills[1]);
    final specs = [for (final b in bills) await buildInvoiceDocSpec(b)];
    final a4 = await buildDocSpecsPdf(specs);
    final th = await buildDocSpecsPdf(specs, thermal: true);
    final single = await buildDocSpecPdfA4(specs.first);
    expect(String.fromCharCodes(a4.take(5)), '%PDF-');
    expect(a4.length, greaterThan(single.length));
    expect(th.length, greaterThan(1000));
    print('OK   find by date + search + merged PDFs (A4 ${a4.length}B, 80mm ${th.length}B)');
  });

  testWidgets('screen lists the day\'s bills, select all, filter', (t) async {
    t.view.physicalSize = const Size(500, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: InvoicePrintScreen()));
    for (var i = 0; i < 40 && find.byKey(Key('pi-bill-${bills.first}')).evaluate().isEmpty; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 120)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.byKey(Key('pi-bill-${bills.first}')), findsOneWidget);
    expect(find.byKey(Key('pi-bill-${bills.last}')), findsOneWidget);
    await t.tap(find.byKey(const Key('pi-all')));
    await t.pump();
    expect(find.text('বাছাই: 2'), findsOneWidget);
    await t.enterText(find.byKey(const Key('pi-q')), 'Karim');
    for (var i = 0; i < 20; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 120)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.byKey(Key('pi-bill-${bills.first}')), findsNothing);
    expect(find.text('বাছাই: 1'), findsOneWidget);
    print('OK   screen date list, select, filter');
    await t.pumpWidget(const SizedBox.shrink());
  });
}
