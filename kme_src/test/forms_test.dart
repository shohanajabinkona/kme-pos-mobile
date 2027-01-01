// Real-entry tests: each form is opened, filled with real values, saved,
// and the database is then read back to prove the row exists.
// Run in CI by .github/workflows/qa.yml. Timings are printed as "TIME ...".
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/billing/sale_repository.dart';
import 'package:kme_pos_mobile/barcode/barcode_resolver.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/inventory/product_repository.dart';
import 'package:kme_pos_mobile/inventory/inventory_screen.dart';
import 'package:kme_pos_mobile/purchase/grn_screen.dart';
import 'package:kme_pos_mobile/vendor/vendor_ledger_screen.dart';
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> settle(WidgetTester t, {int rounds = 8}) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 120)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<Database> db() => DatabaseHelper.instance.database;

Finder field(String label) => find.widgetWithText(TextField, label);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kme');
  DatabaseHelper.testPath = '${tmp.path}/t.db';

  tearDownAll(() async {
    await (await db()).close();
  });

  testWidgets('database opens and demo stock is seeded', (t) async {
    final sw = Stopwatch()..start();
    await t.runAsync(() async {
      final d = await db();
      final n = Sqflite.firstIntValue(await d.rawQuery('SELECT COUNT(*) FROM products'));
      expect(n, 95, reason: 'demo products seeded');
      final b = Sqflite.firstIntValue(await d.rawQuery('SELECT COUNT(*) FROM product_batches'));
      expect(b, greaterThan(50));
    });
    print('TIME db-open+seed ${sw.elapsedMilliseconds} ms');
  });

  testWidgets('Inventory: Add item saves a real product', (t) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    await t.pumpWidget(const MaterialApp(home: InventoryScreen()));
    await settle(t);
    final sw = Stopwatch()..start();
    await t.tap(find.byKey(const ValueKey('draggable-fab')));
    await settle(t, rounds: 2);
    expect(find.text('New product'), findsOneWidget);
    await t.enterText(field('Code (unique)'), 'QA-1');
    await t.enterText(field('Name'), 'QA Test Item');
    await t.enterText(field('Sale price'), '250');
    await t.enterText(field('Purchase price'), '200');
    await t.enterText(field('Stock qty'), '7');
    await t.tap(find.text('Save'));
    await settle(t);
    print('TIME inventory-add ${sw.elapsedMilliseconds} ms');
    await t.runAsync(() async {
      final r = await (await db()).query('products', where: 'code=?', whereArgs: ['QA-1']);
      expect(r.length, 1);
      expect(r.first['name'], 'QA Test Item');
      expect((r.first['price'] as num).toDouble(), 250);
    });
  });

  testWidgets('Vendor: Add vendor saves a real vendor', (t) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    await t.pumpWidget(const MaterialApp(home: VendorLedgerScreen()));
    await settle(t);
    final sw = Stopwatch()..start();
    await t.tap(find.byKey(const ValueKey('draggable-fab')));
    await settle(t, rounds: 2);
    await t.enterText(field('নাম*'), 'QA Vendor Ltd');
    await t.enterText(field('ফোন'), '01700000000');
    await t.tap(find.text('সেভ'));
    await settle(t);
    print('TIME vendor-add ${sw.elapsedMilliseconds} ms');
    await t.runAsync(() async {
      final r = await (await db()).query('vendors', where: 'name=?', whereArgs: ['QA Vendor Ltd']);
      expect(r.length, 1);
    });
  });

  testWidgets('GRN: Add item + save creates GRN, batch, serials, vendor due, warranty', (t) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    await t.pumpWidget(const MaterialApp(home: GrnScreen()));
    await settle(t);
    final sw = Stopwatch()..start();
    await t.enterText(field('Vendor*'), 'QA Vendor Ltd');
    await t.tap(find.byKey(const ValueKey('draggable-fab')));
    await settle(t, rounds: 2);
    await t.enterText(field('Code (নতুন হলে নতুন কোড লিখুন)'), 'QA-GRN-1');
    await settle(t, rounds: 2);
    await t.enterText(field('নাম*'), 'QA GRN Item');
    await t.enterText(field('Qty'), '5');
    await t.enterText(field('Buy rate'), '100');
    await t.enterText(field('Warranty (মাস, 0 = নেই)'), '12');
    await t.enterText(find.widgetWithText(TextField, 'Serial numbers (কমা বা নতুন লাইন, ঐচ্ছিক)'), 'SN1, SN2, SN3');
    await t.tap(find.text('যোগ করুন'));
    await settle(t, rounds: 2);
    expect(find.textContaining('QA GRN Item'), findsWidgets);
    await t.enterText(field('Paid now (blank = 0)'), '100');
    final saveBtn = find.textContaining('Save');
    await t.ensureVisible(saveBtn.first);
    await t.tap(saveBtn.first);
    await settle(t);
    print('TIME grn-add+save ${sw.elapsedMilliseconds} ms');
    await t.runAsync(() async {
      final d = await db();
      final g = await d.query('grn_header', where: 'vendor_name=?', whereArgs: ['QA Vendor Ltd']);
      expect(g.length, 1, reason: 'GRN header saved');
      expect((g.first['total'] as num).toDouble(), 300, reason: '3 serials x 100');
      expect((g.first['due_amount'] as num).toDouble(), 200);
      final p = await d.query('products', where: 'code=?', whereArgs: ['QA-GRN-1']);
      expect((p.first['stock'] as num).toInt(), 3);
      final s = await d.query('product_serials', where: 'product_id=?', whereArgs: ['QA-GRN-1']);
      expect(s.length, 3);
      final w = await d.query('kme_warranty', where: 'code=?', whereArgs: ['QA-GRN-1']);
      expect(w.length, 1);
    });
  });

  testWidgets('Billing: scan serial, sell serial-wise + non-serial; warranty from SALE date', (t) async {
    await t.runAsync(() async {
      final d = await db();
      final sw = Stopwatch()..start();
      final hit = await BarcodeResolver().resolve('SN2');
      expect(hit, isNotNull, reason: 'scanned serial resolves');
      expect(hit!.serial, 'SN2');
      expect(hit.product.code, 'QA-GRN-1');
      final line = CartLine(hit.product, 1)..serials.add('SN2');
      final plain = CartLine((await ProductRepository().list(query: '101')).first, 2);
      final res = await SaleRepository().checkout(
        cart: [line, plain],
        customerName: 'QA Customer',
        customerPhone: '01800000000',
        discount: 0,
        paidAmount: 0,
        paymentMethod: 'Cash',
        createdBy: 'qa',
      );
      print('TIME billing-checkout ${sw.elapsedMilliseconds} ms  bill=${res.billNo}');
      final sn = await d.query('product_serials', where: 'serial_no=?', whereArgs: ['SN2']);
      expect(sn.first['status'], 'SOLD');
      expect(sn.first['sale_bill_no'], res.billNo);
      final stock = await d.query('products', where: 'code=?', whereArgs: ['QA-GRN-1']);
      expect((stock.first['stock'] as num).toInt(), 2, reason: '3 in, 1 sold');
      final w = await d.query('kme_warranty', where: 'bill_no=? AND code=?', whereArgs: [res.billNo, 'QA-GRN-1']);
      expect(w.length, 1, reason: 'customer warranty created at sale');
      expect(w.first['months'], 12);
      final today = DateTime.now().toIso8601String().substring(0, 10);
      expect(w.first['start_date'], today, reason: 'customer warranty starts on sale date');
      expect((w.first['end_date'] as String).substring(0, 4), '${DateTime.now().year + 1}');
      expect(w.first['serial'], 'SN2');
      // a sold serial can no longer be scanned into a bill
      expect(await BarcodeResolver().resolve('SN2'), isNull);
    });
  });
}
