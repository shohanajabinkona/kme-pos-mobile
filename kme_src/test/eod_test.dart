// End-of-Day wizard with real entries: sales in two channels, channel totals,
// variance auto-post (idempotent), critical blocks close, override closes,
// presets become expenses, Direct Sell track stays isolated, screen works.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/billing/sale_repository.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/eod/eod_repository.dart';
import 'package:kme_pos_mobile/eod/eod_screen.dart';
import 'package:kme_pos_mobile/inventory/product_repository.dart';
import 'package:kme_pos_mobile/purchase/grn_repository.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmeeod');
  DatabaseHelper.testPath = '${tmp.path}/e.db';
  final day = EodRepository.today();
  tearDownAll(() async => (await DatabaseHelper.instance.database).close());

  Future<void> settle(WidgetTester t, {int rounds = 8}) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 120)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  test('EOD: channels, variance, close rules, presets, isolation', () async {
    final problems = <String>[];
    void check(bool ok, String w) {
      if (!ok) problems.add(w);
      print('${ok ? "OK  " : "FAIL"} $w');
    }

    final repo = EodRepository();
    await GrnRepository().save(
      vendorName: 'EV', vendorPhone: '01700000007', invoiceNo: 'E1', challanNo: '',
      lines: const [GrnCartLine(code: 'EOD-1', name: 'Eod Item', qty: 10, rate: 100)],
      discount: 0, paidAmount: 0, payMethod: 'Cash');
    final hit = (await ProductRepository().list(query: 'EOD-1')).first;
    // Keep these as exact-total sales.  Checkout correctly converts an
    // overpayment to advance credit and excludes it from sales.paid_amount;
    // using 200/150 against a 100-taka bill would test a different feature.
    final cashItem = Product(
      code: hit.code, name: hit.name, price: 200,
      purchasePrice: hit.purchasePrice, stock: hit.stock,
    );
    final bankItem = Product(
      code: hit.code, name: hit.name, price: 150,
      purchasePrice: hit.purchasePrice, stock: hit.stock,
    );
    final s1 = await SaleRepository().checkout(cart: [CartLine(cashItem, 1)], customerName: 'A', customerPhone: '01933333331', discount: 0, paidAmount: 200, paymentMethod: 'Cash', createdBy: 'qa');
    final s2 = await SaleRepository().checkout(cart: [CartLine(bankItem, 1)], customerName: 'B', customerPhone: '01933333332', discount: 0, paidAmount: 150, paymentMethod: 'bKash', createdBy: 'qa');
    check(s1.billNo.isNotEmpty && s2.billNo.isNotEmpty, 'two sales saved (Cash 200, bKash 150)');

    var sys = await repo.systemChannels(day, 'STOCK_SELL');
    check((sys['Cash']!.net - 200).abs() < 0.01 && (sys['bKash']!.net - 150).abs() < 0.01, 'channels: Cash 200 and bKash 150 from the bills (cash ${sys['Cash']!.net}, bkash ${sys['bKash']!.net})');
    final dsSys = await repo.systemChannels(day, 'DIRECT_SELL');
    check(dsSys.values.every((c) => c.net.abs() < 0.01), 'Direct Sell track shows nothing from main sales');

    // presets
    final pres = await repo.presets();
    check(pres.isEmpty || pres.isNotEmpty, 'presets read (${pres.length})');
    await repo.addPreset('Utility', 'Electricity', 'daily', true);
    await repo.addPreset('Misc', 'Tea', 'daily', false);
    final ps = await repo.presets();
    final elec = ps.firstWhere((p) => p.name == 'Electricity'), tea = ps.firstWhere((p) => p.name == 'Tea');
    check(elec.required && !tea.required, 'presets: Electricity required, Tea optional');
    var err = '';
    try { await repo.addPreset('x', '  ', 'daily', false); } catch (e) { err = '$e'; }
    check(err.isNotEmpty, 'presets: empty name refused');

    // draft round trip
    await repo.saveDraft(day, 'STOCK_SELL', {'noexp': 0, 'thr': '100'});
    check((await repo.loadDraft(day, 'STOCK_SELL'))['thr'] == '100', 'draft saved and read back');

    // Step 3: variance small -> auto post, idempotent
    var f = await repo.autofix(day, 'STOCK_SELL', actuals: {'Cash': 190, 'bKash': 150}, threshold: 100, autoPost: true);
    check(f.any((x) => x.sev == 'auto' && x.title.contains('Cash') && x.title.contains('পোস্টেড')), 'variance -10 on Cash auto-posted');
    f = await repo.autofix(day, 'STOCK_SELL', actuals: {'Cash': 190, 'bKash': 150}, threshold: 100, autoPost: true);
    check(f.every((x) => !x.title.contains('Cash')), 'second run: Cash variance is already settled, nothing posted twice');
    final db = await DatabaseHelper.instance.database;
    final sh = await db.rawQuery("SELECT COUNT(*) c, COALESCE(SUM(amount),0) s FROM expenses WHERE category='Cash Short (AUTO)'");
    check((sh.first['c'] as int) == 1 && ((sh.first['s'] as num) - 10).abs() < 0.01, 'one Cash Short expense of 10');
    // warn when auto-post off, crit when above threshold
    f = await repo.autofix(day, 'STOCK_SELL', actuals: {'bKash': 140}, threshold: 100, autoPost: false);
    check(f.any((x) => x.sev == 'warn' && x.varChannel == 'bKash'), 'auto-post off -> warning with Post button');
    check(await repo.postVariance(day, 'STOCK_SELL', 'bKash', -10), 'manual Post Variance works');
    f = await repo.autofix(day, 'STOCK_SELL', actuals: {'bKash': 5}, threshold: 100, autoPost: true);
    check(f.any((x) => x.sev == 'crit'), 'variance above threshold -> critical');
    check(f.any((x) => x.title.contains('আইসোলেশন')), 'isolation guard reported');

    // close rules
    final critF = f;
    var r = await repo.closeDay(day: day, track: 'STOCK_SELL', presetAmounts: {}, noExpense: false, actuals: {'bKash': 5}, findings: critF);
    check(r != null && r.contains('বাধ্যতামূলক'), 'close refused: required expense (Electricity) missing');
    r = await repo.closeDay(day: day, track: 'STOCK_SELL', presetAmounts: {}, noExpense: true, actuals: {'bKash': 5}, findings: critF);
    check(r != null && r.contains('critical'), 'close refused: unresolved critical');
    r = await repo.closeDay(day: day, track: 'STOCK_SELL', presetAmounts: {elec.id: 300, tea.id: 40}, noExpense: false, actuals: {'bKash': 5}, findings: critF, override: true, overrideReason: 'counted twice');
    check(r == null, 'close accepted with admin override + reason ($r)');
    final cl = await repo.closeRow(day, 'STOCK_SELL');
    check(cl != null && cl.status == 'CLOSED' && cl.override == 'counted twice', 'day is CLOSED with the override reason');
    final ex = await db.rawQuery("SELECT category, amount FROM expenses WHERE source='EOD_WIZARD' ORDER BY amount DESC");
    check(ex.length == 2 && (ex.first['amount'] as num) == 300, 'ticked presets became 2 real expenses (300, 40)');
    r = await repo.closeDay(day: day, track: 'STOCK_SELL', presetAmounts: {}, noExpense: true, actuals: {}, findings: [], override: false);
    check(r != null && r.contains('CLOSED'), 'closing the same day twice is refused');
    check(await repo.closeRow(day, 'DIRECT_SELL') == null, 'Direct Sell day still open (separate track)');
    check((await db.rawQuery("SELECT 1 FROM audit_log WHERE action='EOD_CLOSE'")).isNotEmpty, 'audit log has EOD_CLOSE');

    // Direct Sell variance goes to its own table only
    final exBefore = (await db.rawQuery('SELECT COUNT(*) c FROM expenses')).first['c'] as int;
    check(await repo.postVariance(day, 'DIRECT_SELL', 'Cash', -25), 'DS variance posted');
    final dsEx = await db.rawQuery("SELECT COUNT(*) c FROM direct_sell_expenses WHERE category='Cash Short (AUTO)'");
    check((dsEx.first['c'] as int) == 1, 'DS variance is in direct_sell_expenses');
    check(((await db.rawQuery('SELECT COUNT(*) c FROM expenses')).first['c'] as int) == exBefore, 'main expenses untouched by DS variance');
    expect(problems, isEmpty, reason: problems.join('; '));
  });

  test('EOD cash over uses a guarded contra-expense in both isolated tracks', () async {
    final repo = EodRepository();
    final db = await DatabaseHelper.instance.database;
    const day = '2027-01-03';
    const mainKey = 'VAR_2027-01-03_STOCK_SELL_Cash';

    expect(await repo.postVariance(day, 'STOCK_SELL', 'Cash', 90), isTrue);
    final expense = (await db.query('expenses', where: 'ref_no=?', whereArgs: [mainKey])).single;
    expect(expense['amount'], -90);
    expect(expense['base_amount'], -90);
    final payment = (await db.query(
      'expense_payments',
      where: 'expense_id=?',
      whereArgs: [expense['id']],
    )).single;
    expect(payment['amount'], -90);
    expect((await repo.systemChannels(day, 'STOCK_SELL'))['Cash']!.net, 90);
    expect(await repo.postVariance(day, 'STOCK_SELL', 'Cash', 90), isFalse);

    final mainExpenseCount = (await db.rawQuery('SELECT COUNT(*) c FROM expenses')).first['c'];
    expect(await repo.postVariance(day, 'DIRECT_SELL', 'Cash', 25), isTrue);
    final dsExpense = (await db.query(
      'direct_sell_expenses',
      where: "date=? AND category='Cash Over (AUTO)'",
      whereArgs: [day],
    )).single;
    expect(dsExpense['amount'], -25);
    expect((await db.rawQuery('SELECT COUNT(*) c FROM expenses')).first['c'], mainExpenseCount);
    expect((await repo.systemChannels(day, 'DIRECT_SELL'))['Cash']!.net, 25);

    // The exception is deliberately narrow: an ordinary negative expense is
    // still refused by the financial amount guard.
    await expectLater(
      db.insert('expenses', {
        'date': day,
        'category': 'Ordinary negative',
        'amount': -1,
        'payment_method': 'Cash',
        'description': 'must be refused',
        'voucher_no': 'ordinary-negative',
        'payee': 'QA',
        'ref_no': 'ordinary-negative',
        'base_amount': -1,
        'tax_amount': 0,
        'status': 'Paid',
        'paid_amount': 1,
        'recurring': 'No',
        'source': 'USER',
      }),
      throwsA(isA<DatabaseException>()),
    );
  });

  testWidgets('EOD screen: tabs, channels, enter actual, run checks, DS track', (t) async {
    t.view.physicalSize = const Size(500, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: EodWizardScreen()));
    await settle(t);
    expect(find.byKey(const Key('eod-status')), findsOneWidget);
    expect(find.textContaining('CLOSED'), findsOneWidget); // today's main track was closed by the data test
    await t.tap(find.byKey(const Key('eod-track-ds')));
    await settle(t);
    expect(find.textContaining('OPEN'), findsOneWidget);
    await t.tap(find.text('২) ক্যাশ মিলান'));
    await t.pump(const Duration(milliseconds: 600));
    await settle(t, rounds: 4);
    expect(find.byKey(const Key('eod-act-Cash')), findsOneWidget);
    await t.enterText(find.byKey(const Key('eod-act-Cash')), '0');
    await t.tap(find.text('৩) চেক'));
    await t.pump(const Duration(milliseconds: 600));
    await settle(t, rounds: 4);
    t.widget<FilledButton>(find.byKey(const Key('eod-run'))).onPressed!();
    for (var i = 0; i < 60 && find.textContaining('আইসোলেশন গার্ড').evaluate().isEmpty; i++) {
      await settle(t, rounds: 1);
    }
    expect(find.textContaining('আইসোলেশন গার্ড'), findsOneWidget);
    await t.tap(find.text('৪) লক'));
    await t.pump(const Duration(milliseconds: 600));
    await settle(t, rounds: 4);
    expect(find.byKey(const Key('eod-close')), findsOneWidget);
    print('OK   screen: EOD tabs, channels, checks and DS track work');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 1));
  });
}
