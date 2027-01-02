// Real SQLite entry checks for the desktop Direct Sell modes that were not
// present in the first mobile port: FIFO, Apply to Bill, and Cancel Bill.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/direct_sell/ds_money_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kme-ds-entry-modes');
  DatabaseHelper.testPath = '${tmp.path}/entries.db';
  final repo = DsMoneyRepository();

  tearDownAll(() async => (await DatabaseHelper.instance.database).close());

  test('FIFO, advance application and isolated bill cancellation', () async {
    final db = await DatabaseHelper.instance.database;
    Future<int> bill(String no, String date, String phone, double due, {String recon = ''}) => db.insert('sales', {
          'bill_no': no, 'date': date, 'customer_name': 'Mode Client', 'customer_phone': phone,
          'items_count': 1, 'details': 'Mode item', 'subtotal': due, 'total': due,
          'paid_amount': 0, 'due_amount': due, 'sale_mode': 'DIRECT_SELL', 'status': 'Completed',
          'ds_recon_period': recon,
        });

    const fifoPhone = '01911111111';
    final oldId = await bill('DS-FIFO-OLD', '2026-01-01 09:00:00', fifoPhone, 100);
    final newId = await bill('DS-FIFO-NEW', '2026-01-02 09:00:00', fifoPhone, 80);
    await repo.saveCollection(
      bills: const [], mode: 'fifo', amount: 120, channel: 'Cash', query: fifoPhone,
    );
    final fifoRows = await db.query('direct_sell_collections', where: 'customer_phone=?', whereArgs: [fifoPhone]);
    expect(fifoRows, hasLength(1));
    final allocation = jsonDecode(fifoRows.single['allocated_json'] as String) as List;
    expect(allocation[0]['bill_no'], 'DS-FIFO-OLD');
    expect(allocation[0]['amount'], 100);
    expect(allocation[1]['bill_no'], 'DS-FIFO-NEW');
    expect(allocation[1]['amount'], 20);
    expect(await repo.liveDue('DS-FIFO-OLD'), 0);
    expect(await repo.liveDue('DS-FIFO-NEW'), 60);
    expect((await db.query('sales', where: 'id=?', whereArgs: [oldId])).single['status'], 'Completed');
    expect((await db.query('sales', where: 'id=?', whereArgs: [newId])).single['status'], 'Completed');

    const advancePhone = '01922222222';
    await bill('DS-ADVANCE', '2026-01-03 09:00:00', advancePhone, 150);
    final advanceId = await repo.saveAdvance(
      name: 'Advance Client', phone: advancePhone, amount: 150, channel: 'Nagad',
    );
    await repo.applyAdvance(advanceId: advanceId, billNo: 'DS-ADVANCE', amount: 120);
    var advance = (await repo.advances()).singleWhere((r) => r.id == advanceId);
    expect(advance.applied, 120);
    expect(advance.status, 'Open');
    expect(await repo.advanceOpenFor(advancePhone), 30);
    expect(await repo.liveDue('DS-ADVANCE'), 30);
    var applied = (await repo.collections()).singleWhere((r) => r.name == 'Advance Client');
    expect(applied.channel, 'Advance');
    final appliedRow = (await db.query('direct_sell_collections', where: 'id=?', whereArgs: [applied.id])).single;
    expect(appliedRow['cash_part'], 0);
    expect(appliedRow['advance_part'], 120);

    await repo.applyAdvance(advanceId: advanceId, billNo: 'DS-ADVANCE', amount: 30);
    advance = (await repo.advances()).singleWhere((r) => r.id == advanceId);
    expect(advance.status, 'Closed');
    expect(await repo.advanceOpenFor(advancePhone), 0);
    expect(await repo.liveDue('DS-ADVANCE'), 0);
    var applyError = '';
    try {
      await repo.applyAdvance(advanceId: advanceId, billNo: 'DS-ADVANCE', amount: 1);
    } catch (e) {
      applyError = '$e';
    }
    expect(applyError, isNotEmpty);

    // Two advances for one client: applying the second row must not consume
    // the older row merely because both have the same phone number.
    const selectedPhone = '01955555555';
    await bill('DS-ADVANCE-SELECTED', '2026-01-03 10:00:00', selectedPhone, 100);
    final olderAdvanceId = await repo.saveAdvance(
      name: 'Older Advance', phone: selectedPhone, amount: 80, channel: 'Cash', date: '2026-01-03',
    );
    final selectedAdvanceId = await repo.saveAdvance(
      name: 'Selected Advance', phone: selectedPhone, amount: 70, channel: 'Nagad', date: '2026-01-04',
    );
    await repo.applyAdvance(advanceId: selectedAdvanceId, billNo: 'DS-ADVANCE-SELECTED', amount: 30);
    final olderAdvance = (await repo.advances()).singleWhere((r) => r.id == olderAdvanceId);
    final chosenAdvance = (await repo.advances()).singleWhere((r) => r.id == selectedAdvanceId);
    expect(olderAdvance.applied, 0);
    expect(chosenAdvance.applied, 30);
    expect(chosenAdvance.status, 'Open');
    expect(await repo.advanceOpenFor(selectedPhone), 120);
    expect(await repo.liveDue('DS-ADVANCE-SELECTED'), 70);
    final selectedCollection = (await db.query('direct_sell_collections', where: 'bill_no=?', whereArgs: ['DS-ADVANCE-SELECTED'])).single;
    expect(selectedCollection['cash_part'], 0);
    expect(selectedCollection['advance_part'], 30);

    const cancelPhone = '01933333333';
    await bill('DS-CANCEL', '2026-01-04 09:00:00', cancelPhone, 100);
    final cancelAdvanceId = await repo.saveAdvance(
      name: 'Cancel Client', phone: cancelPhone, amount: 100, channel: 'Cash',
    );
    final cancelOpen = (await repo.openBills(q: 'DS-CANCEL')).single;
    await repo.saveCollection(
      bills: [cancelOpen], mode: 'partial', amount: 40, channel: 'Cash', useAdvance: true,
    );
    await db.insert('direct_sell_returns', {
      'return_no': 'DSR-CANCEL', 'original_bill_no': 'DS-CANCEL', 'due_adjust': 10, 'ds_recon_period': '',
    });
    final result = await repo.cancelBill('DS-CANCEL');
    expect(result['coll'], 1);
    expect(result['ret'], 1);
    expect(result['adv_released'], 40);
    expect((await db.query('sales', where: 'bill_no=?', whereArgs: ['DS-CANCEL'])).single['status'], 'Cancelled');
    expect(await repo.advanceOpenFor(cancelPhone), 100);
    expect(await db.rawQuery("SELECT COUNT(*) c FROM direct_sell_collections WHERE bill_no='DS-CANCEL'"), [
      {'c': 0},
    ]);
    expect((await repo.returns()).where((r) => r.bill == 'DS-CANCEL'), isEmpty);
    expect((await db.query('direct_sell_advances', where: 'id=?', whereArgs: [cancelAdvanceId])).single['applied'], 0);

    await bill('DS-LOCKED', '2026-01-05 09:00:00', '01944444444', 50, recon: '2026-01');
    var cancelError = '';
    try {
      await repo.cancelBill('DS-LOCKED');
    } catch (e) {
      cancelError = '$e';
    }
    expect(cancelError, isNotEmpty);
    expect((await db.query('sales', where: 'bill_no=?', whereArgs: ['DS-LOCKED'])).single['status'], 'Completed');
  });
}
