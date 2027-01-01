// Real-widget entry and SQLite read-back coverage for the remaining service,
// inventory, accounting, and manual-scanner windows. Device-only camera,
// printer, sharing, and file-picker actions are not claimed here.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/billing/sale_repository.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/inventory/inventory_screen.dart';
import 'package:kme_pos_mobile/inventory/product_repository.dart';
import 'package:kme_pos_mobile/purchase/grn_repository.dart';
import 'package:sqflite/sqflite.dart' show Database;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> settle(WidgetTester t, {int rounds = 10}) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<Database> db() => DatabaseHelper.instance.database;

Finder field(String label) => find.widgetWithText(TextField, label);

Future<void> pumpScreen(WidgetTester t, Widget screen) async {
  t.view.physicalSize = const Size(390, 2400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(home: screen));
  await settle(t);
}

Future<void> disposeScreen(WidgetTester t) async {
  await t.pumpWidget(const SizedBox.shrink());
  await t.pump();
}

Future<Product> seedProduct(String code, String name, {double qty = 10, double rate = 100}) async {
  await GrnRepository().save(
    vendorName: 'Real Service Vendor $code',
    vendorPhone: '01700000000',
    invoiceNo: 'RE-$code',
    challanNo: '',
    lines: [GrnCartLine(code: code, name: name, qty: qty, rate: rate)],
    discount: 0,
    paidAmount: 0,
    payMethod: 'Due',
  );
  return (await ProductRepository().list(query: code)).first;
}

Future<void> tapFab(WidgetTester t) async {
  await t.tap(find.byKey(const ValueKey('draggable-fab')));
  await settle(t, rounds: 3);
}

Future<void> tapDialogButton(WidgetTester t, String label) async {
  final button = find.text(label);
  expect(button, findsOneWidget, reason: 'missing dialog button $label');
  await t.ensureVisible(button);
  await t.tap(button);
  await settle(t, rounds: 12);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kme-real-service-screens');
  DatabaseHelper.testPath = '${tmp.path}/real-service.db';

  setUpAll(() async {
    await DatabaseHelper.instance.database;
  });
  tearDownAll(() async => (await db()).close());

  testWidgets('Inventory edit preserves metadata and sales history', (t) async {
    final product = (await t.runAsync(() => seedProduct('RE-INV-EDIT', 'Real Inventory Edit Item')))!;
    final sale = (await t.runAsync(() => SaleRepository().checkout(
          cart: [CartLine(product, 1)],
          customerName: 'Inventory Edit History',
          customerPhone: '01711111110',
          discount: 0,
          paidAmount: 1000,
          paymentMethod: 'Cash',
          createdBy: 'qa',
        )))!;
    await t.runAsync(() async {
      final d = await db();
      await d.update(
        'products',
        {'category': 'Retained category', 'primary_barcode': 'RE-INV-BARCODE', 'tax_percent': 7.5, 'track_serial': 1},
        where: 'code=?',
        whereArgs: ['RE-INV-EDIT'],
      );
    });

    await pumpScreen(t, const InventoryScreen());
    final search = find.byType(TextField);
    expect(search, findsOneWidget);
    await t.enterText(search, 'RE-INV-EDIT');
    await settle(t, rounds: 5);
    final item = find.textContaining('Real Inventory Edit Item');
    expect(item, findsOneWidget);
    await t.tap(item);
    await settle(t, rounds: 4);
    expect(find.text('Product edit'), findsOneWidget);
    await t.enterText(field('Name'), 'Real Inventory Edit Item Updated');
    await t.enterText(field('Sale price'), '125');
    await tapDialogButton(t, 'Save');

    await t.runAsync(() async {
      final rows = await (await db()).query('products', where: 'code=?', whereArgs: ['RE-INV-EDIT']);
      expect(rows, hasLength(1));
      expect(rows.first['name'], 'Real Inventory Edit Item Updated');
      expect((rows.first['price'] as num).toDouble(), 125);
      expect(rows.first['category'], 'Retained category');
      expect(rows.first['primary_barcode'], 'RE-INV-BARCODE');
      expect((rows.first['tax_percent'] as num).toDouble(), 7.5);
      expect(rows.first['track_serial'], 1);
      final details = await (await db()).query('sales_details', where: 'bill_no=?', whereArgs: [sale.billNo]);
      expect(details, hasLength(1));
    });
    expect(t.takeException(), isNull);
    await disposeScreen(t);
  });
}
