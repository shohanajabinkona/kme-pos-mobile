import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/accounts/accounts_repository.dart';
import 'package:kme_pos_mobile/accounts/accounts_screen.dart';
import 'package:kme_pos_mobile/billing/sale_repository.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/expense/expense_repository.dart';
import 'package:kme_pos_mobile/inventory/product_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> settle(WidgetTester t, {int rounds = 6}) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 120)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmea');
  DatabaseHelper.testPath = '${tmp.path}/a.db';
  final repo = AccountsRepository();
  final today = DateTime.now().toIso8601String().substring(0, 10);

  tearDownAll(() async {
    await (await DatabaseHelper.instance.database).close();
  });

  test('split payment text and channel names', () {
    expect(normalizeChannel('bKash'), 'bKash');
    expect(normalizeChannel(''), 'Cash');
    expect(parseSplit('Cash (1,000) + bKash (500)', 1500), {'Cash': 1000.0, 'bKash': 500.0});
    expect(parseSplit('Card', 70), {'Card': 70.0});
  });

  testWidgets('real entries: opening, sale, expense, transfer -> channel balances', (t) async {
    await t.runAsync(() async {
      expect(await repo.setOpening('Cash', 1000, '2020-01-01'), isNull);
      final p = (await ProductRepository().list(query: '101')).first;
      await SaleRepository().checkout(
        cart: [CartLine(p, 1)],
        customerName: 'A',
        customerPhone: '',
        discount: 0,
        paidAmount: p.price,
        paymentMethod: 'bKash',
        createdBy: 'qa',
      );
      await ExpenseRepository().add(category: 'Rent', amount: 70, paymentMethod: 'Cash');
      expect(await repo.transfer(from: 'Cash', to: 'Cash', amount: 5, date: today), isNotNull, reason: 'same account rejected');
      expect(await repo.transfer(from: 'Cash', to: 'Bank', amount: 0, date: today), isNotNull, reason: 'zero rejected');
      expect(await repo.transfer(from: 'Cash', to: 'Bank', amount: 300, date: today, ref: 'T1'), isNull);
      final d = await DatabaseHelper.instance.database;
      await d.insert('kme_vat_payments', {'date': today, 'period': 'T', 'amount': 25, 'method': 'Cash', 'challan_no': 'C1'});
      await d.insert('kme_income', {'date': today, 'kind': 'AMC', 'ref': 'A1', 'party': 'X', 'amount': 60, 'method': 'bKash'});
      final s = await repo.summary('2000-01-01', today);
      expect(s.balance('Cash'), 1000 - 70 - 300 - 25, reason: 'VAT payment leaves cash');
      expect(s.balance('Bank'), 300);
      expect(s.balance('bKash'), p.price + 60, reason: 'AMC receipt arrives in bKash');
      expect(s.total, 1000 - 70 - 25 + 60 + p.price);
    });
  });

  testWidgets('Accounts screen: Transfer form saves a real transfer', (t) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: AccountsScreen()));
    await settle(t);
    await t.tap(find.text('Transfer'));
    await settle(t, rounds: 3);
    await t.enterText(find.widgetWithText(TextField, 'Amount'), '40');
    await t.enterText(find.widgetWithText(TextField, 'Ref'), 'UI1');
    await t.ensureVisible(find.byKey(const ValueKey('transfer-save')));
    await t.tap(find.byKey(const ValueKey('transfer-save')));
    await settle(t);
    expect(find.textContaining('Transfer saved'), findsOneWidget);
    await t.runAsync(() async {
      final r = await repo.recentTransfers();
      expect(r.any((x) => x['ref_no'] == 'UI1' && (x['amount'] as num) == 40), isTrue);
    });
  });

  testWidgets('Cash count: open, enter notes, close -> over/short saved', (t) async {
    t.view.physicalSize = const Size(390 * 3, 1800 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: AccountsScreen()));
    await settle(t);
    await t.tap(find.text('Cash Count'));
    await settle(t, rounds: 3);
    await t.ensureVisible(find.byKey(const ValueKey('cc-open')));
    await t.tap(find.byKey(const ValueKey('cc-open')));
    await settle(t);
    await t.enterText(find.byKey(const ValueKey('denom-500')), '1');
    await t.enterText(find.byKey(const ValueKey('denom-100')), '2');
    await settle(t, rounds: 2);
    expect(find.textContaining('Counted: 700.00'), findsOneWidget);
    await t.ensureVisible(find.byKey(const ValueKey('cc-close')));
    await t.tap(find.byKey(const ValueKey('cc-close')));
    await settle(t);
    await t.runAsync(() async {
      final c = await repo.cashCounts();
      expect(c.first['status'], 'CLOSED');
      expect((c.first['counted'] as num).toDouble(), 700);
      final expected = (c.first['expected'] as num).toDouble();
      expect((c.first['over_short'] as num).toDouble(), closeTo(700 - expected, 0.01));
      final dn = await (await DatabaseHelper.instance.database).query('kme_cash_denoms', where: 'count_id=?', whereArgs: [c.first['id']]);
      expect(dn.length, 2);
    });
  });
}
