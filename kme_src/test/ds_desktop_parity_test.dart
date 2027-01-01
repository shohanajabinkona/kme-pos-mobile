// Desktop v7.68 Direct Sell collection-map and proposal parity probes.
// These use real SQLite rows, including legacy rows that predate allocated_json.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/direct_sell/direct_sell_reconciliation_repository.dart';
import 'package:kme_pos_mobile/direct_sell/ds_channel.dart';
import 'package:kme_pos_mobile/direct_sell/ds_money_repository.dart';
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

    Future<int> bill(String no, String date, double due) => db.insert('sales', {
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
          'sale_mode': 'DIRECT_SELL',
          'status': 'Completed',
          'ds_recon_period': '',
        });

    // A posted collection/return still settles the bill's live due, while the
    // bill itself remains available to a later proposal.
    final oldId = await bill('DS-OLD', '2025-12-15 10:00:00', 100);
    await db.insert('direct_sell_collections', {
      'bill_no': 'DS-OLD', 'amount': 30, 'allocated_json': '[]', 'ds_recon_period': '2025-12',
    });
    await db.insert('direct_sell_returns', {
      'return_no': 'DSR-OLD', 'original_bill_no': 'DS-OLD', 'due_adjust': 20, 'ds_recon_period': '2025-12',
    });

    final jsonId = await bill('DS-JSON', '2026-01-05 10:00:00', 100);
    await db.insert('direct_sell_collections', {
      'bill_no': 'DS-JSON', 'amount': 999,
      'allocated_json': '[{"bill_no":"DS-JSON","amount":25}]', 'ds_recon_period': '',
    });
    await db.insert('direct_sell_returns', {
      'return_no': 'DSR-JSON', 'original_bill_no': 'DS-JSON', 'due_adjust': 5, 'ds_recon_period': '',
    });

    final badId = await bill('DS-BAD', '2026-01-06 10:00:00', 80);
    await db.insert('direct_sell_collections', {
      'bill_no': 'DS-BAD', 'amount': 40, 'allocated_json': '{malformed', 'ds_recon_period': '',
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
  });
}
