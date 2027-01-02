import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/reports/report_catalog.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmefin');
  DatabaseHelper.testPath = '${tmp.path}/finance.db';

  tearDownAll(() async {
    final db = await DatabaseHelper.instance.database;
    await db.close();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('v7.68 daily income, item profit, and P&L formulas', () async {
    final db = await DatabaseHelper.instance.database;
    Future<int> put(String table, Map<String, Object?> row) => db.insert(table, row);

    await put('products', {
      'code': 'P-LEG', 'name': 'Parity item', 'price': 200,
      'purchase_price': 40, 'stock': 10,
    });
    await put('products', {
      'code': 'P-SVC', 'name': 'Service part', 'price': 50,
      'purchase_price': 25, 'stock': 10,
    });

    // A detail-backed sale with a split tender and VAT included in its total.
    final detailSale = await put('sales', {
      'bill_no': 'B-DET', 'date': '2026-01-15 10:00:00',
      'items_count': 1, 'details': 'Parity item', 'subtotal': 120,
      'discount': 20, 'total': 100, 'paid_amount': 60, 'due_amount': 40,
      'payment_method': 'Cash (40) + bKash (20)', 'vat_amount': 10,
      'items_data': '[]', 'status': 'Completed', 'sale_mode': 'STOCK_SELL',
    });
    await put('sales_details', {
      'sale_id': detailSale, 'bill_no': 'B-DET', 'product_id': 'P-LEG',
      'name': 'Parity item', 'qty': 2, 'unit_price': 50,
      'cost_price': 40, 'line_total': 100,
    });

    // No sales_details row: this is the legacy JSON fallback case.
    await put('sales', {
      'bill_no': 'B-LEG', 'date': '2026-01-15 11:00:00',
      'items_count': 1, 'details': 'Legacy Parity item', 'subtotal': 200,
      'discount': 50, 'total': 150, 'paid_amount': 150, 'due_amount': 0,
      'payment_method': 'Card', 'vat_amount': 0,
      'items_data': jsonEncode([
        {'code': 'P-LEG', 'name': 'Parity item', 'qty': 1, 'price': 200},
      ]),
      'status': 'Completed', 'sale_mode': 'STOCK_SELL',
    });

    // A Direct Sell bill stays out of stock-sale reports until reconciliation;
    // this one is stamped to the posted period used by the P&L fixture.
    await put('sales', {
      'bill_no': 'B-DS', 'date': '2026-01-10 10:00:00',
      'items_count': 1, 'details': 'Direct Sell', 'subtotal': 500,
      'discount': 0, 'total': 500, 'paid_amount': 500, 'due_amount': 0,
      'payment_method': 'Cash', 'vat_amount': 50, 'items_data': '[]',
      'status': 'Completed', 'sale_mode': 'DIRECT_SELL',
      'ds_recon_period': '2026-01',
    });

    final returnId = await put('sales_returns', {
      'return_no': 'R-1', 'date': '2026-01-16 10:00:00',
      'original_bill_no': 'B-DET', 'customer_name': 'Parity Customer',
      'subtotal': 50, 'refund_amount': 20, 'refund_mode': 'Cash Refund',
      'adjust_due_amount': 0, 'store_credit_amount': 0,
    });
    await put('sales_return_items', {
      'return_id': returnId, 'return_no': 'R-1', 'product_id': 'P-LEG',
      'name': 'Parity item', 'qty': 1, 'unit_price': 50, 'line_total': 50,
      'cost_total': null,
    });

    await put('customer_due_collections', {
      'receipt_no': 'DUE-1', 'date': '2026-01-17 10:00:00',
      'customer_name': 'Parity Customer', 'customer_phone': '01700000000',
      'amount_paid': 80, 'payment_method': 'Cash', 'due_discount': 10,
      'allocated_json': '[]',
    });

    final delivered = await put('service_tickets', {
      'ticket_no': 'T-DEL', 'date': '2026-01-18 10:00:00',
      'client_name': 'Service Customer', 'status': 'Delivered',
      'delivery_date': '2026-01-19 10:00:00', 'final_amount': 300,
      'paid_amount': 120, 'due_amount': 180,
    });
    await put('service_parts', {
      'ticket_id': delivered, 'date': '2026-01-19 10:00:00',
      'code': 'P-SVC', 'name': 'Service part', 'qty': 2,
      'rate': 100, 'total': 200, 'cost_total': 30,
    });
    final cancelled = await put('service_tickets', {
      'ticket_no': 'T-CANCEL', 'date': '2026-01-20 10:00:00',
      'client_name': 'Cancelled Customer', 'status': 'Cancelled',
      'final_amount': 0, 'paid_amount': 0,
    });
    await put('service_parts', {
      'ticket_id': cancelled, 'date': '2026-01-20 10:00:00',
      'code': 'P-SVC', 'name': 'Service part', 'qty': 1,
      'rate': 50, 'total': 50, 'cost_total': 12,
    });

    final rent = await put('expenses', {
      'date': '2026-01-21 10:00:00', 'category': 'Rent', 'amount': 70,
      'paid_amount': 70, 'payment_method': 'Cash', 'voucher_no': 'EXP-RENT',
    });
    await put('expenses', {
      'date': '2026-01-21 11:00:00', 'category': 'Utilities', 'amount': 30,
      'paid_amount': 30, 'payment_method': 'Cash', 'voucher_no': 'EXP-UTIL',
    });
    await put('kme_doc_vat', {'kind': 'EXP', 'doc_id': rent, 'amount': 7});
    await put('kme_income', {
      'date': '2026-01-22', 'kind': 'AMC', 'ref': 'AMC-1',
      'party': 'AMC Customer', 'amount': 60, 'method': 'Cash',
    });

    final recon = await put('direct_sell_reconciliations', {
      'period_type': 'MONTH', 'period_key': '2026-01', 'final_sales': 450,
      'actual_cost': 999, 'adj_expense': 20, 'adj_discount': 5,
      'cash_received': 450, 'posted_at': '2026-01-20 12:00:00',
      'posted_by': 'qa', 'status': 'POSTED', 'est_profit': 280,
    });
    final grn = await put('grn_header', {
      'grn_no': 'GRN-DS-1', 'date': '2026-01-20', 'vendor_name': 'DS Vendor',
      'invoice_no': '', 'challan_no': '', 'subtotal': 200, 'total': 200,
      'paid_amount': 200, 'due_amount': 0, 'status': 'Completed',
      'source': 'DS_RECON', 'ds_recon_id': recon,
    });
    await put('kme_doc_vat', {'kind': 'GRN', 'doc_id': grn, 'amount': 20});
    await put('kme_ds_return_effects', {
      'recon_id': recon, 'date': '2026-01-21', 'stock_value': 30,
      'credit_applied': 10, 'credit_excess': 0, 'vat': 5,
    });

    // A posted non-VAT tax/FX/cash-count adjustment; the balancing cash line
    // is deliberately outside the 5/6/7 expense accounts.
    final journal = await put('kme_gl_journal', {
      'jdate': '2026-01-24', 'period': '2026-01', 'src_type': 'TAX_PERIOD',
      'src_no': 'TAX-1', 'description': 'Turnover tax', 'status': 'POSTED',
    });
    await put('kme_gl_line', {
      'journal_id': journal, 'account_code': '5500', 'debit': 8, 'credit': 0,
    });
    await put('kme_gl_line', {
      'journal_id': journal, 'account_code': '1110', 'debit': 0, 'credit': 8,
    });

    Future<ReportData> run(String id) => reportCatalog
        .firstWhere((report) => report.id == id)
        .run!(db, '2026-01-01', '2026-01-31');
    String amount(ReportData data, String label) =>
        data.rows.singleWhere((row) => row[0] == label)[2];

    final daily = await run('daily_income');
    expect(amount(daily, 'Gross Sales (Before Discount)'), '320.00');
    expect(amount(daily, 'Immediate Sales Payments Received'), '210.00');
    expect(amount(daily, 'Direct Cash Sales Received'), '40.00');
    expect(amount(daily, 'Mobile Banking Sales'), '20.00');
    expect(amount(daily, 'Card & Bank Transfer Sales'), '150.00');
    expect(amount(daily, 'Previous Due Recoveries Collected'), '80.00');
    expect(amount(daily, 'Service & Repair Payments Received'), '120.00');
    expect(amount(daily, 'Less: Cash Refunds on Returns'), '20.00');
    expect(amount(daily, 'Expense: Rent'), '70.00');
    expect(daily.summary, contains('Inflow: 410.00'));
    expect(daily.summary, contains('Net Surplus: 290.00'));

    // The same fixture also exercises desktop's materialized KPI path.
    await put('meta', {'key': 'rollup_v2', 'value': '1'});
    final rolledDaily = await run('daily_income');
    expect(rolledDaily.rows, daily.rows);
    expect(rolledDaily.summary, daily.summary);
    await db.delete('meta', where: "key='rollup_v2'");

    final item = await run('item_profit');
    final itemRow = item.rows.singleWhere((row) => row[0] == 'P-LEG');
    expect(itemRow, [
      'P-LEG', 'Parity item', '2', '195.00', '80.00', '115.00', '59.0%',
    ]);

    final pnl = await run('pnl');
    expect(amount(pnl, 'NET PRODUCT SALES'), '200.00');
    expect(amount(pnl, 'Service & Repair Revenue'), '300.00');
    expect(amount(pnl, '2. FIFO Cost of Goods Sold (Sold)'), '120.00');
    expect(amount(pnl, 'Less: Returned Goods COGS'), '-40.00');
    expect(amount(pnl, 'ACTUAL FIFO COGS'), '80.00');
    expect(amount(pnl, 'Service Spare Parts Cost'), '30.00');
    expect(amount(pnl, 'GROSS PROFIT / MARGIN'), '390.00');
    expect(amount(pnl, '3. Due Discounts Given'), '10.00');
    expect(amount(pnl, '4. Direct Sell Sales (reconciled)'), '450.00');
    expect(amount(pnl, 'Less: Direct Sell Purchase Cost'), '-145.00');
    expect(amount(pnl, 'DIRECT SELL PROFIT'), '280.00');
    expect(amount(pnl, 'AMC contract income'), '60.00');
    expect(amount(pnl, 'Less: parts lost on cancelled jobs'), '-12.00');
    expect(amount(pnl, 'Less: Output VAT collected'), '-50.00');
    expect(amount(pnl, 'Add: Input VAT on expenses'), '7.00');
    expect(amount(pnl, 'Posted tax / FX / cash-count entries'), '-8.00');
    expect(amount(pnl, 'NET PROFIT / LOSS'), '557.00');
    expect(pnl.summary, contains('Net Profit: 557.00'));
  });
}
