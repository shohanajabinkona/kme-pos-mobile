import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/billing/sale_repository.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/inventory/product_repository.dart';
import 'package:kme_pos_mobile/purchase/grn_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kme-store-credit-isolation');
  DatabaseHelper.testPath = '${tmp.path}/store-credit.db';

  tearDownAll(() async => (await DatabaseHelper.instance.database).close());

  test('store credit is issued and redeemed without leaking into Direct Sell', () async {
    await GrnRepository().save(
      vendorName: 'Store Credit Vendor',
      vendorPhone: '01700000000',
      invoiceNo: 'SC-ISOLATION-1',
      challanNo: '',
      lines: [GrnCartLine(code: 'SC-ITEM-1', name: 'Store Credit Item', qty: 20, rate: 100)],
      discount: 0,
      paidAmount: 0,
      payMethod: 'Due',
    );
    final product = (await ProductRepository().list(query: 'SC-ITEM-1')).single;
    final sales = SaleRepository();
    final db = await DatabaseHelper.instance.database;
    final phone = '01911111119';
    final total = product.price;

    final first = await sales.checkout(
      cart: [CartLine(product, 1)],
      customerName: 'Store Credit Customer',
      customerPhone: phone,
      discount: 0,
      paidAmount: total + 30,
      paymentMethod: 'Cash',
      createdBy: 'qa',
      applyVat: false,
      tenderedAmount: total + 30,
    );
    expect(first.advanceCreated, 30);
    final issued = await db.query('store_credits', where: 'original_bill_no=?', whereArgs: [first.billNo]);
    expect(issued, hasLength(1));
    expect(issued.single['status'], 'Open');
    expect((issued.single['balance'] as num).toDouble(), 30);

    final second = await sales.checkout(
      cart: [CartLine(product, 1)],
      customerName: 'Store Credit Customer',
      customerPhone: phone,
      discount: 0,
      paidAmount: total - 30,
      paymentMethod: 'Cash',
      createdBy: 'qa',
      applyVat: false,
      storeCreditRequested: 30,
    );
    expect(second.storeCreditUsed, 30);
    expect(second.due, 0);
    final secondRow = await db.query('sales', where: 'bill_no=?', whereArgs: [second.billNo]);
    expect(secondRow.single['payment_method'], contains('StoreCredit'));
    final redeemed = await db.query('store_credits', where: 'id=?', whereArgs: [issued.single['id']]);
    expect(redeemed.single['status'], 'Used');
    expect((redeemed.single['balance'] as num).toDouble(), 0);

    final journalsBefore = (await db.rawQuery('SELECT COUNT(*) c FROM kme_gl_journal')).first['c'] as int;
    final stockBefore = (await db.query('products', where: 'code=?', whereArgs: [product.code])).single['stock'] as num;
    var directSellCreditError = '';
    try {
      await sales.checkout(
        cart: [CartLine(product, 1)],
        customerName: 'Direct Sell Credit Customer',
        customerPhone: '01911111120',
        discount: 0,
        paidAmount: total,
        paymentMethod: 'Cash',
        createdBy: 'qa',
        applyVat: false,
        directSell: true,
        storeCreditRequested: 1,
      );
    } catch (e) {
      directSellCreditError = '$e';
    }
    expect(directSellCreditError, isNotEmpty);

    final directSell = await sales.checkout(
      cart: [CartLine(product, 1)],
      customerName: 'Direct Sell Overpay Customer',
      customerPhone: '01911111121',
      discount: 0,
      paidAmount: total + 25,
      paymentMethod: 'Cash',
      createdBy: 'qa',
      applyVat: false,
      directSell: true,
      tenderedAmount: total + 25,
    );
    expect(directSell.advanceCreated, 0);
    expect(directSell.paid, total);
    expect(directSell.change, 25);
    final directSellRow = (await db.query('sales', where: 'bill_no=?', whereArgs: [directSell.billNo])).single;
    expect(directSellRow['paid_amount'], total);
    expect(directSellRow['tendered_amount'], total + 25);
    expect(directSellRow['change_amount'], 25);
    expect(await db.query('store_credits', where: 'original_bill_no=?', whereArgs: [directSell.billNo]), isEmpty);
    expect((await db.rawQuery('SELECT COUNT(*) c FROM kme_gl_journal')).first['c'] as int, journalsBefore);
    expect((await db.query('products', where: 'code=?', whereArgs: [product.code])).single['stock'] as num, stockBefore);

    var phoneLessError = '';
    try {
      await sales.checkout(
        cart: [CartLine(product, 1)],
        customerName: 'Named Customer Without Phone',
        customerPhone: '',
        discount: 0,
        paidAmount: total + 10,
        paymentMethod: 'Cash',
        createdBy: 'qa',
        applyVat: false,
      );
    } catch (e) {
      phoneLessError = '$e';
    }
    expect(phoneLessError, isNotEmpty);
    expect(await db.query('sales', where: 'customer_name=?', whereArgs: ['Named Customer Without Phone']), isEmpty);
  });
}
