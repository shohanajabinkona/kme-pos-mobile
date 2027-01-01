import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/accounts/accounts_repository.dart';
import 'package:kme_pos_mobile/accounting/gl_repository.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/due/due_repository.dart';
import 'package:kme_pos_mobile/vat/vat_profile_repository.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _RejectGlRepository extends GlRepository {
  @override
  Future<GlPostResult> postWithExecutor(
    DatabaseExecutor exec, {
    required String jdate,
    String period = '',
    required String srcType,
    String srcNo = '',
    required String description,
    required List<GlLineInput> lines,
    String createdBy = '',
    String note = '',
  }) async {
    return const GlPostResult(ok: false, journalId: 0, message: 'injected GL rejection');
  }
}

Future<void> _seedDue(String bill, String phone, String name, double due) async {
  final db = await DatabaseHelper.instance.database;
  await db.insert('clients', {
    'name': name,
    'phone': phone,
    'due_amount': due,
  });
  await db.insert('sales', {
    'bill_no': bill,
    'date': '2027-01-01 10:00:00',
    'customer_name': name,
    'customer_phone': phone,
    'items_count': 1,
    'details': 'test item',
    'subtotal': due,
    'total': due,
    'paid_amount': 0,
    'due_amount': due,
    'payment_method': 'Cash',
    'sale_mode': 'STOCK_SELL',
    'status': 'Completed',
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmeduegl');
  DatabaseHelper.testPath = '${tmp.path}/due-gl.db';

  tearDownAll(() async => (await DatabaseHelper.instance.database).close());

  test('desktop cash normalization and split parsing feed the GL mapping', () {
    expect(normalizeChannel('Cash given'), 'Cash');
    expect(normalizeChannel('নগদ'), 'Cash');
    expect(normalizeChannel('নগদ (মোবাইল)'), 'Nagad');
    expect(normalizeChannel('ব্যাংক'), 'Bank');
    expect(GlRepository.payAcct('Cash given'), '1110');
    expect(GlRepository.payAcct('নগদ'), '1110');
    expect(GlRepository.payAcct('নগদ (মোবাইল)'), '1120');
    expect(GlRepository.payAcct('bKash'), '1120');
    expect(parseSplit('Cash (40.00) + bKash (50.00)', 100), {
      'Cash': 40.0,
      'bKash': 50.0,
    });
    expect(parseSplit('Cash (40.00) + StoreCredit (60.00)', 100), {
      'Cash': 40.0,
    });
  });

  test('due GL splits tenders, books residual credit and discount, and honors auto-post setting', () async {
    const phone = '01900000101';
    const name = 'Split Due Client';
    await _seedDue('SPLIT-DUE-1', phone, name, 200);
    final db = await DatabaseHelper.instance.database;
    final repo = DueRepository();

    await repo.collect(
      customerName: name,
      customerPhone: phone,
      amount: 100,
      dueDiscount: 10,
      paymentMethod: 'Cash (40.00) + bKash (50.00)',
      notes: 'split residual regression',
    );
    final receipt = (await db.query(
      'customer_due_collections',
      where: 'notes=?',
      whereArgs: ['split residual regression'],
    )).single;
    final journal = (await db.query(
      'kme_gl_journal',
      where: "src_type='DUE' AND src_no=?",
      whereArgs: [receipt['receipt_no']],
    )).single;
    final lines = await db.query('kme_gl_line', where: 'journal_id=?', whereArgs: [journal['id']]);
    double debit(String code) => lines
        .where((line) => line['account_code'] == code)
        .fold<double>(0, (sum, line) => sum + (line['debit'] as num).toDouble());
    double credit(String code) => lines
        .where((line) => line['account_code'] == code)
        .fold<double>(0, (sum, line) => sum + (line['credit'] as num).toDouble());
    expect(debit('1110'), 40);
    expect(debit('1120'), 50);
    expect(debit('1220'), 10);
    expect(debit('5210'), 10);
    expect(credit('1210'), 110);

    final profiles = VatProfileRepository();
    await profiles.save(const VatProfile(autoPostGl: false));
    try {
      await _seedDue('NO-GL-DUE-1', '01900000102', 'No GL Client', 100);
      await repo.collect(
        customerName: 'No GL Client',
        customerPhone: '01900000102',
        amount: 25,
        paymentMethod: 'Cash',
        notes: 'auto post disabled regression',
      );
      final disabledReceipt = (await db.query(
        'customer_due_collections',
        where: 'notes=?',
        whereArgs: ['auto post disabled regression'],
      )).single;
      final disabledJournal = await db.query(
        'kme_gl_journal',
        where: "src_type='DUE' AND src_no=?",
        whereArgs: [disabledReceipt['receipt_no']],
      );
      expect(disabledJournal, isEmpty);
    } finally {
      await profiles.save(const VatProfile());
    }
  });

  test('rejected due GL rolls back the complete collection', () async {
    const phone = '01900000103';
    const name = 'Rollback Due Client';
    await _seedDue('ROLLBACK-DUE-1', phone, name, 100);
    final db = await DatabaseHelper.instance.database;
    final repo = DueRepository(gl: _RejectGlRepository());

    await expectLater(
      repo.collect(
        customerName: name,
        customerPhone: phone,
        amount: 40,
        paymentMethod: 'Cash',
        notes: 'rollback regression',
      ),
      throwsA(isA<StateError>()),
    );
    expect(
      await db.query('customer_due_collections', where: 'customer_phone=?', whereArgs: [phone]),
      isEmpty,
    );
    expect(
      await db.query('transaction_ledger', where: 'note=?', whereArgs: ['rollback regression']),
      isEmpty,
    );
    final client = (await db.query('clients', where: 'phone=?', whereArgs: [phone])).single;
    expect(client['due_amount'], 100);
  });
}
