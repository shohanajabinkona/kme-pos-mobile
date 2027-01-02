// Real checks for GRN policy, User Guide, Books Doctor (finds a deliberately
// broken bill), Update info, Command Palette and Cloud Sync settings.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/common/kme_theme.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/home/app_menu.dart';
import 'package:kme_pos_mobile/tools/tools_screens.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmetl');
  DatabaseHelper.testPath = '${tmp.path}/t.db';
  tearDownAll(() async => (await DatabaseHelper.instance.database).close());

  Future<void> settle(WidgetTester t, {int rounds = 8}) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 120)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  test('guide parsing splits chapters', () {
    final g = parseGuide(File('assets/user_guide.md').readAsStringSync());
    expect(g.length, greaterThan(10));
    expect(g.first.key, 'ভূমিকা');
    print('OK   guide chapters ${g.length}');
  });

  test('Books Doctor: clean books are OK, a broken bill is caught', () async {
    final clean = await runBooksDoctor();
    expect(clean.where((f) => f.sev == 'ERROR'), isEmpty, reason: clean.map((f) => '${f.sev} ${f.check} ${f.detail}').join('|'));
    expect(clean.any((f) => f.sev == 'OK'), isTrue);
    final db = await DatabaseHelper.instance.database;
    await db.rawInsert("INSERT INTO sales (bill_no,date,items_count,details,subtotal,total,paid_amount,due_amount,sale_mode,status) VALUES ('BAD-1','2026-01-01',1,'x',1000,1000,100,100,'STOCK_SELL','Completed')");
    final bad = await runBooksDoctor();
    expect(bad.any((f) => f.sev == 'ERROR' && f.detail.contains('BAD-1')), isTrue);
    print('OK   doctor catches broken bill');
  });

  test('Cloud Sync validation + config save', () async {
    final r = CloudSyncRepository();
    expect(() => r.validate('http://x.com', 'r2'), throwsA(anything));
    expect(() => r.validate('https://x.com', 'R 2!'), throwsA(anything));
    await r.saveConn('https://r2.example.com/', 'R2');
    final c = await r.load();
    expect(c.server, 'https://r2.example.com');
    expect(c.tenant, 'r2');
    await expectLater(r.setEnabled(true), throwsA(anything)); // not registered
    print('OK   cloud config');
  });

  testWidgets('screens open and work', (t) async {
    await t.binding.setSurfaceSize(const Size(500, 1200));
    await t.pumpWidget(MaterialApp(theme: kmeTheme(), home: const GrnPolicyScreen()));
    await t.pump();
    expect(find.textContaining('GRN'), findsWidgets);
    await t.pumpWidget(MaterialApp(theme: kmeTheme(), home: const UpdateInfoScreen()));
    await t.pump();
    expect(find.textContaining('APK'), findsWidgets);
    await t.pumpWidget(MaterialApp(theme: kmeTheme(), home: const UserGuideScreen()));
    await settle(t);
    expect(find.byKey(const Key('guide-body')), findsOneWidget);
    await t.enterText(find.byKey(const Key('guide-search')), 'zzzzqqq');
    await settle(t, rounds: 2);
    expect(find.byKey(const Key('guide-empty')), findsOneWidget);
    await t.pumpWidget(MaterialApp(theme: kmeTheme(), home: const BooksDoctorScreen()));
    await settle(t, rounds: 12);
    expect(find.textContaining('সম্পন্ন'), findsOneWidget);
    await t.pumpWidget(MaterialApp(theme: kmeTheme(), home: const CloudSyncScreen()));
    await settle(t);
    expect(find.byKey(const Key('cloud-register')), findsOneWidget);
    await t.enterText(find.byKey(const Key('cloud-server')), 'http://bad');
    await t.enterText(find.byKey(const Key('cloud-tenant')), 'r2');
    await t.enterText(find.byKey(const Key('cloud-user')), 'a');
    await t.enterText(find.byKey(const Key('cloud-pass')), 'b');
    await t.ensureVisible(find.byKey(const Key('cloud-register')));
    await t.tap(find.byKey(const Key('cloud-register')));
    await settle(t);
    expect(find.textContaining('https://'), findsWidgets);
    print('OK   screens');
    await t.binding.setSurfaceSize(null);
  });

  testWidgets('command palette finds and opens a screen', (t) async {
    await t.binding.setSurfaceSize(const Size(500, 1200));
    await t.pumpWidget(MaterialApp(
        theme: kmeTheme(),
        home: Builder(builder: (c) => Scaffold(body: TextButton(key: const Key('go'), onPressed: () => commandPalette(c), child: const Text('go'))))));
    await t.tap(find.byKey(const Key('go')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('cp-q')), 'books doctor');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('cp-hit-0')));
    await settle(t, rounds: 12);
    expect(find.textContaining('Books Doctor'), findsWidgets);
    print('OK   palette');
    await t.binding.setSurfaceSize(null);
  });
}
