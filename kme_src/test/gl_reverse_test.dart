import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/accounting/accounting_screen.dart';
import 'package:kme_pos_mobile/accounting/gl_opening_repository.dart';
import 'package:kme_pos_mobile/accounting/gl_repository.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> settle(WidgetTester t, {int rounds = 6}) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 120)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmeg');
  DatabaseHelper.testPath = '${tmp.path}/g.db';
  final repo = GlRepository();

  tearDownAll(() async {
    await (await DatabaseHelper.instance.database).close();
  });

  testWidgets('journal: post, reverse by contra entry, double reverse refused, chart shows balances', (t) async {
    await t.runAsync(() async {
      final r = await repo.post(
        jdate: '2026-12-30',
        srcType: 'MANUAL',
        description: 'QA entry',
        lines: const [GlLineInput(accountCode: '1110', debit: 500), GlLineInput(accountCode: '3110', credit: 500)],
        createdBy: 'qa',
      );
      expect(r.ok, isTrue, reason: r.message);
      expect(await repo.balance('1110'), 500);
      final u = await repo.unpost(r.journalId, reason: 'test', user: 'qa');
      expect(u.ok, isTrue, reason: u.message);
      expect(await repo.balance('1110'), 0, reason: 'contra entry cancels the balance');
      final db = await DatabaseHelper.instance.database;
      final orig = await db.query('kme_gl_journal', where: 'id=?', whereArgs: [r.journalId]);
      expect(orig.first['status'], 'REVERSED');
      expect(orig.first['reversed_from'], u.journalId);
      final rev = await db.query('kme_gl_journal', where: 'id=?', whereArgs: [u.journalId]);
      expect(rev.first['reversal_of'], r.journalId);
      expect(rev.first['src_type'], 'REVERSAL');
      final again = await repo.unpost(r.journalId);
      expect(again.ok, isFalse);
      expect(again.message, contains('already reversed'));
      final chart = await repo.chart();
      expect(chart.length, greaterThan(20));
      expect(chart.any((c) => c.account.code == '1110'), isTrue);
    });
  });

  testWidgets('Accounting screen: Reverse button works on a posted journal', (t) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    late int id;
    await t.runAsync(() async {
      final r = await repo.post(
        jdate: '2026-12-30',
        srcType: 'MANUAL',
        description: 'UI reverse me',
        lines: const [GlLineInput(accountCode: '1110', debit: 70), GlLineInput(accountCode: '3110', credit: 70)],
      );
      id = r.journalId;
    });
    await t.pumpWidget(const MaterialApp(home: AccountingScreen()));
    await settle(t);
    await t.tap(find.text('Journal'));
    await settle(t, rounds: 10);
    await t.tap(find.textContaining('UI reverse me'));
    await settle(t, rounds: 8);
    await t.tap(find.byKey(const ValueKey('journal-reverse')));
    await settle(t, rounds: 3);
    await t.enterText(find.byKey(const ValueKey('reverse-reason')), 'wrong entry');
    await t.tap(find.byKey(const ValueKey('reverse-confirm')));
    await settle(t);
    await t.runAsync(() async {
      final db = await DatabaseHelper.instance.database;
      final orig = await db.query('kme_gl_journal', where: 'id=?', whereArgs: [id]);
      expect(orig.first['status'], 'REVERSED');
    });
    await t.tap(find.text('Chart'));
    await settle(t, rounds: 10);
    expect(find.textContaining('Cash in Hand'), findsWidgets);
  });

  testWidgets('Opening balances post once; stock take books variance against COGS', (t) async {
    await t.runAsync(() async {
      final repo2 = GlOpeningRepository();
      final sug = await repo2.suggest('2026-12-30');
      expect(sug.stock, greaterThan(0), reason: 'demo batches give a stock suggestion');
      final r = await repo2.postOpening('2026-12-30', vals: {'stock': 1000, 'ar': 200, 'cash': 300, 'bank': 100, 'ap': 400});
      expect(r.posted, isTrue, reason: r.note);
      expect(r.equity, 1200, reason: '1000+200+300+100-400');
      final again = await repo2.postOpening('2026-12-30');
      expect(again.posted, isFalse);
      expect(again.note, contains('already'));
      final gl = GlRepository();
      expect(await gl.balance('1310'), 1000);
      expect(await gl.balance('2210'), -400);
      final st = await repo2.stockTake(asof: '2026-12-30', physical: 900, reason: 'qa');
      expect(st.posted, isTrue, reason: st.note);
      expect(await gl.balance('1310'), 900, reason: 'inventory written down to the count');
      expect(await gl.balance('5110'), 100, reason: 'shrinkage goes to COGS');
      final none = await repo2.stockTake(asof: '2026-12-30', physical: 900);
      expect(none.posted, isFalse, reason: 'second run has no variance');
    });
  });
}
