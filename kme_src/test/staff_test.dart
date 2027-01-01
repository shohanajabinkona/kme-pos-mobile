// Staff users, roles, form access, switch user, admin lock -- with real rows.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/common/kme_theme.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/home/app_menu.dart';
import 'package:kme_pos_mobile/home/home_shell.dart';
import 'package:kme_pos_mobile/staff/session.dart';
import 'package:kme_pos_mobile/staff/staff_repository.dart';
import 'package:kme_pos_mobile/staff/staff_screens.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmestaff');
  DatabaseHelper.testPath = '${tmp.path}/s.db';
  tearDownAll(() async => (await DatabaseHelper.instance.database).close());
  tearDown(() => KmeSession.instance.signOutToAdmin());

  Future<void> settle(WidgetTester t, {int rounds = 10}) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 120)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  test('staff: create, login, permissions, last-admin guard, session', () async {
    final problems = <String>[];
    void check(bool ok, String w) {
      if (!ok) problems.add(w);
      print('${ok ? "OK  " : "FAIL"} $w');
    }

    final repo = StaffRepository();
    check((await repo.list()).isEmpty, 'no starter accounts with known passwords');
    var e = await repo.save(username: 'rafi', fullName: 'Rafi', role: 'Cashier', password: 'abc', perms: roleDefaultPerms('Cashier'));
    check(e != null, 'short password refused');
    e = await repo.save(username: 'Ra Fi', fullName: 'x', role: 'Cashier', password: 'abcdef1', perms: roleDefaultPerms('Cashier'));
    check(e != null, 'bad username refused');
    e = await repo.save(username: 'rafi', fullName: 'Rafi', role: 'Cashier', password: 'cash-pass-1', perms: roleDefaultPerms('Cashier'));
    check(e == null, 'cashier created');
    e = await repo.save(username: 'mina', fullName: 'Mina', role: 'Manager', password: 'mgr-pass-1', perms: roleDefaultPerms('Manager'));
    check(e == null, 'manager created');
    final db = await DatabaseHelper.instance.database;
    final stored = '${(await db.query('staff_users', where: "username='rafi'")).first['password_hash']}';
    check(!stored.contains('cash-pass-1') && stored.contains('\$'), 'password stored as salt\$hash, not plain text');

    check(await repo.login('rafi', 'wrong') == null, 'wrong password refused');
    check(await repo.login('nobody', 'cash-pass-1') == null, 'unknown user refused');
    final s = await repo.login('RAFI', 'cash-pass-1');
    check(s != null && s.role == 'Cashier', 'login works (username not case-sensitive)');
    check(s!.perms['pos_billing'] == true && s.perms['admin_financial_reports'] == false, 'cashier: normal forms yes, 🔒 admin forms no');

    // grant one admin form to the cashier
    final p = Map<String, bool>.of(s.perms)..['admin_financial_reports'] = true;
    e = await repo.save(username: 'rafi', fullName: 'Rafi', role: 'Cashier', password: '', perms: p);
    check(e == null, 'edit without new password keeps the old one');
    final s2 = await repo.login('rafi', 'cash-pass-1');
    check(s2 != null && s2.perms['admin_financial_reports'] == true, 'granted P&L/Ledger access is saved');
    e = await repo.save(username: 'rafi', fullName: 'Rafi', role: 'Cashier', password: '', perms: p, active: false);
    check(await repo.login('rafi', 'cash-pass-1') == null, 'inactive user cannot log in');

    // last admin guard
    e = await repo.save(username: 'boss', fullName: 'Boss', role: 'Admin', password: 'boss-pass-1', perms: roleDefaultPerms('Admin'));
    e = await repo.save(username: 'boss', fullName: 'Boss', role: 'Manager', password: '', perms: roleDefaultPerms('Manager'));
    check(e != null, 'cannot demote the last Admin');
    await repo.save(username: 'boss2', fullName: 'Boss2', role: 'Admin', password: 'boss-pass-2', perms: roleDefaultPerms('Admin'));
    e = await repo.save(username: 'boss', fullName: 'Boss', role: 'Manager', password: '', perms: roleDefaultPerms('Manager'));
    check(e == null, 'with a second Admin, demoting is fine');

    // session
    final ses = KmeSession.instance;
    final m = await repo.login('mina', 'mgr-pass-1');
    ses.signIn(m!.username, m.fullName, m.role, m.perms);
    check(ses.has('pos_billing') && !ses.has('admin_settings_backup'), 'session: manager has billing, not settings');
    check(!ses.adminUnlocked, 'admin starts locked');
    ses.unlockAdmin();
    check(ses.adminUnlocked, 'unlockAdmin opens it');
    ses.lockAdmin();
    check(!ses.adminUnlocked, 'Lock Admin Now closes it');
    ses.signOutToAdmin();
    check(ses.has('admin_settings_backup'), 'Admin has everything');
    check(permOf(const MenuEntry('x', report: 'pnl')) == 'admin_financial_reports', 'P&L needs the financial-reports permission');
    check(permOf(const MenuEntry('x', report: 'sales')) == 'reports_basic', 'Sales report needs reports_basic');
    expect(problems, isEmpty, reason: problems.join('; '));
  });

  testWidgets('menu gate: a cashier is stopped at P&L, admin override dialog appears', (t) async {
    await t.binding.setSurfaceSize(const Size(900, 1400));
    final m = await t.runAsync(() => StaffRepository().login('mina', 'mgr-pass-1'));
    // 'mina' exists only if the data test ran first in this file (it does)
    KmeSession.instance.signIn(m!.username, m.fullName, m.role, m.perms);
    await t.pumpWidget(MaterialApp(theme: kmeTheme(), home: const HomeShell()));
    await t.pump();
    expect(find.textContaining('mina (Manager)'), findsOneWidget);
    await t.tap(find.byKey(const Key('menu-Report')));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.textContaining('Profit & Loss'), 200,
        scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first);
    await t.tap(find.textContaining('Profit & Loss'));
    await settle(t, rounds: 4);
    expect(find.text('Admin password'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await settle(t, rounds: 4);
    expect(find.textContaining('Access Restricted'), findsOneWidget);
    await t.binding.setSurfaceSize(null);
    print('OK   screen: Manager stopped at P&L; Admin password asked');
  });

  testWidgets('Staff Users screen: create a user from the form; Switch dialog rejects a wrong password', (t) async {
    t.view.physicalSize = const Size(500, 2600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: StaffUsersScreen()));
    await settle(t, rounds: 4);
    await t.enterText(find.byKey(const Key('st-user')), 'sumi');
    await t.enterText(find.byKey(const Key('st-name')), 'Sumi');
    await t.enterText(find.byKey(const Key('st-pass')), 'sumi-pass-1');
    await t.ensureVisible(find.byKey(const Key('st-save')));
    await t.tap(find.byKey(const Key('st-save')));
    for (var i = 0; i < 60 && find.byKey(const Key('st-row-sumi')).evaluate().isEmpty; i++) {
      await settle(t, rounds: 1);
    }
    expect(find.byKey(const Key('st-row-sumi')), findsOneWidget);
    print('OK   screen: Staff form saved user sumi and lists it');

    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => Scaffold(body: Center(child: FilledButton(onPressed: () => switchStaffUser(c), child: const Text('go')))))));
    await t.tap(find.text('go'));
    await settle(t, rounds: 3);
    await t.enterText(find.byKey(const Key('sw-user')), 'sumi');
    await t.enterText(find.byKey(const Key('sw-pass')), 'wrong-pass');
    await t.tap(find.byKey(const Key('sw-ok')));
    for (var i = 0; i < 60 && find.textContaining('ভুল').evaluate().isEmpty; i++) {
      await settle(t, rounds: 1);
    }
    expect(find.textContaining('ভুল'), findsOneWidget);
    await t.enterText(find.byKey(const Key('sw-pass')), 'sumi-pass-1');
    await t.tap(find.byKey(const Key('sw-ok')));
    for (var i = 0; i < 60 && KmeSession.instance.username != 'sumi'; i++) {
      await settle(t, rounds: 1);
    }
    expect(KmeSession.instance.username, 'sumi');
    print('OK   screen: Switch User rejects wrong password, accepts the right one');
  });
}
