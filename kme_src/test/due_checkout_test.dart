import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/accounting/gl_repository.dart';
import 'package:kme_pos_mobile/billing/sale_repository.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/due/due_repository.dart';
import 'package:kme_pos_mobile/inventory/product_repository.dart';
import 'package:kme_pos_mobile/purchase/grn_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmeduecheckout');
  DatabaseHelper.testPath = '${tmp.path}/due.db';

  tearDownAll(() async => (await DatabaseHelper.instance.database).close());

  test('invoice due loading, FIFO collection, checkout receipt and excess credit', () async {
    const phone = '01900000001';
    const name = 'Due Checkout Client';
    await GrnRepository().save(
      vendorName: 'Due Checkout Vendor',
      vendorPhone: '01700000001',
      invoiceNo: 'DUE-CHECK-INV',
      challanNo: '',
      lines: const [
        GrnCartLine(code: 'DUE-CHECK-1', name: 'Due Checkout Item', qty: 30, rate: 100),
      ],
      discount: 0,
      paidAmount: 0,
      payMethod: 'Due',
    );
    final product = (await ProductRepository().list(query: 'DUE-CHECK-1')).first;
    final sales = SaleRepository();
    final dueRepository = DueRepository();

    final oldSale = await sales.checkout(
      cart: [CartLine(product, 1)],
      customerName: name,
      customerPhone: phone,
      discount: 0,
      paidAmount: 0,
      paymentMethod: 'Cash',
      createdBy: 'qa',
    );
    expect(oldSale.due, 100);

    var openRows = await dueRepository.openInvoices(phone: phone, name: name);
    expect(openRows.single.billNo, oldSale.billNo);
    expect(openRows.single.liveDue, 100);

    await dueRepository.collect(
      customerName: name,
      customerPhone: phone,
      amount: 40,
      paymentMethod: 'Cash',
      notes: 'FIFO regression',
    );
    openRows = await dueRepository.openInvoices(phone: phone, name: name);
    expect(openRows.single.liveDue, 60);
    final collection = (await (await DatabaseHelper.instance.database).query(
      'customer_due_collections',
      where: 'notes=?',
      whereArgs: ['FIFO regression'],
    )).single;
    expect(jsonDecode(collection['allocated_json'] as String), [
      {'bill_no': oldSale.billNo, 'applied': 40},
    ]);

    final settledSale = await sales.checkout(
      cart: [CartLine(product, 1)],
      customerName: name,
      customerPhone: phone,
      discount: 0,
      paidAmount: 160,
      paymentMethod: 'Cash',
      createdBy: 'qa',
      selectedDues: [DueAllocationRequest(oldSale.billNo, 60)],
      tenderedAmount: 170,
    );
    expect(settledSale.paid, 100);
    expect(settledSale.due, 0);
    expect(settledSale.dueSettled, 60);
    expect(settledSale.change, 10);
    expect(settledSale.advanceCreated, 0);
    expect(settledSale.dueReceiptNo, isNotEmpty);

    final db = await DatabaseHelper.instance.database;
    openRows = await dueRepository.openInvoices(phone: phone, name: name);
    expect(openRows.any((r) => r.billNo == oldSale.billNo), isFalse);
    final oldRow = (await db.query('sales', where: 'bill_no=?', whereArgs: [oldSale.billNo])).single;
    final newRow = (await db.query('sales', where: 'bill_no=?', whereArgs: [settledSale.billNo])).single;
    expect(oldRow['due_amount'], 100);
    expect(newRow['paid_amount'], 100);
    expect(newRow['due_amount'], 0);
    expect(newRow['tendered_amount'], 170);
    expect(newRow['change_amount'], 10);
    final checkoutCollection = (await db.query(
      'customer_due_collections',
      where: 'receipt_no=?',
      whereArgs: [settledSale.dueReceiptNo],
    )).single;
    expect(checkoutCollection['amount_paid'], 60);
    expect(jsonDecode(checkoutCollection['allocated_json'] as String), [
      {'bill_no': oldSale.billNo, 'applied': 60},
    ]);
    final dueLedger = (await db.query(
      'transaction_ledger',
      where: 'ref_no=?',
      whereArgs: [settledSale.dueReceiptNo],
    )).single;
    expect(dueLedger['entry_type'], 'DUE_COLLECTION');
    expect(dueLedger['credit'], 60);

    final excessSale = await sales.checkout(
      cart: [CartLine(product, 1)],
      customerName: name,
      customerPhone: phone,
      discount: 0,
      paidAmount: 130,
      paymentMethod: 'Cash',
      createdBy: 'qa',
      tenderedAmount: 140,
    );
    expect(excessSale.paid, 100);
    expect(excessSale.due, 0);
    expect(excessSale.advanceCreated, 30);
    expect(excessSale.change, 10);
    final advance = (await db.query(
      'store_credits',
      where: 'original_bill_no=?',
      whereArgs: [excessSale.billNo],
    )).single;
    expect(advance['balance'], 30);
    expect(advance['status'], 'Open');

    final trial = await GlRepository().trialBalance();
    final debit = trial.fold<double>(0, (sum, row) => sum + row.debit);
    final credit = trial.fold<double>(0, (sum, row) => sum + row.credit);
    expect((debit - credit).abs(), lessThan(0.02));
  });
}
