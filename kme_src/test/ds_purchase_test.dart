// Vendor payments are GRN-wise (grn_payments), and the DS reconciliation
// carries the purchase side: sold item => DS_RECON GRN (no stock), vendor
// payable, return effects (vendor credit / back to stock / damaged).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/billing/sale_repository.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/direct_sell/direct_sell_reconciliation_repository.dart';
import 'package:kme_pos_mobile/direct_sell/ds_money_repository.dart';
import 'package:kme_pos_mobile/inventory/product_repository.dart';
import 'package:kme_pos_mobile/purchase/grn_payment_repository.dart';
import 'package:kme_pos_mobile/purchase/grn_repository.dart';
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmedp');
  DatabaseHelper.testPath = '${tmp.path}/p.db';
  final day = DateTime.now().toIso8601String().substring(0, 10);
  final month = day.substring(0, 7);
  tearDownAll(() async => (await DatabaseHelper.instance.database).close());

  test('GRN payments + DS purchase panel + return effects', () async {
    final problems = <String>[];
    void check(bool ok, String w) {
      if (!ok) problems.add(w);
      print('${ok ? "OK  " : "FAIL"} $w');
    }

    final db = await DatabaseHelper.instance.database;
    Future<double> one(String sql, [List<Object?> a = const []]) async => ((await db.rawQuery(sql, a)).first.values.first as num?)?.toDouble() ?? 0;
    Future<void> glBalanced(String w) async {
      final g = (await db.rawQuery('SELECT COALESCE(SUM(debit),0) d, COALESCE(SUM(credit),0) c FROM kme_gl_line')).first;
      check(((g['d'] as num) - (g['c'] as num)).abs() < 0.01, 'GL balanced $w');
    }

    // ---- 1. initial payment at GRN writes grn_payments
    final g1 = await GrnRepository().save(
      vendorName: 'Alpha', vendorPhone: '', invoiceNo: 'A1', challanNo: '',
      lines: const [GrnCartLine(code: 'DP-1', name: 'DP Item', qty: 20, rate: 100)],
      discount: 0, paidAmount: 500, payMethod: 'bKash',
    );
    var pays = await db.rawQuery('SELECT * FROM grn_payments WHERE grn_no=?', [g1.grnNo]);
    check(pays.length == 1 && (pays.first['amount'] as num) == 500 && pays.first['method'] == 'bKash', 'GRN paid amount wrote one grn_payments row (bKash 500)');
    var h = (await db.rawQuery('SELECT paid_amount p, due_amount d, status s FROM grn_header WHERE grn_no=?', [g1.grnNo])).first;
    check((h['p'] as num) == 500 && (h['d'] as num) == 1500 && h['s'] == 'Partial', 'header paid 500 due 1500 Partial');
    check(await one("SELECT COUNT(*) FROM kme_gl_journal WHERE src_type='GRNPAY'") == 1, 'GRNPAY journal posted');
    await glBalanced('after GRN with payment');
    final g2 = await GrnRepository().save(
      vendorName: 'Alpha', vendorPhone: '', invoiceNo: 'A2', challanNo: '',
      lines: const [GrnCartLine(code: 'DP-1', name: 'DP Item', qty: 10, rate: 100)],
      discount: 0, paidAmount: 0, payMethod: 'Due',
    );
    check(await one('SELECT COUNT(*) FROM grn_payments WHERE grn_no=?', [g2.grnNo]) == 0, 'Due GRN wrote no payment row');

    // ---- 2. vendor payment is GRN-wise FIFO
    final pr = GrnPaymentRepository();
    final due = await pr.dueGrns(vendor: 'Alpha');
    check(due.length == 2 && (due.first.due - 1500).abs() < 0.01, 'two due GRNs listed, oldest first');
    var err = '';
    try { await pr.payFifo(grnNos: [g1.grnNo, g2.grnNo], amount: 99999); } catch (e) { err = '$e'; }
    check(err.contains('বেশি'), 'over-payment refused');
    err = '';
    try { await pr.payFifo(grnNos: [g1.grnNo], amount: 10, date: '31/12/2026'); } catch (e) { err = '$e'; }
    check(err.contains('YYYY-MM-DD'), 'bad date refused');
    err = '';
    try { await pr.payFifo(grnNos: [g1.grnNo], amount: 10, date: '2099-01-01'); } catch (e) { err = '$e'; }
    check(err.contains('ভবিষ্যতের'), 'future date refused');
    check(await one('SELECT COUNT(*) FROM grn_payments') == 1, 'refusals saved nothing');
    final vdBefore = await one("SELECT due_payable FROM vendors WHERE name='Alpha'");
    final al = await pr.payFifo(grnNos: [g2.grnNo, g1.grnNo], amount: 1800, method: 'Cash');
    check(al.length == 2 && al.first.grnNo == g1.grnNo && (al.first.amount - 1500).abs() < 0.01 && (al.last.amount - 300).abs() < 0.01, 'FIFO: 1500 to the older GRN, 300 to the next');
    h = (await db.rawQuery('SELECT paid_amount p, due_amount d, status s FROM grn_header WHERE grn_no=?', [g1.grnNo])).first;
    check((h['d'] as num) == 0 && h['s'] == 'Paid', 'older GRN now Paid');
    final h2 = (await db.rawQuery('SELECT paid_amount p, due_amount d, status s FROM grn_header WHERE grn_no=?', [g2.grnNo])).first;
    check((h2['p'] as num) == 300 && (h2['d'] as num) == 700 && h2['s'] == 'Partial', 'second GRN Partial 300/700');
    final vdAfter = await one("SELECT due_payable FROM vendors WHERE name='Alpha'");
    check((vdBefore - vdAfter - 1800).abs() < 0.01, 'vendor payable down by 1800');
    check(await one("SELECT COUNT(*) FROM transaction_ledger WHERE entry_type='GRN_PAYMENT'") == 2, 'two GRN_PAYMENT ledger rows');
    check(await one("SELECT COUNT(*) FROM kme_gl_journal WHERE src_type='GRNPAY'") == 3, 'GRNPAY journals: 1 at GRN + 2 payments');
    await glBalanced('after FIFO payment');

    // ---- 3. DS purchase panel
    final p = (await ProductRepository().list(query: 'DP-1')).first;
    final stock0 = await one("SELECT stock FROM products WHERE code='DP-1'");
    final ds = DsMoneyRepository();
    final rec = DirectSellReconciliationRepository();
    final a = await SaleRepository().checkout(cart: [CartLine(p, 5)], customerName: 'Asif', customerPhone: '01966666666',
        discount: 0, paidAmount: 0, paymentMethod: 'Cash', createdBy: 'qa', directSell: true);
    final items = await ds.returnItems(a.billNo);
    await ds.saveReturn(billNo: a.billNo, qtys: {items.first.id: 1}, refund: 0, channel: 'Cash', goodsAction: DsMoneyRepository.goodsActions.keys.elementAt(0));
    final prop = (await rec.buildProposal(month))!;
    final rows = await rec.purchaseRows(prop);
    check(rows.length == 1 && rows.first.code == 'DP-1' && (rows.first.qty - 4).abs() < 0.001, 'panel: sold 5 minus 1 returned = 4 to buy');
    check(rows.first.vendor == 'Alpha' && (rows.first.rate - 100).abs() < 0.01, 'panel prefilled from the last GRN (Alpha, 100)');
    rows.first.vendor = '';
    check(DirectSellReconciliationRepository.validatePurchases(rows) != null, 'blank vendor is refused');
    rows.first.vendor = 'DSV';
    rows.first.rate = 80;
    rows.first.warrantyMonths = 6;
    rows.first.paid = 400;
    check(DirectSellReconciliationRepository.validatePurchases(rows) != null, 'paid 400 > bill 320 refused');
    rows.first.paid = 100;
    rows.first.method = 'Cash';
    check(DirectSellReconciliationRepository.validatePurchases(rows) == null, 'valid purchase row passes');

    // A return created after the proposal was built is not part of that
    // snapshot. It must not silently reduce this proposal's purchase qty.
    final laterItems = await ds.returnItems(a.billNo);
    await ds.saveReturn(billNo: a.billNo, qtys: {laterItems.first.id: 1}, refund: 0, channel: 'Cash', goodsAction: DsMoneyRepository.goodsActions.keys.elementAt(0));
    final snapshotRows = await rec.purchaseRows(prop);
    check(snapshotRows.length == 1 && (snapshotRows.first.qty - 4).abs() < 0.001, 'panel: later return does not alter an existing proposal snapshot');
    final laterReturn = (await ds.returns()).firstWhere((r) => r.bill == a.billNo && !prop.retIds.contains(r.id));
    await ds.deleteReturn(laterReturn.id);

    err = '';
    try {
      final bad = [DsPurchaseRow(code: 'DP-1', name: 'x', qty: 4, vendor: '', rate: 0)];
      await rec.post(proposal: prop, actualCost: 0, adjExpense: 0, adjDiscount: 0, cashReceived: 0, notes: '', createdBy: 'qa', channels: Map.of(prop.channels), purchases: bad);
    } catch (e) { err = '$e'; }
    check(err.isNotEmpty && await one('SELECT COUNT(*) FROM direct_sell_reconciliations') == 0, 'post with a missing vendor is refused and nothing posted');

    final dueBefore = await one("SELECT COALESCE(SUM(due_payable),0) FROM vendors WHERE name='DSV'");
    await rec.post(proposal: prop, actualCost: 320, adjExpense: 0, adjDiscount: 0, cashReceived: 0, notes: 'p1', createdBy: 'qa', channels: Map.of(prop.channels), purchases: rows);
    final dg = (await db.rawQuery("SELECT * FROM grn_header WHERE source='DS_RECON'")).first;
    check((dg['total'] as num) == 320 && (dg['paid_amount'] as num) == 100 && (dg['due_amount'] as num) == 220 && dg['vendor_name'] == 'DSV', 'DS_RECON GRN: DSV total 320 paid 100 due 220');
    check((dg['ds_recon_id'] as num) > 0, 'GRN carries ds_recon_id');
    check(await one("SELECT qty_remaining FROM product_batches WHERE grn_no=?", [dg['grn_no']]) == 0, 'DS_RECON batch qty_remaining = 0');
    check((await one("SELECT stock FROM products WHERE code='DP-1'") - stock0).abs() < 0.001, 'main stock unchanged by the DS purchase');
    check((await one("SELECT COALESCE(SUM(due_payable),0) FROM vendors WHERE name='DSV'") - dueBefore - 220).abs() < 0.01, 'vendor DSV payable +220');
    check(await one("SELECT COUNT(*) FROM grn_payments WHERE grn_no=? AND method='Cash' AND amount=100", [dg['grn_no']]) == 1, 'paid 100 Cash recorded in grn_payments');
    check(await one("SELECT COUNT(*) FROM kme_warranty WHERE grn_no=? AND months=6", [dg['grn_no']]) == 1, 'vendor warranty 6 months recorded');
    final pj = (await db.rawQuery('SELECT purchase_json j FROM direct_sell_reconciliations')).first['j'] as String;
    check(pj.contains(dg['grn_no'] as String) && pj.contains('DSV'), 'purchase_json lists the GRN');
    check(await one("SELECT COALESCE(SUM(debit),0) FROM kme_gl_line l JOIN kme_gl_journal j ON j.id=l.journal_id WHERE j.src_type='GRN' AND j.src_no=? AND l.account_code='5110'", [dg['grn_no']]) == 320, 'GL: DS purchase debited to 5110 (direct-sell cost), not inventory');
    await glBalanced('after DS recon with purchases');

    // ---- 4. return effects in a later period
    final it2 = await ds.returnItems(a.billNo);
    check((it2.first.avail - 4).abs() < 0.001, 'bill has 4 left to return');
    await ds.saveReturn(billNo: a.billNo, qtys: {it2.first.id: 2}, refund: 0, channel: 'Cash', goodsAction: DsMoneyRepository.goodsActions.keys.elementAt(0));
    await ds.saveReturn(billNo: a.billNo, qtys: {it2.first.id: 1}, refund: 0, channel: 'Cash', goodsAction: DsMoneyRepository.goodsActions.keys.elementAt(1));
    await ds.saveReturn(billNo: a.billNo, qtys: {it2.first.id: 1}, refund: 0, channel: 'Cash', goodsAction: DsMoneyRepository.goodsActions.keys.elementAt(2));
    final prop2 = (await rec.buildProposal(month))!;
    check(prop2.billsCount == 0 && prop2.retIds.length == 3, 'second period: 3 returns, no bills');
    final stockBefore = await one("SELECT stock FROM products WHERE code='DP-1'");
    final dsvBefore = await one("SELECT due_payable FROM vendors WHERE name='DSV'");
    await rec.post(proposal: prop2, actualCost: 0, adjExpense: 0, adjDiscount: 0, cashReceived: 0, notes: 'p2', createdBy: 'qa', channels: Map.of(prop2.channels));
    check((await one("SELECT stock FROM products WHERE code='DP-1'") - stockBefore - 1).abs() < 0.001, 'STOCK return: +1 back to main stock');
    check(await one("SELECT COUNT(*) FROM product_batches WHERE note LIKE 'Direct Sell return%'") == 1, 'STOCK return made its own batch');
    check(await one("SELECT COUNT(*) FROM grn_payments WHERE reference='RETURN-CREDIT' AND method='Due' AND amount=160") == 1, 'VENDOR return: credit 160 (2 x 80) against the DS GRN, method Due');
    check((await one("SELECT due_amount FROM grn_header WHERE grn_no=?", [dg['grn_no']]) - 60).abs() < 0.01, 'DS GRN due 220 -> 60');
    check((dsvBefore - await one("SELECT due_payable FROM vendors WHERE name='DSV'") - 160).abs() < 0.01, 'vendor DSV payable down 160');
    final eff = (await db.rawQuery('SELECT * FROM kme_ds_return_effects')).first;
    check((eff['stock_value'] as num) == 80 && (eff['credit_applied'] as num) == 160 && (eff['credit_excess'] as num) == 0, 'return effects row: stock 80, credit 160, excess 0');
    check(await one('SELECT COUNT(*) FROM kme_vendor_credits') == 0, 'no vendor-credit excess (not over-paid)');
    await glBalanced('after return effects');
    expect(problems, isEmpty, reason: problems.join('; '));
  });
}
