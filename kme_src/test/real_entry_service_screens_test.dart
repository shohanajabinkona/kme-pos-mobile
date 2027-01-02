// Real-widget entry and SQLite read-back coverage for the remaining service,
// inventory, accounting, and manual-scanner windows. Device-only camera,
// printer, sharing, and file-picker actions are not claimed here.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/accounting/accounting_screen.dart';
import 'package:kme_pos_mobile/accounting/gl_repository.dart';
import 'package:kme_pos_mobile/amc/amc_screen.dart';
import 'package:kme_pos_mobile/billing/billing_screen.dart';
import 'package:kme_pos_mobile/billing/sale_repository.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/inventory/inventory_screen.dart';
import 'package:kme_pos_mobile/inventory/product_repository.dart';
import 'package:kme_pos_mobile/purchase/grn_repository.dart';
import 'package:kme_pos_mobile/repair/repair_screen.dart';
import 'package:sqflite/sqflite.dart' show Database;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _scannerMethod = MethodChannel('dev.steenbakker.mobile_scanner/scanner/method');
const _scannerEvents = EventChannel('dev.steenbakker.mobile_scanner/scanner/event');
const _scannerOrientationEvents = EventChannel('dev.steenbakker.mobile_scanner/scanner/deviceOrientation');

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
  final button = find.descendant(of: find.byType(AlertDialog), matching: find.text(label));
  expect(button, findsOneWidget, reason: 'missing dialog button $label');
  await t.ensureVisible(button);
  await t.tap(button);
  await settle(t, rounds: 12);
}

Future<void> selectTab(WidgetTester t, String label) async {
  final tab = find.widgetWithText(Tab, label);
  expect(tab, findsOneWidget);
  await t.ensureVisible(tab);
  await t.tap(tab);
  await t.pump();
  await t.pumpAndSettle(const Duration(milliseconds: 100));
  await settle(t, rounds: 4);
}

Future<void> chooseAccount(WidgetTester t, int index, String code) async {
  await t.tap(find.byKey(ValueKey('gl-account-$index')));
  await t.pumpAndSettle();
  final option = find.textContaining(code).last;
  expect(option, findsOneWidget);
  await t.tap(option);
  await t.pumpAndSettle();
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

  setUp(() {
    // The manual-code path is real; only mobile_scanner's Android platform
    // contract is faked because flutter test has no camera implementation.
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_scannerMethod, (call) async {
      if (call.method == 'state') return 1;
      if (call.method == 'start') {
        return <String, Object?>{
          'textureId': 1,
          'cameraDirection': 1,
          'size': <String, double>{'width': 100, 'height': 100},
          'numberOfCameras': 1,
          'currentTorchState': 0,
          'handlesCropAndRotation': true,
          'naturalDeviceOrientation': 'PORTRAIT_UP',
          'sensorOrientation': 90,
        };
      }
      return null;
    });
    for (final channel in [_scannerEvents, _scannerOrientationEvents]) {
      messenger.setMockMethodCallHandler(
        MethodChannel(channel.name, channel.codec),
        (call) async => null,
      );
    }
  });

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

  testWidgets('AMC contract, payment and visit windows save real rows', (t) async {
    await pumpScreen(t, const AmcScreen());
    await tapFab(t);
    expect(find.text('New AMC / Maintenance Contract'), findsOneWidget);
    await t.enterText(field('Client name *'), 'Real AMC Client');
    await t.enterText(field('Phone'), '01622222222');
    await t.enterText(field('Product'), 'Real AMC Product');
    await t.enterText(field('Serial / IMEI'), 'RE-AMC-SERIAL-1');
    await t.enterText(field('Total visits'), '2');
    await t.enterText(field('Contract amount'), '1200');
    await t.enterText(field('Paid now'), '200');
    await t.enterText(field('Checklist'), 'Real AMC checklist');
    await tapDialogButton(t, 'Save');
    await settle(t, rounds: 8);

    late int contractId;
    late String contractNo;
    await t.runAsync(() async {
      final d = await db();
      final rows = await d.query('amc_contracts', where: 'client_name=?', whereArgs: ['Real AMC Client']);
      expect(rows, hasLength(1));
      contractId = rows.first['id'] as int;
      contractNo = rows.first['contract_no'] as String;
      expect((rows.first['amount'] as num).toDouble(), 1200);
      expect((rows.first['paid_amount'] as num).toDouble(), 200);
      final visits = await d.query('amc_visits', where: 'contract_id=?', whereArgs: [contractId]);
      expect(visits, hasLength(2));
    });

    final receive = find.widgetWithText(TextButton, 'Receive');
    expect(receive, findsOneWidget);
    await t.tap(receive);
    await settle(t, rounds: 4);
    expect(find.textContaining('Receive payment --'), findsOneWidget);
    await t.enterText(field('Amount'), '300');
    await tapDialogButton(t, 'Receive');
    await settle(t, rounds: 8);
    await t.runAsync(() async {
      final d = await db();
      final contract = await d.query('amc_contracts', where: 'id=?', whereArgs: [contractId]);
      expect((contract.first['paid_amount'] as num).toDouble(), 500);
      final income = await d.query('kme_income', where: "kind='AMC' AND ref=?", whereArgs: [contractNo]);
      expect(income, hasLength(2));
      expect(income.fold<double>(0, (sum, row) => sum + (row['amount'] as num).toDouble()), 500);
    });

    await selectTab(t, 'Due Visits');
    expect(find.textContaining('Real AMC Client'), findsWidgets);
    final doneButtons = find.widgetWithText(FilledButton, 'Done');
    expect(doneButtons, findsNWidgets(2));
    await t.tap(doneButtons.first);
    await settle(t, rounds: 4);
    await t.enterText(field('Technician name'), 'Real AMC Technician');
    await tapDialogButton(t, 'Mark Done');
    await settle(t, rounds: 8);
    await t.runAsync(() async {
      final d = await db();
      final visits = await d.query('amc_visits', where: 'contract_id=?', whereArgs: [contractId]);
      final completed = visits.where((row) => row['status'] == 'Done').toList();
      expect(completed, hasLength(1));
      expect(completed.first['technician'], 'Real AMC Technician');
      final contract = await d.query('amc_contracts', where: 'id=?', whereArgs: [contractId]);
      expect(contract.first['visits_done'], 1);
    });
    expect(t.takeException(), isNull);
    await disposeScreen(t);
  });

  testWidgets('Repair intake, detail and stock-part windows save real rows', (t) async {
    await t.runAsync(() => ProductRepository().upsert(const Product(
          code: 'RE-REPAIR-PART',
          name: 'Real Repair Part',
          price: 150,
          purchasePrice: 80,
          stock: 10,
        )));
    await pumpScreen(t, const RepairScreen());
    await tapFab(t);
    expect(find.text('নতুন Repair Ticket'), findsOneWidget);
    await t.enterText(field('Client name*'), 'Real Repair Client');
    await t.enterText(field('Phone*'), '01633333333');
    await t.enterText(field('Product*'), 'Real Repair Product');
    await t.enterText(field('Model'), 'RE-MODEL-1');
    await t.enterText(field('Serial'), 'RE-REPAIR-SN-1');
    await t.enterText(field('Fault description*'), 'Real repair fault');
    await t.enterText(field('Est. parts'), '100');
    await t.enterText(field('Est. service'), '200');
    await tapDialogButton(t, 'সেভ');
    await settle(t, rounds: 8);

    late int ticketId;
    late String ticketNo;
    await t.runAsync(() async {
      final rows = await (await db()).query('service_tickets', where: 'client_name=?', whereArgs: ['Real Repair Client']);
      expect(rows, hasLength(1));
      ticketId = rows.first['id'] as int;
      ticketNo = rows.first['ticket_no'] as String;
      expect((rows.first['est_total'] as num).toDouble(), 300);
    });

    final ticket = find.textContaining('Real Repair Client');
    expect(ticket, findsOneWidget);
    await t.tap(ticket);
    await settle(t, rounds: 8);
    await t.enterText(field('Diagnosis'), 'Real repair diagnosis');
    await t.enterText(field('Technician'), 'Real Repair Technician');
    await t.enterText(field('Parts cost (manual)'), '100');
    await t.enterText(field('Service charge'), '200');
    await t.enterText(field('Paid amount'), '50');
    final saveDetail = find.text('সেভ করুন');
    await t.ensureVisible(saveDetail);
    await t.tap(saveDetail);
    await settle(t, rounds: 8);
    await t.runAsync(() async {
      final rows = await (await db()).query('service_tickets', where: 'id=?', whereArgs: [ticketId]);
      expect(rows.first['diagnosis'], 'Real repair diagnosis');
      expect(rows.first['technician'], 'Real Repair Technician');
      expect((rows.first['parts_total'] as num).toDouble(), 100);
      expect((rows.first['service_charge'] as num).toDouble(), 200);
      expect((rows.first['final_amount'] as num).toDouble(), 300);
      expect((rows.first['due_amount'] as num).toDouble(), 250);
    });

    final addPart = find.text('Add part');
    await t.ensureVisible(addPart);
    await t.tap(addPart);
    await settle(t, rounds: 6);
    final pickerField = find.byKey(const ValueKey('repair-part-search'));
    await t.enterText(pickerField, 'RE-REPAIR-PART');
    await settle(t, rounds: 5);
    final part = find.text('Real Repair Part');
    expect(part, findsOneWidget);
    await t.tap(part);
    await settle(t, rounds: 5);
    await t.enterText(field('Qty'), '2');
    await t.enterText(field('Rate (charge to customer)'), '150');
    await tapDialogButton(t, 'যোগ করুন');
    await settle(t, rounds: 10);
    await t.runAsync(() async {
      final d = await db();
      final parts = await d.query('service_parts', where: 'ticket_id=?', whereArgs: [ticketId]);
      expect(parts, hasLength(1));
      expect((parts.first['total'] as num).toDouble(), 300);
      expect((parts.first['cost_total'] as num).toDouble(), 160);
      final product = await d.query('products', where: 'code=?', whereArgs: ['RE-REPAIR-PART']);
      expect((product.first['stock'] as num).toDouble(), 8);
    });

    await t.ensureVisible(saveDetail);
    await t.tap(saveDetail);
    await settle(t, rounds: 8);
    await t.runAsync(() async {
      final rows = await (await db()).query('service_tickets', where: 'id=?', whereArgs: [ticketId]);
      expect(rows.first['ticket_no'], ticketNo);
      expect((rows.first['parts_total'] as num).toDouble(), 300);
      expect((rows.first['final_amount'] as num).toDouble(), 500);
      expect((rows.first['due_amount'] as num).toDouble(), 450);
    });
    expect(t.takeException(), isNull);
    await disposeScreen(t);
  });

  testWidgets('Accounting journal, opening balances and stock take save real rows', (t) async {
    await pumpScreen(t, const AccountingScreen());
    await selectTab(t, 'New Entry');
    await t.enterText(find.byKey(const ValueKey('gl-description')), 'Real manual GL entry');
    await chooseAccount(t, 0, '1110');
    await chooseAccount(t, 1, '3110');
    await t.enterText(find.byKey(const ValueKey('gl-amount-0')), '100');
    await t.enterText(find.byKey(const ValueKey('gl-amount-1')), '100');
    await t.enterText(find.byKey(const ValueKey('gl-memo-0')), 'Real cash debit');
    await t.enterText(find.byKey(const ValueKey('gl-memo-1')), 'Real equity credit');
    final credit = find.descendant(of: find.byType(ToggleButtons).at(1), matching: find.text('Cr'));
    expect(credit, findsOneWidget);
    await t.tap(credit);
    await t.pump();
    final post = find.byKey(const ValueKey('gl-post'));
    await t.ensureVisible(post);
    await t.tap(post);
    await settle(t, rounds: 15);

    late int manualJournalId;
    await t.runAsync(() async {
      final d = await db();
      final journals = await d.query('kme_gl_journal', where: 'description=?', whereArgs: ['Real manual GL entry']);
      expect(journals, hasLength(1));
      manualJournalId = journals.first['id'] as int;
      expect(journals.first['status'], 'POSTED');
      final lines = await d.query('kme_gl_line', where: 'journal_id=?', whereArgs: [manualJournalId]);
      expect(lines, hasLength(2));
      expect(lines.fold<double>(0, (sum, row) => sum + (row['debit'] as num).toDouble()), 100);
      expect(lines.fold<double>(0, (sum, row) => sum + (row['credit'] as num).toDouble()), 100);
      expect(lines.map((row) => row['account_code']).toSet().containsAll({'1110', '3110'}), isTrue);
    });

    await selectTab(t, 'Opening/Stock');
    await settle(t, rounds: 15);
    await t.enterText(find.byKey(const ValueKey('open-stock')), '1000');
    await t.enterText(find.byKey(const ValueKey('open-ar')), '200');
    await t.enterText(find.byKey(const ValueKey('open-cash')), '300');
    await t.enterText(find.byKey(const ValueKey('open-bank')), '100');
    await t.enterText(find.byKey(const ValueKey('open-ap')), '400');
    final postOpening = find.byKey(const ValueKey('open-post'));
    await t.ensureVisible(postOpening);
    await t.tap(postOpening);
    await settle(t, rounds: 15);
    await t.runAsync(() async {
      final d = await db();
      final journals = await d.query('kme_gl_journal', where: "src_type='OPENING'");
      expect(journals, hasLength(1));
      final lines = await d.query('kme_gl_line', where: 'journal_id=?', whereArgs: [journals.first['id']]);
      expect(lines.fold<double>(0, (sum, row) => sum + (row['debit'] as num).toDouble()),
          lines.fold<double>(0, (sum, row) => sum + (row['credit'] as num).toDouble()));
      expect(lines.any((row) => row['account_code'] == '1310' && (row['debit'] as num).toDouble() == 1000), isTrue);
    });

    late double book;
    await t.runAsync(() async {
      book = await GlRepository().balance('1310');
    });
    await settle(t, rounds: 8);
    await t.enterText(find.byKey(const ValueKey('st-physical')), (book + 125).toStringAsFixed(2));
    await t.enterText(field('Reason'), 'Real stock-take reason');
    final postStockTake = find.byKey(const ValueKey('st-post'));
    await t.ensureVisible(postStockTake);
    await t.tap(postStockTake);
    await settle(t, rounds: 15);
    await t.runAsync(() async {
      final d = await db();
      final journals = await d.query('kme_gl_journal', where: "src_type='STOCK_TAKE'");
      expect(journals, hasLength(1));
      final lines = await d.query('kme_gl_line', where: 'journal_id=?', whereArgs: [journals.first['id']]);
      expect(lines, hasLength(2));
      expect(lines.fold<double>(0, (sum, row) => sum + (row['debit'] as num).toDouble()), 125);
      expect(lines.fold<double>(0, (sum, row) => sum + (row['credit'] as num).toDouble()), 125);
      expect(await GlRepository().balance('1310'), book + 125);
    });
    expect(t.takeException(), isNull);
    await disposeScreen(t);
  });

  testWidgets('Billing manual scanner entry adds a product and saves a bill', (t) async {
    final product = (await t.runAsync(() => seedProduct('RE-SCAN-ITEM', 'Real Scanner Item')))!;
    await pumpScreen(t, const BillingScreen());
    final scan = find.byTooltip('Scan');
    expect(scan, findsOneWidget);
    await t.tap(scan);
    await settle(t, rounds: 6);
    expect(find.text('Scan to bill'), findsOneWidget);
    await t.enterText(field('Manual code / serial'), product.code);
    final ok = find.widgetWithText(FilledButton, 'OK');
    expect(ok, findsOneWidget);
    await t.tap(ok);
    await settle(t, rounds: 8);
    expect(find.textContaining('Real Scanner Item'), findsWidgets);
    final done = find.text('Done');
    expect(done, findsOneWidget);
    await t.tap(done);
    await settle(t, rounds: 8);
    expect(find.text('Real Scanner Item'), findsWidgets);

    await t.enterText(field('Customer name'), 'Real Scanner Customer');
    await t.enterText(field('Phone'), '01544444444');
    final checkout = find.text('Checkout / Save Bill');
    await t.ensureVisible(checkout);
    await t.tap(checkout);
    await settle(t, rounds: 18);
    expect(find.text('Bill saved'), findsOneWidget);
    await t.runAsync(() async {
      final d = await db();
      final rows = await d.query('sales', where: 'customer_name=?', whereArgs: ['Real Scanner Customer']);
      expect(rows, hasLength(1));
      expect(rows.first['sale_mode'], 'STOCK_SELL');
      final details = await d.query('sales_details', where: 'bill_no=?', whereArgs: [rows.first['bill_no']]);
      expect(details, hasLength(1));
      expect(details.first['product_id'], product.code);
    });
    await tapDialogButton(t, 'OK');
    expect(t.takeException(), isNull);
    await disposeScreen(t);
  });
}
