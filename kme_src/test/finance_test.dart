// Real entries: sale on credit, due collection WITH discount, sales return,
// expense, VAT payment to NBR, then the reports and the GL read them back.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/accounting/gl_repository.dart';
import 'package:kme_pos_mobile/billing/return_repository.dart';
import 'package:kme_pos_mobile/billing/sale_repository.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/due/due_repository.dart';
import 'package:kme_pos_mobile/expense/expense_repository.dart';
import 'package:kme_pos_mobile/inventory/product_repository.dart';
import 'package:kme_pos_mobile/purchase/grn_repository.dart';
import 'package:kme_pos_mobile/reports/report_catalog.dart';
import 'package:kme_pos_mobile/vat/vat_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmefin');
  DatabaseHelper.testPath = '${tmp.path}/f.db';
  final day = DateTime.now().toIso8601String().substring(0, 10);
  tearDownAll(() async => (await DatabaseHelper.instance.database).close());

  Future<List<List<String>>> rep(String id) async {
    final db = await DatabaseHelper.instance.database;
    return (await reportCatalog.firstWhere((d) => d.id == id).run!(db, '2000-01-01', '2999-12-31')).rows;
  }

  test('finance: due discount, return, expense, VAT payment, reports and GL', () async {
    final problems = <String>[];
    void check(bool ok, String w) {
      if (!ok) problems.add(w);
      print('${ok ? "OK  " : "FAIL"} $w');
    }

    await GrnRepository().save(
      vendorName: 'FV', vendorPhone: '01700000008', invoiceNo: 'F1', challanNo: '',
      lines: const [GrnCartLine(code: 'FIN-1', name: 'Fin Item', qty: 10, rate: 100)],
      discount: 0, paidAmount: 1000, payMethod: 'Cash',
    );
    final hit = (await ProductRepository().list(query: 'FIN-1')).first;
    final sale = await SaleRepository().checkout(
      cart: [CartLine(hit, 4)], customerName: 'Fin Client', customerPhone: '01922222222',
      discount: 0, paidAmount: 100, paymentMethod: 'Cash', createdBy: 'qa');
    check(sale.due > 100, 'sale: credit sale left a due of ${sale.due}');

    final dueRepo = DueRepository();
    final before = (await dueRepo.listWithDue()).firstWhere((p) => p.partyPhone == '01922222222').liveDue;
    await dueRepo.collect(customerName: 'Fin Client', customerPhone: '01922222222', amount: 150, paymentMethod: 'bKash', dueDiscount: 20, notes: 'part');
    final after = (await dueRepo.listWithDue()).firstWhere((p) => p.partyPhone == '01922222222').liveDue;
    check((before - after - 170).abs() < 0.01, 'due: 150 paid + 20 discount cleared 170 ($before -> $after)');
    final dc = await rep('due_collections');
    check(dc.length == 1 && dc.first.join('|').contains('20.00') && dc.first.join('|').contains('bKash'), 'report: Due Collection (with Discount) shows 150 / 20 / bKash');

    final ret = ReturnRepository();
    final inv = await ret.findInvoice(sale.billNo);
    check(inv != null && inv.lines.isNotEmpty, 'return: invoice found');
    final rno = await ret.processReturn(originalBillNo: sale.billNo, lines: [ReturnLineRequest(inv!.lines.first.productId, 1)], refundMode: 'Cash Refund');
    check(rno.isNotEmpty, 'return: processed $rno');
    check((await ProductRepository().list(query: 'FIN-1')).first.stock == 7, 'return: stock 10 - 4 + 1 = 7');
    final sr = await rep('sales_returns');
    check(sr.length == 1 && sr.first.join('|').contains(sale.billNo), 'report: Sales Return lists the return against the bill');

    await ExpenseRepository().add(category: 'Rent', amount: 70, paymentMethod: 'Cash', payee: 'Landlord', description: 'f');
    check((await rep('exp_register')).any((r) => r.join('|').contains('Landlord')), 'expense: shown in the Expense report');

    final vat = VatRepository();
    final e1 = await vat.pay(amount: 40, method: 'Cash', whenYmd: day, period: '2026-12', challanNo: 'CH-1', note: 'q');
    check(e1 == null, 'vat: payment saved');
    check(await vat.pay(amount: 10, method: 'Cash', whenYmd: day, challanNo: 'CH-1') != null, 'vat: duplicate challan refused');
    check(await vat.pay(amount: 10, method: 'Cash', whenYmd: '2999-01-01') != null, 'vat: future date refused');
    check(await vat.pay(amount: 0, method: 'Cash', whenYmd: day) != null, 'vat: zero amount refused');
    check((await vat.totalPaid() - 40).abs() < 0.01, 'vat: total paid 40');

    final tl = await rep('txn_ledger');
    final types = tl.map((r) => r[1]).toSet();
    check(types.containsAll({'SALE', 'DUE_COLLECTION', 'SALES_RETURN'}), 'ledger: SALE, DUE_COLLECTION and SALES_RETURN entries written ($types)');
    check(tl.any((r) => r[1] == 'DUE_COLLECTION' && r[8].contains('20.00')), 'ledger: due collection keeps the 20 discount');

    final tb = await GlRepository().trialBalance();
    final dr = tb.fold<double>(0, (a, r) => a + r.debit), cr = tb.fold<double>(0, (a, r) => a + r.credit);
    check((dr - cr).abs() < 0.01, 'GL: trial balance debit == credit ($dr)');
    check((await GlRepository().balance('5210')) >= 19.99, 'GL: discount allowed 5210 has 20');
    expect(problems, isEmpty, reason: problems.join('; '));
  });
}
