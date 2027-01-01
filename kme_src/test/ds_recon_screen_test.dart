import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/billing/sale_repository.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/direct_sell/direct_sell_reconciliation_screen.dart';
import 'package:kme_pos_mobile/inventory/product_repository.dart';
import 'package:kme_pos_mobile/purchase/grn_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> settle(WidgetTester t, {int rounds = 10}) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kme-ds-recon-screen');
  DatabaseHelper.testPath = '${tmp.path}/recon-screen.db';

  tearDownAll(() async => (await DatabaseHelper.instance.database).close());

  testWidgets('Direct Sell reconciliation screen posts a real period', (t) async {
    final sale = (await t.runAsync(() async {
      await GrnRepository().save(
        vendorName: 'DS UI Vendor',
        vendorPhone: '01700000000',
        invoiceNo: 'DS-UI-SEED',
        challanNo: '',
        lines: [GrnCartLine(code: 'DS-UI-1', name: 'DS UI Item', qty: 10, rate: 80)],
        discount: 0,
        paidAmount: 0,
        payMethod: 'Due',
      );
      final product = (await ProductRepository().list(query: 'DS-UI-1')).single;
      return SaleRepository().checkout(
        cart: [CartLine(product, 2)],
        customerName: 'DS UI Customer',
        customerPhone: '01922222222',
        discount: 0,
        paidAmount: 0,
        paymentMethod: 'Cash',
        createdBy: 'qa',
        directSell: true,
        applyVat: false,
      );
    }))!;

    t.view.physicalSize = const Size(500, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: DirectSellReconciliationScreen()));
    await settle(t, rounds: 15);

    await t.tap(find.byKey(const ValueKey('draggable-fab')));
    await settle(t, rounds: 6);
    final next = find.byKey(const ValueKey('recon-next'));
    expect(next, findsOneWidget);
    await t.tap(next);
    await settle(t, rounds: 15);

    final post = find.byKey(const ValueKey('recon-post'));
    expect(post, findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('pur-vendor-DS-UI-1')), 'DS UI Vendor Edited');
    await t.enterText(find.byKey(const ValueKey('pur-rate-DS-UI-1')), '85');
    await t.enterText(find.byKey(const ValueKey('pur-paid-DS-UI-1')), '50');
    await t.enterText(find.widgetWithText(TextField, 'Notes / মন্তব্য'), 'DS UI real entry');
    await t.ensureVisible(post);
    await t.tap(post);
    await settle(t, rounds: 25);

    await t.runAsync(() async {
      final db = await DatabaseHelper.instance.database;
      final recons = await db.query('direct_sell_reconciliations', where: 'notes=?', whereArgs: ['DS UI real entry']);
      expect(recons, hasLength(1));
      final saleRow = await db.query('sales', where: 'bill_no=?', whereArgs: [sale.billNo]);
      expect('${saleRow.single['ds_recon_period']}', isNotEmpty);
      final grns = await db.query('grn_header', where: "source='DS_RECON'");
      expect(grns, hasLength(1));
      expect(grns.single['vendor_name'], 'DS UI Vendor Edited');
      expect((grns.single['total'] as num).toDouble(), 170);
      expect((grns.single['paid_amount'] as num).toDouble(), 50);
      expect((grns.single['due_amount'] as num).toDouble(), 120);
      final journals = await db.query('kme_gl_journal', where: "src_type='DSRECON'");
      expect(journals, hasLength(1));
      final lines = await db.query('kme_gl_line', where: 'journal_id=?', whereArgs: [journals.single['id']]);
      final debit = lines.fold<double>(0, (sum, row) => sum + (row['debit'] as num).toDouble());
      final credit = lines.fold<double>(0, (sum, row) => sum + (row['credit'] as num).toDouble());
      expect(debit, credit);
    });
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump();
  });
}
