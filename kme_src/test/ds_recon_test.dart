// Reconciliation carries the whole Direct Sell picture: bills, returns,
// collections, advances, expenses -- per channel, stamped, journalled, balanced.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/billing/sale_repository.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/direct_sell/direct_sell_reconciliation_repository.dart';
import 'package:kme_pos_mobile/direct_sell/ds_money_repository.dart';
import 'package:kme_pos_mobile/inventory/product_repository.dart';
import 'package:kme_pos_mobile/purchase/grn_repository.dart';
import 'package:kme_pos_mobile/reports/report_catalog.dart';
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmerc');
  DatabaseHelper.testPath = '${tmp.path}/r.db';
  final day = DateTime.now().toIso8601String().substring(0, 10);
  final month = day.substring(0, 7);
  tearDownAll(() async => (await DatabaseHelper.instance.database).close());

  test('reconciliation with returns, collections, advance, expense, channels', () async {
    final problems = <String>[];
    void check(bool ok, String w) {
      if (!ok) problems.add(w);
      print('${ok ? "OK  " : "FAIL"} $w');
    }

    await GrnRepository().save(
      vendorName: 'V', vendorPhone: '01700000003', invoiceNo: 'R1', challanNo: '',
      lines: const [GrnCartLine(code: 'RC-1', name: 'Recon Item', qty: 50, rate: 100)],
      discount: 0, paidAmount: 5000, payMethod: 'Cash',
    );
    final p = (await ProductRepository().list(query: 'RC-1')).first;
    final ds = DsMoneyRepository();
    final rec = DirectSellReconciliationRepository();
    // bill A: 5 x price, paid part by bKash; bill B: 2 x price all due
    final a = await SaleRepository().checkout(cart: [CartLine(p, 5)], customerName: 'Asif', customerPhone: '01966666666',
        discount: 0, paidAmount: 300, paymentMethod: 'bKash', createdBy: 'qa', directSell: true);
    final b = await SaleRepository().checkout(cart: [CartLine(p, 2)], customerName: 'Babu', customerPhone: '01977777777',
        discount: 0, paidAmount: 0, paymentMethod: 'Cash', createdBy: 'qa', directSell: true);
    final price = p.price;
    // collection on B (Cash), advance (Nagad), expense (bKash), return on A (2 items, bKash)
    final open = await ds.openBills(q: b.billNo);
    await ds.saveCollection(bills: open, mode: 'partial', amount: 50, channel: 'Cash');
    await ds.saveAdvance(name: 'Cara', phone: '01988888888', amount: 400, channel: 'Nagad');
    await ds.saveExpense(category: 'Courier', amount: 30, channel: 'bKash');
    final items = await ds.returnItems(a.billNo);
    await ds.saveReturn(billNo: a.billNo, qtys: {items.first.id: 2}, refund: 0, channel: 'bKash', goodsAction: DsMoneyRepository.goodsActions.keys.first);

    final prop = (await rec.buildProposal(month))!;
    check(prop.billsCount == 2, 'proposal: 2 bills');
    check(prop.collIds.length == 1 && prop.retIds.length == 1 && prop.expIds.length == 1 && prop.advIds.length == 1, 'proposal: collection, return, expense, advance all picked up');
    check((prop.grossSales - price * 7).abs() < 0.01, 'proposal: gross = 7 items');
    check(prop.returns > 0 && prop.finalSales < prop.grossSales, 'proposal: net sales reduced by the return (${prop.finalSales})');
    check((prop.collections - 50).abs() < 0.01 && (prop.advReceived - 400).abs() < 0.01 && (prop.expenses - 30).abs() < 0.01, 'proposal: collections 50, advance 400, expense 30');
    check(prop.channels.keys.toSet().containsAll({'bKash', 'Cash', 'Nagad'}), 'proposal: channels bKash, Cash, Nagad');
    final chSum = prop.channels.values.fold<double>(0, (s, v) => s + v);
    check((chSum - prop.cashReceived).abs() < 0.01, 'proposal: channel total == total received (${prop.cashReceived})');
    check(prop.estCost > 0, 'proposal: estimated cost from item lines');

    final yearly = await rec.buildProposal(month.substring(0, 4), type: 'YEAR');
    check(yearly != null && yearly.billsCount == 2, 'yearly proposal sees the same activity');

    await rec.post(proposal: prop, actualCost: prop.estCost, adjExpense: 0, adjDiscount: 0, cashReceived: 0,
        notes: 'rc', createdBy: 'qa', channels: Map.of(prop.channels));
    final db = await DatabaseHelper.instance.database;
    var duplicateError = '';
    try {
      await rec.post(proposal: prop, actualCost: prop.estCost, adjExpense: 0, adjDiscount: 0, cashReceived: 0,
          notes: 'duplicate', createdBy: 'qa', channels: Map.of(prop.channels));
    } catch (e) {
      duplicateError = '$e';
    }
    check(duplicateError.isNotEmpty, 'post: stale/duplicate proposal is refused');
    check((await db.query('direct_sell_reconciliations')).length == 1, 'post: duplicate attempt writes no second reconciliation');
    Future<int> unstamped(String t) async => Sqflite.firstIntValue(await db.rawQuery("SELECT COUNT(*) FROM $t WHERE COALESCE(ds_recon_period,'')=''"))!;
    check(await unstamped('direct_sell_collections') == 0 && await unstamped('direct_sell_returns') == 0 &&
        await unstamped('direct_sell_expenses') == 0 && await unstamped('direct_sell_advances') == 0, 'post: collection/return/expense/advance all stamped');
    check(await rec.buildProposal(month) == null, 'post: nothing left to reconcile');
    final rows = await rec.listPosted();
    check(rows.length == 1 && (rows.first.cashReceived - prop.cashReceived).abs() < 0.01, 'post: cash received == channel total');
    final ch = await db.rawQuery("SELECT channel_json j FROM direct_sell_reconciliations");
    check('${ch.first['j']}'.contains('bKash') && '${ch.first['j']}'.contains('Nagad'), 'post: channel_json holds the per-channel receipts');
    final g = await db.rawQuery("SELECT COALESCE(SUM(debit),0) d, COALESCE(SUM(credit),0) c FROM kme_gl_line");
    check(((g.first['d'] as num) - (g.first['c'] as num)).abs() < 0.01, 'GL: debit == credit after posting');
    final j = await db.rawQuery("SELECT COUNT(*) c FROM kme_gl_journal WHERE src_type='DSRECON'");
    check(j.first['c'] == 1, 'GL: one DSRECON journal');
    final w = {for (final r in (await reportCatalog.firstWhere((d) => d.id == 'ds_channel').run!(db, '2000-01-01', day)).rows) r[0]: r};
    check(w.isNotEmpty, 'channel watch still reads posted activity');
    // second delete must now be refused (posted)
    var err = '';
    final h = await ds.collections();
    try { await ds.deleteCollection(h.first.id); } catch (e) { err = '$e'; }
    check(err.isNotEmpty, 'posted collection cannot be deleted');
    expect(problems, isEmpty, reason: problems.join('; '));
  });

  test('a completely empty proposal is refused without a posting', () async {
    final db = await DatabaseHelper.instance.database;
    final before = await db.query('direct_sell_reconciliations');
    const empty = DsReconProposal(
      periodKey: '2000-01',
      billsCount: 0,
      finalSales: 0,
      dueOutstanding: 0,
      billIds: const [],
    );
    var error = '';
    try {
      await DirectSellReconciliationRepository().post(
        proposal: empty,
        actualCost: 0,
        adjExpense: 0,
        adjDiscount: 0,
        cashReceived: 0,
        notes: 'empty',
        createdBy: 'qa',
      );
    } catch (e) {
      error = '$e';
    }
    expect(error, isNotEmpty);
    expect(await db.query('direct_sell_reconciliations'), hasLength(before.length));
  });
}
