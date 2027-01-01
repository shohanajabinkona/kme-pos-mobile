// Real entries for the isolated Direct Sell forms: due collection, advance,
// expense -- saved, read back, shown in Channel Watch, kept out of the main books.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/accounts/accounts_repository.dart';
import 'package:kme_pos_mobile/billing/sale_repository.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/direct_sell/ds_money_repository.dart';
import 'package:kme_pos_mobile/direct_sell/ds_money_screens.dart';
import 'package:kme_pos_mobile/inventory/product_repository.dart';
import 'package:kme_pos_mobile/purchase/grn_repository.dart';
import 'package:kme_pos_mobile/reports/report_catalog.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmeds');
  DatabaseHelper.testPath = '${tmp.path}/d.db';
  final day = DateTime.now().toIso8601String().substring(0, 10);
  final repo = DsMoneyRepository();

  Future<List<List<String>>> rep(String id) async {
    final db = await DatabaseHelper.instance.database;
    return (await reportCatalog.firstWhere((d) => d.id == id).run!(db, '2000-01-01', day)).rows;
  }

  tearDownAll(() async => (await DatabaseHelper.instance.database).close());

  test('DS collection, advance, expense: save, read back, channel watch, isolation', () async {
    final problems = <String>[];
    void check(bool ok, String w) {
      if (!ok) problems.add(w);
      print('${ok ? "OK  " : "FAIL"} $w');
    }

    await GrnRepository().save(
      vendorName: 'V', vendorPhone: '01700000002', invoiceNo: 'I1', challanNo: '',
      lines: const [GrnCartLine(code: 'DSM-1', name: 'DS Item', qty: 20, rate: 100)],
      discount: 0, paidAmount: 2000, payMethod: 'Cash',
    );
    final p = (await ProductRepository().list(query: 'DSM-1')).first;
    // two DS bills with due, same client
    final b1 = await SaleRepository().checkout(cart: [CartLine(p, 2)], customerName: 'Rahim', customerPhone: '01911111111',
        discount: 0, paidAmount: 50, paymentMethod: 'Cash', createdBy: 'qa', directSell: true);
    final b2 = await SaleRepository().checkout(cart: [CartLine(p, 1)], customerName: 'Rahim', customerPhone: '01911111111',
        discount: 0, paidAmount: 0, paymentMethod: 'Cash', createdBy: 'qa', directSell: true);
    var open = await repo.openBills();
    check(open.length == 2, 'open DS bills listed (2)');
    final d1 = open.firstWhere((b) => b.billNo == b1.billNo).live;
    final d2 = open.firstWhere((b) => b.billNo == b2.billNo).live;
    check(d1 > 0 && d2 > 0, 'live due > 0 on both');
    check((await repo.openBills(q: '01911111111')).length == 2, 'search by phone works');
    check((await repo.openBills(q: 'nobody')).isEmpty, 'search no match gives empty');

    // validation
    var err = '';
    try { await repo.saveCollection(bills: [open.first], mode: 'partial', amount: 0, channel: 'Cash'); } catch (e) { err = '$e'; }
    check(err.isNotEmpty, 'zero amount refused');
    err = '';
    try { await repo.saveCollection(bills: [open.first], mode: 'partial', amount: open.first.live + 10, channel: 'Cash'); } catch (e) { err = '$e'; }
    check(err.isNotEmpty, 'more than live due refused');

    // partial collection over both bills, bKash
    final half = (d1 + d2) / 2;
    final rc = await repo.saveCollection(bills: open, mode: 'partial', amount: half, channel: 'bkash', note: 'part');
    check(rc.startsWith('DSC-'), 'collection saved: $rc');
    open = await repo.openBills();
    final live = open.fold<double>(0, (s, b) => s + b.live);
    check((live - (d1 + d2 - half)).abs() < 0.01, 'live due reduced by the collected amount');
    // full collection of the rest
    await repo.saveCollection(bills: open, mode: 'full', amount: 0, channel: 'Cash');
    check((await repo.openBills()).isEmpty, 'full collection closes all bills');
    check((await repo.collections()).length == 2, 'history has 2 collections');

    // advance, then use it
    await repo.saveAdvance(name: 'Karim', phone: '01922222222', amount: 500, channel: 'Nagad');
    err = '';
    try { await repo.saveAdvance(name: 'x', phone: '', amount: 5, channel: 'Cash'); } catch (e) { err = '$e'; }
    check(err.isNotEmpty, 'advance without phone refused');
    check((await repo.advanceOpenFor('01922222222')) == 500, 'advance open = 500');
    final b3 = await SaleRepository().checkout(cart: [CartLine(p, 1)], customerName: 'Karim', customerPhone: '01922222222',
        discount: 0, paidAmount: 0, paymentMethod: 'Cash', createdBy: 'qa', directSell: true);
    final o3 = (await repo.openBills(q: b3.billNo)).first;
    await repo.saveCollection(bills: [o3], mode: 'partial', amount: 40, channel: 'Cash', useAdvance: true);
    check((await repo.advanceOpenFor('01922222222')) == 460, 'advance used: 500 -> 460');
    final ch0 = (await repo.collections()).first;
    await repo.deleteCollection(ch0.id);
    check((await repo.advanceOpenFor('01922222222')) == 500, 'delete collection releases the advance');

    // expense
    await repo.saveExpense(category: 'Courier', amount: 75, channel: 'bKash');
    err = '';
    try { await repo.saveExpense(category: '', amount: 5, channel: 'Cash'); } catch (e) { err = '$e'; }
    check(err.isNotEmpty, 'expense without category refused');
    check((await repo.expenses()).length == 1, 'expense saved and listed');

    // channel watch
    final w = {for (final r in await rep('ds_channel')) r[0]: r};
    num n(String s) => num.parse(s.replaceAll(',', ''));
    check(w['bKash'] != null && n(w['bKash']![2]) > 0 && n(w['bKash']![5]) == 75, 'channel watch: bKash collection + expense 75');
    check(w['Nagad'] != null && n(w['Nagad']![3]) == 500, 'channel watch: Nagad advance 500');
    check(w['Cash'] != null && n(w['Cash']![1]) == 50, 'channel watch: Cash bill-paid 50');

    // isolation: nothing in normal money reports / accounts
    check(!(await rep('collection')).any((r) => r.join('|').contains('Rahim')), 'DS collection NOT in normal Collection report');
    check(!(await rep('client_due')).any((r) => r.join('|').contains('Rahim')), 'DS bills NOT in Client Due');
    final mv = await AccountsRepository().movements('2000-01-01', day);
    check(!mv.any((m) => m.ref.startsWith('DSC') || m.channel == 'Nagad'), 'Accounts ledger untouched by DS money');
    // ---------- returns ----------
    final rb = await SaleRepository().checkout(cart: [CartLine(p, 4)], customerName: 'Jamal', customerPhone: '01944444444',
        discount: 0, paidAmount: 400, paymentMethod: 'Cash', createdBy: 'qa', directSell: true);
    final stockBefore = (await ProductRepository().list(query: 'DSM-1')).first.stock;
    final items = await repo.returnItems(rb.billNo);
    check(items.length == 1 && items.first.avail == 4, 'return items listed, 4 available');
    err = '';
    try { await repo.saveReturn(billNo: rb.billNo, qtys: {items.first.id: 9}, refund: 0, channel: 'Cash', goodsAction: DsMoneyRepository.goodsActions.keys.first); } catch (e) { err = '$e'; }
    check(err.isNotEmpty, 'return more than sold refused');
    err = '';
    try { await repo.saveReturn(billNo: rb.billNo, qtys: {}, refund: 0, channel: 'Cash', goodsAction: DsMoneyRepository.goodsActions.keys.first); } catch (e) { err = '$e'; }
    check(err.isNotEmpty, 'empty return refused');
    final rno = await repo.saveReturn(billNo: rb.billNo, qtys: {items.first.id: 2}, refund: 0, channel: 'bKash', goodsAction: DsMoneyRepository.goodsActions.keys.first, note: 'defect');
    check(rno.startsWith('DSR-'), 'return saved: $rno');
    check((await repo.returnItems(rb.billNo)).first.avail == 2, 'available now 2');
    check((await ProductRepository().list(query: 'DSM-1')).first.stock == stockBefore, 'main stock untouched by DS return');
    final rr = (await repo.returns()).first;
    check(rr.amount > 0 && rr.channel == 'bKash', 'refund amount ${rr.amount} on bKash');
    final w2 = {for (final r in await rep('ds_channel')) r[0]: r};
    check(w2['bKash'] != null && num.parse(w2['bKash']![4].replaceAll(',', '')) == rr.amount, 'channel watch: bKash refund shown');
    await repo.deleteReturn(rr.id);
    check((await repo.returns()).isEmpty, 'return deleted');
    final st = await rep('ds_statement');
    final types = st.map((r) => r[2]).toSet();
    check(types.contains('Bill'), 'DS statement: has bills');
    check(types.any((x) => x.startsWith('Collection')), 'DS statement: has collections');
    check(st.every((r) => r.length == 9), 'DS statement: 9 columns per row');
    expect(problems, isEmpty, reason: problems.join('; '));
  });

  test('DS return quantities are tracked by sales line id', () async {
    final p = (await ProductRepository().list(query: 'DSM-1')).first;
    final sale = await SaleRepository().checkout(
      cart: [CartLine(p, 2), CartLine(p, 2)],
      customerName: 'Duplicate Line Customer',
      customerPhone: '01944444445',
      discount: 0,
      paidAmount: 0,
      paymentMethod: 'Cash',
      createdBy: 'qa',
      directSell: true,
      applyVat: false,
    );
    final before = await repo.returnItems(sale.billNo);
    expect(before, hasLength(2));
    final first = before.first;
    final second = before.last;
    await repo.saveReturn(
      billNo: sale.billNo,
      qtys: {first.id: 1},
      refund: 0,
      channel: 'Cash',
      goodsAction: DsMoneyRepository.goodsActions.keys.first,
    );
    final after = await repo.returnItems(sale.billNo);
    expect(after.firstWhere((i) => i.id == first.id).avail, 1);
    expect(after.firstWhere((i) => i.id == second.id).avail, 2);
  });

  test('DS collection and return revalidate stale screen quantities', () async {
    final p = (await ProductRepository().list(query: 'DSM-1')).first;
    final collectionSale = await SaleRepository().checkout(
      cart: [CartLine(p, 3)],
      customerName: 'Stale Collection Customer',
      customerPhone: '01944444446',
      discount: 0,
      paidAmount: 0,
      paymentMethod: 'Cash',
      createdBy: 'qa',
      directSell: true,
      applyVat: false,
    );
    final open = (await repo.openBills(q: collectionSale.billNo)).single;
    await repo.saveCollection(bills: [open], mode: 'partial', amount: 50, channel: 'Cash');
    var collectionError = '';
    try {
      await repo.saveCollection(bills: [open], mode: 'partial', amount: open.live, channel: 'Cash');
    } catch (e) {
      collectionError = '$e';
    }
    expect(collectionError, isNotEmpty);
    expect((await repo.collections()).where((r) => r.name == 'Stale Collection Customer'), hasLength(1));

    final returnSale = await SaleRepository().checkout(
      cart: [CartLine(p, 2)],
      customerName: 'Stale Return Customer',
      customerPhone: '01944444447',
      discount: 0,
      paidAmount: 200,
      paymentMethod: 'Cash',
      createdBy: 'qa',
      directSell: true,
      applyVat: false,
    );
    final item = (await repo.returnItems(returnSale.billNo)).single;
    await repo.saveReturn(
      billNo: returnSale.billNo,
      qtys: {item.id: 1},
      refund: 0,
      channel: 'Cash',
      goodsAction: DsMoneyRepository.goodsActions.keys.first,
    );
    var returnError = '';
    try {
      await repo.saveReturn(
        billNo: returnSale.billNo,
        qtys: {item.id: 2},
        refund: 0,
        channel: 'Cash',
        goodsAction: DsMoneyRepository.goodsActions.keys.first,
      );
    } catch (e) {
      returnError = '$e';
    }
    expect(returnError, isNotEmpty);
    expect((await repo.returns()).where((r) => r.name == 'Stale Return Customer'), hasLength(1));
  });

  Future<void> settle(WidgetTester t, {int rounds = 8}) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 120)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('DS Due Collection screen: pick bill, save, shows in history', (t) async {
    t.view.physicalSize = const Size(500, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final p = (await t.runAsync(() => ProductRepository().list(query: 'DSM-1')))!.first;
    await t.runAsync(() => SaleRepository().checkout(cart: [CartLine(p, 3)], customerName: 'Salam', customerPhone: '01933333333',
        discount: 0, paidAmount: 0, paymentMethod: 'Cash', createdBy: 'qa', directSell: true));
    print('STEP seeded');
    await t.pumpWidget(const MaterialApp(home: DsCollectionScreen()));
    await settle(t);
    print('STEP built');
    expect(find.textContaining('Salam'), findsWidgets);
    await t.tap(find.byWidgetPredicate((w) => w.key != null && '${w.key}'.contains('dsc-bill-')).first);
    await settle(t);
    print('STEP picked');
    await t.tap(find.byKey(const Key('dsc-save')));
    await settle(t, rounds: 12);
    print('STEP saved');
    expect(find.textContaining('Receipt: DSC-'), findsOneWidget);
    await t.runAsync(() async {
      final rows = await (await DatabaseHelper.instance.database).query(
        'direct_sell_collections',
        where: 'customer_name=?',
        whereArgs: ['Salam'],
      );
      expect(rows, hasLength(1));
      expect((rows.single['amount'] as num).toDouble(), greaterThan(0));
      expect(rows.single['ds_recon_period'], '');
    });
    expect(t.takeException(), isNull);
    print('OK   screen: pick bill, Save Collection, receipt shown');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump();
  });

  testWidgets('DS Return screen: pick bill, enter qty, save', (t) async {
    t.view.physicalSize = const Size(500, 2200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final p = (await t.runAsync(() => ProductRepository().list(query: 'DSM-1')))!.first;
    final sale = await t.runAsync(() => SaleRepository().checkout(cart: [CartLine(p, 2)], customerName: 'Kobir', customerPhone: '01955555555',
        discount: 0, paidAmount: 200, paymentMethod: 'Cash', createdBy: 'qa', directSell: true));
    await t.pumpWidget(const MaterialApp(home: DsReturnScreen()));
    await settle(t);
    await t.tap(find.byKey(Key('dsr-bill-${sale!.billNo}')));
    await settle(t);
    final qty = find.byWidgetPredicate((w) => w.key != null && '${w.key}'.contains('dsr-qty-'));
    await t.enterText(qty.first, '1');
    await settle(t);
    await t.tap(find.byKey(const Key('dsr-save')));
    await settle(t, rounds: 12);
    expect(find.textContaining('Return No: DSR-'), findsOneWidget);
    await t.runAsync(() async {
      final rows = await (await DatabaseHelper.instance.database).query(
        'direct_sell_returns',
        where: 'original_bill_no=?',
        whereArgs: [sale!.billNo],
      );
      expect(rows, hasLength(1));
      expect(rows.single['ds_recon_period'], '');
      expect(rows.single['goods_action'], isNotEmpty);
    });
    expect(t.takeException(), isNull);
    print('OK   screen: Return form saved a return');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump();
  });
}
