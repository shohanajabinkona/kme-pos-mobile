// Real form-entry coverage for screens whose business repository already has
// tests but whose own Save/Checkout path was only covered by open/render audit.
// Every test enters values through the real widget and reads the resulting row
// back from the real SQLite schema. Device-only plugin actions are not mocked
// or claimed here.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/billing/billing_screen.dart';
import 'package:kme_pos_mobile/billing/return_screen.dart';
import 'package:kme_pos_mobile/billing/sale_repository.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/direct_sell/ds_money_screens.dart';
import 'package:kme_pos_mobile/due/due_manager_screen.dart';
import 'package:kme_pos_mobile/expense/expense_screen.dart';
import 'package:kme_pos_mobile/inventory/product_repository.dart';
import 'package:kme_pos_mobile/purchase/grn_payment_screen.dart';
import 'package:kme_pos_mobile/purchase/grn_repository.dart';
import 'package:kme_pos_mobile/vat/vat_screen.dart';
import 'package:kme_pos_mobile/warranty/warranty_screen.dart';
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
  t.view.physicalSize = const Size(500, 2400);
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
    vendorName: 'Real Entry Vendor $code',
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
  // Dialog actions use both FilledButton and TextButton depending on the
  // screen. Tapping the label works for either real button implementation.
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
  final tmp = Directory.systemTemp.createTempSync('kme-real-entry-screens');
  DatabaseHelper.testPath = '${tmp.path}/real-entry.db';

  setUpAll(() async {
    await DatabaseHelper.instance.database;
  });
  tearDownAll(() async => (await db()).close());

  testWidgets('Expense form: real entry saves voucher and payment', (t) async {
    await pumpScreen(t, const ExpenseScreen());
    await tapFab(t);
    expect(find.text('নতুন খরচ (Expense)'), findsOneWidget);
    await t.enterText(field('পরিমাণ (Amount)'), '73');
    await t.enterText(field('পাওনাদার (Payee, ঐচ্ছিক)'), 'Real Entry Payee');
    await t.enterText(field('বিবরণ (Description, ঐচ্ছিক)'), 'real screen entry');
    await tapDialogButton(t, 'Save');
    await t.runAsync(() async {
      final rows = await (await db()).query('expenses', where: 'payee=?', whereArgs: ['Real Entry Payee']);
      expect(rows, hasLength(1));
      expect((rows.first['amount'] as num).toDouble(), 73);
      expect(rows.first['description'], 'real screen entry');
      final payments = await (await db()).query('expense_payments', where: 'expense_id=?', whereArgs: [rows.first['id']]);
      expect(payments, hasLength(1));
      expect((payments.first['amount'] as num).toDouble(), 73);
    });
    expect(t.takeException(), isNull);
    await disposeScreen(t);
  });

  testWidgets('Warranty form: manual warranty saves and is searchable', (t) async {
    await pumpScreen(t, const WarrantyScreen());
    await tapFab(t);
    expect(find.text('ম্যানুয়াল ওয়ারেন্টি এন্ট্রি'), findsOneWidget);
    await t.enterText(field('Product code*'), 'RE-WARRANTY-1');
    await t.enterText(field('Product name*'), 'Real Warranty Item');
    await t.enterText(field('Serial'), 'RE-SN-1');
    await t.enterText(field('Customer'), 'Real Warranty Customer');
    await t.enterText(field('Phone'), '01888888888');
    await t.enterText(field('Warranty (মাস)'), '18');
    await tapDialogButton(t, 'সেভ');
    await t.runAsync(() async {
      final rows = await (await db()).query('kme_warranty', where: 'code=?', whereArgs: ['RE-WARRANTY-1']);
      expect(rows, hasLength(1));
      expect(rows.first['serial'], 'RE-SN-1');
      expect(rows.first['months'], 18);
      expect(rows.first['manual'], 1);
    });
    expect(t.takeException(), isNull);
    await disposeScreen(t);
  });

  testWidgets('VAT Payments tab: real NBR payment saves and posts', (t) async {
    await pumpScreen(t, const VatScreen());
    final tab = find.widgetWithText(Tab, 'Payments to NBR');
    await t.ensureVisible(tab);
    await t.tap(tab);
    // Process the tap first, then advance the TabController animation in
    // fake time. Otherwise PageView can still be between pages and the FAB
    // finder can point at an off-screen copy.
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.pump();
    await settle(t, rounds: 3);
    expect(find.text('মোট NBR-কে পরিশোধ'), findsOneWidget);
    await tapFab(t);
    expect(find.text('VAT Payment (to NBR)'), findsOneWidget);
    await t.enterText(field('Amount*'), '41');
    await t.enterText(field('Period (যেমন 2026-11)'), '2027-01');
    await t.enterText(field('Challan no'), 'RE-VAT-CHALLAN-1');
    await t.enterText(field('Note'), 'real VAT screen entry');
    await tapDialogButton(t, 'সেভ');
    await t.runAsync(() async {
      final rows = await (await db()).query('kme_vat_payments', where: 'challan_no=?', whereArgs: ['RE-VAT-CHALLAN-1']);
      expect(rows, hasLength(1));
      expect((rows.first['amount'] as num).toDouble(), 41);
      expect(rows.first['period'], '2027-01');
      final journals = await (await db()).query('kme_gl_journal', where: "src_type=?", whereArgs: ['VAT_PAYMENT']);
      expect(journals, isNotEmpty);
    });
    expect(t.takeException(), isNull);
    await disposeScreen(t);
  });

  testWidgets('GRN payment form: FIFO payment saves against selected GRN', (t) async {
    final grnNo = (await t.runAsync(() async {
      final result = await GrnRepository().save(
        vendorName: 'Real Entry GRN Vendor',
        vendorPhone: '01700000001',
        invoiceNo: 'RE-GRN-PAY-1',
        challanNo: '',
        lines: const [GrnCartLine(code: 'RE-GRN-PAY-ITEM', name: 'Real GRN Item', qty: 10, rate: 100)],
        discount: 0,
        paidAmount: 0,
        payMethod: 'Due',
      );
      return result.grnNo;
    }))!;
    await pumpScreen(t, const GrnPaymentScreen());
    final row = find.byKey(Key('gp-grn-$grnNo'));
    expect(row, findsOneWidget);
    await t.tap(row);
    await t.enterText(find.byKey(const Key('gp-amt')), '250');
    await t.enterText(find.byKey(const Key('gp-ref')), 'RE-UI-PAYMENT-1');
    await t.ensureVisible(find.byKey(const Key('gp-save')));
    await t.tap(find.byKey(const Key('gp-save')));
    await settle(t, rounds: 15);
    await t.runAsync(() async {
      final payments = await (await db()).query('grn_payments', where: 'grn_no=? AND reference=?', whereArgs: [grnNo, 'RE-UI-PAYMENT-1']);
      expect(payments, hasLength(1));
      expect((payments.first['amount'] as num).toDouble(), 250);
      final header = await (await db()).query('grn_header', where: 'grn_no=?', whereArgs: [grnNo]);
      expect((header.first['due_amount'] as num).toDouble(), 750);
    });
    expect(t.takeException(), isNull);
    await disposeScreen(t);
  });

  testWidgets('Due Manager form: collection and discount save through screen', (t) async {
    final product = (await t.runAsync(() => seedProduct('RE-DUE-ITEM', 'Real Due Item')))!;
    final sale = (await t.runAsync(() => SaleRepository().checkout(
          cart: [CartLine(product, 2)],
          customerName: 'Real Due Customer',
          customerPhone: '01777777777',
          discount: 0,
          paidAmount: 0,
          paymentMethod: 'Cash',
          createdBy: 'qa',
        )))!;
    expect(sale.due, greaterThan(0));
    await pumpScreen(t, const DueManagerScreen());
    final party = find.text('Real Due Customer');
    expect(party, findsOneWidget);
    await t.tap(party);
    await settle(t, rounds: 3);
    await t.enterText(field('আদায়ের পরিমাণ'), '40');
    await t.enterText(field('মওকুফ (discount, ঐচ্ছিক)'), '5');
    await tapDialogButton(t, 'Collect');
    await t.runAsync(() async {
      final rows = await (await db()).query('customer_due_collections', where: 'customer_phone=?', whereArgs: ['01777777777']);
      expect(rows, hasLength(1));
      expect((rows.first['amount_paid'] as num).toDouble(), 40);
      expect((rows.first['due_discount'] as num).toDouble(), 5);
    });
    expect(t.takeException(), isNull);
    await disposeScreen(t);
  });

  testWidgets('Return form: find invoice, enter qty and process return', (t) async {
    final product = (await t.runAsync(() => seedProduct('RE-RETURN-ITEM', 'Real Return Item')))!;
    final sale = (await t.runAsync(() => SaleRepository().checkout(
          cart: [CartLine(product, 2)],
          customerName: 'Real Return Customer',
          customerPhone: '01666666666',
          discount: 0,
          paidAmount: product.price * 2,
          paymentMethod: 'Cash',
          createdBy: 'qa',
        )))!;
    await pumpScreen(t, const ReturnScreen());
    await t.enterText(field('Invoice No (bill_no)'), sale.billNo);
    await t.tap(find.widgetWithText(FilledButton, 'Find'));
    await settle(t, rounds: 12);
    expect(find.textContaining('Real Return Customer'), findsWidgets);
    await t.enterText(field('Qty'), '1');
    await t.ensureVisible(find.text('✅ Process Return & Save'));
    await t.tap(find.text('✅ Process Return & Save'));
    await settle(t, rounds: 15);
    expect(find.text('Return Saved'), findsOneWidget);
    await t.runAsync(() async {
      final rows = await (await db()).query('sales_returns', where: 'original_bill_no=?', whereArgs: [sale.billNo]);
      expect(rows, hasLength(1));
    });
    await tapDialogButton(t, 'OK');
    expect(t.takeException(), isNull);
    await disposeScreen(t);
  });

  testWidgets('Billing form: product picker and checkout save a real bill', (t) async {
    final product = (await t.runAsync(() => seedProduct('RE-BILL-ITEM', 'Real Billing Item')))!;
    await pumpScreen(t, const BillingScreen());
    await tapFab(t);
    final pickerField = find.descendant(of: find.byType(Dialog), matching: find.byType(TextField)).first;
    await t.enterText(pickerField, product.code);
    await settle(t, rounds: 4);
    await t.tap(find.text(product.name));
    await settle(t, rounds: 4);
    await t.enterText(field('Customer name'), 'Real Billing Customer');
    await t.enterText(field('Phone'), '01555555555');
    await settle(t, rounds: 4);
    final checkout = find.text('Checkout / Save Bill');
    await t.ensureVisible(checkout);
    await t.tap(checkout);
    await settle(t, rounds: 18);
    expect(find.text('Bill saved'), findsOneWidget);
    await t.runAsync(() async {
      final rows = await (await db()).query('sales', where: 'customer_name=?', whereArgs: ['Real Billing Customer']);
      expect(rows, hasLength(1));
      expect(rows.first['sale_mode'], 'STOCK_SELL');
      final details = await (await db()).query('sales_details', where: 'bill_no=?', whereArgs: [rows.first['bill_no']]);
      expect(details, hasLength(1));
    });
    await tapDialogButton(t, 'OK');
    expect(t.takeException(), isNull);
    await disposeScreen(t);
  });

  testWidgets('Billing membership quick-add: member is created and applied', (t) async {
    final product = (await t.runAsync(() => seedProduct('RE-MEMBER-ITEM', 'Real Member Item')))!;
    await pumpScreen(t, const BillingScreen());
    await tapFab(t);
    final pickerField = find.descendant(of: find.byType(Dialog), matching: find.byType(TextField)).first;
    await t.enterText(pickerField, product.code);
    await settle(t, rounds: 4);
    await t.tap(find.text(product.name));
    await settle(t, rounds: 4);
    final enrol = find.text('Enrol as member');
    await t.ensureVisible(enrol);
    await t.tap(enrol);
    await settle(t, rounds: 4);
    expect(find.text('Add New Membership'), findsOneWidget);
    await t.enterText(field('Member Name *'), 'Real Member Customer');
    await t.enterText(field('Mobile *'), '01444444444');
    await tapDialogButton(t, 'Save & Apply');
    expect(find.textContaining('Membership applied'), findsOneWidget);
    await t.runAsync(() async {
      final rows = await (await db()).query('kme_members', where: 'member_phone=?', whereArgs: ['01444444444']);
      expect(rows, hasLength(1));
      expect(rows.first['member_name'], 'Real Member Customer');
      expect(rows.first['status'], 'Active');
    });
    expect(t.takeException(), isNull);
    await disposeScreen(t);
  });

  testWidgets('Direct Sell advance form: isolated advance saves', (t) async {
    await pumpScreen(t, const DsAdvanceScreen());
    await t.enterText(find.byKey(const Key('dsa-name')), 'Real DS Advance Customer');
    await t.enterText(find.byKey(const Key('dsa-phone')), '01333333333');
    await t.enterText(find.byKey(const Key('dsa-amount')), '88');
    await t.ensureVisible(find.byKey(const Key('dsa-save')));
    await t.tap(find.byKey(const Key('dsa-save')));
    await settle(t, rounds: 12);
    await t.runAsync(() async {
      final rows = await (await db()).query('direct_sell_advances', where: 'customer_name=?', whereArgs: ['Real DS Advance Customer']);
      expect(rows, hasLength(1));
      expect((rows.first['amount'] as num).toDouble(), 88);
      expect(rows.first['ds_recon_period'], '');
    });
    expect(t.takeException(), isNull);
    await disposeScreen(t);
  });

  testWidgets('Direct Sell expense form: isolated expense saves', (t) async {
    await pumpScreen(t, const DsExpenseScreen());
    await t.enterText(find.byKey(const Key('dse-category')), 'Real DS Cost');
    await t.enterText(find.byKey(const Key('dse-amount')), '33');
    await t.ensureVisible(find.byKey(const Key('dse-save')));
    await t.tap(find.byKey(const Key('dse-save')));
    await settle(t, rounds: 12);
    await t.runAsync(() async {
      final rows = await (await db()).query('direct_sell_expenses', where: 'category=?', whereArgs: ['Real DS Cost']);
      expect(rows, hasLength(1));
      expect((rows.first['amount'] as num).toDouble(), 33);
      expect(rows.first['ds_recon_period'], '');
    });
    expect(t.takeException(), isNull);
    await disposeScreen(t);
  });
}
