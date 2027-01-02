// Desktop v7.68 Direct Sell collection-map and proposal parity probes.
// These use real SQLite rows, including legacy rows that predate allocated_json.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/direct_sell/direct_sell_reconciliation_repository.dart';
import 'package:kme_pos_mobile/direct_sell/ds_channel.dart';
import 'package:kme_pos_mobile/direct_sell/ds_money_repository.dart';
import 'package:kme_pos_mobile/reports/report_catalog.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kme-ds-desktop-parity');
  DatabaseHelper.testPath = '${tmp.path}/parity.db';

  tearDownAll(() async => (await DatabaseHelper.instance.database).close());

  test('desktop collection map includes legacy fallback, due_adjust and carry-forward', () async {
    final db = await DatabaseHelper.instance.database;
    final repo = DsMoneyRepository();

    Future<int> bill(String no, String date, double due, {String mode = 'DIRECT_SELL'}) => db.insert('sales', {
          'bill_no': no,
          'date': date,
          'customer_name': 'Parity Client',
          'customer_phone': '01900000000',
          'items_count': 1,
          'details': 'Parity item',
          'subtotal': due,
          'total': due,
          'paid_amount': 0,
          'due_amount': due,
          'sale_mode': mode,
          'status': 'Completed',
          'ds_recon_period': '',
        });

    // A posted collection/return still settles the bill's live due, while the
    // bill itself remains available to a later proposal.
    final oldId = await bill('DS-OLD', '2025-12-15 10:00:00', 100);
    await db.insert('direct_sell_collections', {
      'date': '2025-12-20', 'bill_no': 'DS-OLD', 'amount': 30, 'allocated_json': '[]',
      'customer_name': 'Parity Client', 'customer_phone': '01900000000', 'payment_method': 'Cash',
      'cash_part': 30, 'advance_part': 0, 'ds_recon_period': '2025-12',
    });
    await db.insert('direct_sell_returns', {
      'date': '2025-12-21', 'return_no': 'DSR-OLD', 'original_bill_no': 'DS-OLD',
      'customer_name': 'Parity Client', 'customer_phone': '01900000000', 'refund_mode': 'Cash',
      'due_adjust': 20, 'ds_recon_period': '2025-12',
    });

    final jsonId = await bill('DS-JSON', '2026-01-05 10:00:00', 100);
    await db.insert('direct_sell_collections', {
      'date': '2026-01-06', 'bill_no': 'DS-JSON', 'amount': 999,
      'customer_name': 'Parity Client', 'customer_phone': '01900000000', 'payment_method': 'bKash',
      'cash_part': 999, 'advance_part': 0,
      'allocated_json': '[{"bill_no":"DS-JSON","amount":25}]', 'ds_recon_period': '',
    });
    await db.insert('direct_sell_returns', {
      'date': '2026-01-07', 'return_no': 'DSR-JSON', 'original_bill_no': 'DS-JSON',
      'customer_name': 'Parity Client', 'customer_phone': '01900000000', 'refund_mode': 'bKash',
      'due_adjust': 5, 'ds_recon_period': '',
    });

    final badId = await bill('DS-BAD', '2026-01-06 10:00:00', 80);
    await db.insert('direct_sell_collections', {
      'date': '2026-01-08', 'bill_no': 'DS-BAD', 'amount': 40, 'allocated_json': '{malformed',
      'customer_name': 'Parity Client', 'customer_phone': '01900000000', 'payment_method': 'Cash',
      'cash_part': 40, 'advance_part': 0, 'ds_recon_period': '',
    });

    final collected = await dsCollectedMap(db);
    expect(collected['DS-OLD'], 50);
    expect(collected['DS-JSON'], 30);
    expect(collected['DS-BAD'], 40);

    final old = (await repo.openBills(q: 'DS-OLD')).single;
    expect(old.collected, 50);
    expect(old.live, 50);
    expect(await repo.liveDue('DS-OLD'), 50);
    expect((await repo.openBills(q: 'DS-JSON')).single.live, 70);
    expect((await repo.openBills(q: 'DS-BAD')).single.live, 40);

    // The proposal has an upper bound, not a lower bound: older unreconciled
    // bills are carry-forward activity, exactly as ds_proposal does.
    final proposal = await DirectSellReconciliationRepository().buildProposal('2026-01');
    expect(proposal, isNotNull);
    expect(proposal!.billIds, containsAll(<int>[oldId, jsonId, badId]));
    expect(proposal.billsCount, 3);
    expect(proposal.dueOutstanding, 160);

    // Reports must not treat every non-stock mode as Direct Sell. These rows
    // are deliberately added after the proposal assertion above.
    await bill('NOT-DS', '2026-01-09 10:00:00', 25, mode: 'CREDIT');
    await bill('MAIN-STOCK', '2026-01-20 10:00:00', 200, mode: 'STOCK_SELL');
    await db.insert('direct_sell_expenses', {
      'date': '2026-01-10', 'category': 'Delivery', 'amount': 12, 'payment_method': 'bKash',
    });
    await db.insert('direct_sell_advances', {
      'date': '2026-01-11', 'customer_name': 'Parity Client', 'customer_phone': '01900000000',
      'amount': 50, 'applied': 10, 'payment_method': 'Nagad', 'status': 'Open',
    });
    await db.insert('direct_sell_reconciliations', {
      'period_type': 'MONTH', 'period_key': '2026-01', 'final_sales': 450,
      'actual_cost': 100, 'adj_expense': 20, 'adj_discount': 5, 'est_profit': 325,
      'cash_received': 400, 'due_outstanding': 50, 'included_months': '2026-01',
      'posted_at': '2026-01-20 12:34:56', 'posted_by': 'qa', 'status': 'POSTED', 'modified': 1,
    });

    Future<ReportData> run(String id) => reportCatalog
        .firstWhere((report) => report.id == id)
        .run!(db, '2000-01-01', '2026-12-31');

    final billReport = await run('ds_bills');
    expect(billReport.rows, hasLength(3), reason: 'only DIRECT_SELL bills belong in this report');
    final oldRow = billReport.rows.singleWhere((row) => row[0] == 'DS-OLD');
    final jsonRow = billReport.rows.singleWhere((row) => row[0] == 'DS-JSON');
    final badRow = billReport.rows.singleWhere((row) => row[0] == 'DS-BAD');
    expect(oldRow[8], '50.00', reason: 'legacy collection plus due_adjust live due');
    expect(oldRow[9], '20.00', reason: 'return refund plus due adjustment');
    expect(jsonRow[8], '70.00', reason: 'allocated JSON, not the raw collection amount');
    expect(jsonRow[9], '5.00');
    expect(badRow[8], '40.00', reason: 'malformed JSON falls back to bill_no');
    expect(billReport.summary, contains('Live due: 160.00'));

    final statement = await run('ds_statement');
    expect(statement.rows, hasLength(10));
    expect(statement.rows.map((row) => row[2]).toSet(), containsAll(<String>{'Bill', 'Collection', 'Return (refund)', 'Expense', 'Advance received'}));
    final expenseRow = statement.rows.singleWhere((row) => row[2] == 'Expense');
    expect(expenseRow[4], 'bKash');
    expect(expenseRow[6], '12.00');
    final advanceRow = statement.rows.singleWhere((row) => row[2] == 'Advance received');
    expect(advanceRow[8], '40.00');
    expect(statement.summary, contains('Advances: 50.00 (unused 40.00)'));

    final adjusted = await run('ds_adjusted');
    expect(adjusted.rows.single, [
      'MONTH', '2026-01', '450.00', '100.00', '20.00', '5.00', '325.00', 'POSTED',
      '2026-01', '400.00', '50.00', '200.00', '650.00', 'Yes ⚠', '2026-01-20 12:34', 'qa',
    ]);
    expect(adjusted.summary, contains('Grand total: 650.00 BDT'));
  });
}
