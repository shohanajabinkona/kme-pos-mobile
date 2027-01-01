import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/common/kme_theme.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/home/app_menu.dart';
import 'package:kme_pos_mobile/home/home_shell.dart';
import 'package:kme_pos_mobile/reports/report_catalog.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> settle(WidgetTester t, {int rounds = 8}) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 120)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmem');
  DatabaseHelper.testPath = '${tmp.path}/m.db';

  tearDownAll(() async {
    await (await DatabaseHelper.instance.database).close();
  });

  test('menu data: same 7 menus as desktop, File has 9, every report id exists', () {
    expect(appMenus.map((m) => m.name).toList(),
        ['File', 'Inventory', 'Report', 'Service', 'Direct Sell', 'Tools', 'Help']);
    expect(appMenus.first.items.length, 9);
    final ids = reportCatalog.map((r) => r.id).toSet();
    for (final m in appMenus) {
      for (final e in m.items) {
        if (e.report != null) expect(ids.contains(e.report), true, reason: '${m.name}: ${e.label}');
      }
    }
  });

  testWidgets('home shows the menu bar; File opens 9 items; a report opens from it', (t) async {
    await t.binding.setSurfaceSize(const Size(900, 1400));
    await t.pumpWidget(MaterialApp(theme: kmeTheme(), home: const HomeShell()));
    await t.pump();
    for (final n in ['File', 'Inventory', 'Report', 'Service', 'Direct Sell', 'Tools', 'Help']) {
      expect(find.byKey(Key('menu-$n')), findsOneWidget, reason: n);
    }
    await t.tap(find.byKey(const Key('menu-File')));
    await t.pumpAndSettle();
    expect(find.textContaining('Backup / Restore / Email'), findsOneWidget);
    expect(find.text('Soon'), findsNothing);
    await t.scrollUntilVisible(find.textContaining('Exit'), 200,
        scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first);
    expect(find.textContaining('Exit'), findsOneWidget);
    await t.scrollUntilVisible(find.textContaining('Cloud Sync'), -200,
        scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first);
    // every line is built now: Cloud Sync opens its screen
    await t.ensureVisible(find.textContaining('Cloud Sync'));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('Cloud Sync'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('cloud-state')), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    // Quotations report opens from the File menu
    await t.tap(find.byKey(const Key('menu-File')));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('Quotations'));
    await settle(t);
    expect(find.textContaining('Quotations'), findsWidgets);
    expect(find.byType(AppBar), findsOneWidget);
    await t.binding.setSurfaceSize(null);
  });

  testWidgets('long menu scrolls to its last item', (t) async {
    await t.binding.setSurfaceSize(const Size(400, 700));
    await t.pumpWidget(MaterialApp(theme: kmeTheme(), home: const HomeShell()));
    await t.pump();
    await t.tap(find.byKey(const Key('menu-Report')));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.textContaining('Transaction Ledger (Audit)'), 300,
        scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first);
    expect(find.textContaining('Transaction Ledger (Audit)'), findsOneWidget);
    await t.binding.setSurfaceSize(null);
  });
}
