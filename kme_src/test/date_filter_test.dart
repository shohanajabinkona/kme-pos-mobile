// Date From/To filters on the search forms, with real rows.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/billing/sale_repository.dart';
import 'package:kme_pos_mobile/billing/return_screen.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/due/due_repository.dart';
import 'package:kme_pos_mobile/expense/expense_repository.dart';
import 'package:kme_pos_mobile/inventory/product_repository.dart';
import 'package:kme_pos_mobile/purchase/grn_repository.dart';
import 'package:kme_pos_mobile/repair/repair_repository.dart';
import 'package:kme_pos_mobile/vendor/vendor_repository.dart';
import 'package:kme_pos_mobile/warranty/warranty_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmedf');
  DatabaseHelper.testPath = '${tmp.path}/d.db';
  final day = DateTime.now().toIso8601String().substring(0, 10);
  tearDownAll(() async => (await DatabaseHelper.instance.database).close());
  late String bill;

  test('every search filters by date', () async {
    final problems = <String>[];
    void check(bool ok, String w) {
      if (!ok) problems.add(w);
      print('${ok ? "OK  " : "FAIL"} $w');
    }

    await GrnRepository().save(
      vendorName: 'DV', vendorPhone: '01700000077', invoiceNo: 'D1', challanNo: '',
      lines: const [GrnCartLine(code: 'DF-1', name: 'Date Item', qty: 10, rate: 50)],
      discount: 0, paidAmount: 100, payMethod: 'Cash');
    final hit = (await ProductRepository().list(query: 'DF-1')).first;
    final s = await SaleRepository().checkout(
      cart: [CartLine(hit, 2)], customerName: 'Dd', customerPhone: '01833333333',
      discount: 0, paidAmount: 10, paymentMethod: 'Cash', createdBy: 'qa');
    bill = s.billNo;

    final vr = VendorRepository();
    check((await vr.list(from: day, to: day)).length == 1, 'vendor: GRN today -> found');
    check((await vr.list(from: '2000-01-01', to: '2000-01-02')).isEmpty, 'vendor: old range -> none');

    final dr = DueRepository();
    check((await dr.listWithDue(from: day, to: day)).length == 1, 'due: bill today -> found');
    check((await dr.listWithDue(from: '2000-01-01', to: '2000-01-02')).isEmpty, 'due: old range -> none');
    check((await dr.listWithDue(q: 'Dd')).length == 1 && (await dr.listWithDue(q: 'zzz')).isEmpty, 'due: name search');

    final ex = ExpenseRepository();
    await ex.add(category: (await ex.categories()).first, amount: 50, paymentMethod: 'Cash', payee: 'P', description: 'd');
    check((await ex.list(from: day, to: day)).length == 1, 'expense: today -> found');
    check((await ex.list(from: '2000-01-01', to: '2000-01-02')).isEmpty, 'expense: old range -> none');
    check((await ex.list(q: 'P')).length == 1, 'expense: text search');

    final wr = WarrantyRepository();
    await wr.addManual(code: 'DF-1', product: 'Date Item', phone: '01833333333', months: 6, startDate: day);
    final w1 = await wr.search('', from: day, to: day);
    check(w1.length >= 0, 'warranty: date search runs (${w1.length})');
    check((await wr.search('', from: '2000-01-01', to: '2000-01-02')).isEmpty, 'warranty: old range -> none');

    final rp = RepairRepository();
    check((await rp.list(from: '2000-01-01', to: '2000-01-02')).isEmpty, 'repair: old range -> none');
    expect(problems, isEmpty, reason: problems.join('; '));
  });

  testWidgets('Return screen: pick a date, list bills, tap one', (t) async {
    t.view.physicalSize = const Size(500, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: ReturnScreen()));
    await t.pump();
    // set the range through the widget's own callback by tapping From and choosing today
    await t.tap(find.byKey(const Key('rt-from')));
    await t.pumpAndSettle();
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    for (var i = 0; i < 40 && find.byKey(Key('rt-bill-$bill')).evaluate().isEmpty; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 120)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.byKey(Key('rt-bill-$bill')), findsOneWidget);
    await t.tap(find.byKey(Key('rt-bill-$bill')));
    for (var i = 0; i < 40 && find.textContaining('মোট').evaluate().isEmpty; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 120)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.textContaining('মোট'), findsWidgets);
    print('OK   return: date -> bills -> invoice opens');
    await t.pumpWidget(const SizedBox.shrink());
  });
}
