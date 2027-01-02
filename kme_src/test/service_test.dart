// Real entries for the Service menu: repair ticket with a stock part, delivery,
// AMC contract + visit + payment, manual warranty, service settings, and every
// Service report reading the data back.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/amc/amc_repository.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/inventory/product_repository.dart';
import 'package:kme_pos_mobile/purchase/grn_repository.dart';
import 'package:kme_pos_mobile/repair/repair_repository.dart';
import 'package:kme_pos_mobile/reports/report_catalog.dart';
import 'package:kme_pos_mobile/service/service_screens.dart';
import 'package:kme_pos_mobile/service/service_settings_repository.dart';
import 'package:kme_pos_mobile/warranty/warranty_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmesv');
  DatabaseHelper.testPath = '${tmp.path}/s.db';
  final day = DateTime.now().toIso8601String().substring(0, 10);
  tearDownAll(() async => (await DatabaseHelper.instance.database).close());

  Future<List<List<String>>> rep(String id) async {
    final db = await DatabaseHelper.instance.database;
    return (await reportCatalog.firstWhere((d) => d.id == id).run!(db, '2000-01-01', '2999-12-31')).rows;
  }

  Future<void> settle(WidgetTester t, {int rounds = 8}) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 120)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  test('service: settings, repair, AMC, warranty and reports with real entries', () async {
    final problems = <String>[];
    void check(bool ok, String w) {
      if (!ok) problems.add(w);
      print('${ok ? "OK  " : "FAIL"} $w');
    }

    // ---- settings ----
    final ss = ServiceSettingsRepository();
    check(await ss.warrantyMonths() == 12 && await ss.slaDays() == 7, 'settings: defaults 12 months / 7 days');
    await ss.save(warrantyMonths: 6, slaDays: 3, technicians: ['Rubel', 'Sumon', 'Rubel', '']);
    check(await ss.warrantyMonths() == 6 && await ss.slaDays() == 3, 'settings: saved 6 / 3');
    check((await ss.technicians()).join(',') == 'Rubel,Sumon', 'settings: technicians de-duplicated and saved');
    var err = '';
    try { await ss.save(warrantyMonths: -1, slaDays: 1, technicians: []); } catch (e) { err = '$e'; }
    check(err.isNotEmpty, 'settings: negative number refused');

    // ---- repair ----
    await GrnRepository().save(
      vendorName: 'SV', vendorPhone: '01700000009', invoiceNo: 'S1', challanNo: '',
      lines: const [GrnCartLine(code: 'SP-1', name: 'Spare Part', qty: 10, rate: 80)],
      discount: 0, paidAmount: 800, payMethod: 'Cash',
    );
    final repo = RepairRepository();
    final no = await repo.createTicket(clientName: 'Hasan', clientPhone: '01512345678', productName: 'Fan', model: 'F-1', serial: 'SN1', faultDesc: 'noise', estParts: 100, estService: 200);
    check(no.startsWith('SRV-'), 'repair: ticket created $no');
    final t0 = (await repo.list(query: no)).first;
    await repo.addPart(ticketId: t0.id!, code: 'SP-1', qty: 2, chargeRate: 150);
    check((await ProductRepository().list(query: 'SP-1')).first.stock == 8, 'repair: part drawn from stock 10 -> 8');
    var t1 = (await repo.list(query: no)).first;
    check(t1.partsTotal == 300, 'repair: parts total 300');
    err = '';
    try { await repo.addPart(ticketId: t0.id!, code: 'SP-1', qty: 99, chargeRate: 150); } catch (e) { err = '$e'; }
    check(err.isNotEmpty, 'repair: more than stock refused');
    check((await ProductRepository().list(query: 'SP-1')).first.stock == 8, 'repair: failed add left stock alone');
    await repo.updateWork(id: t0.id!, diagnosis: 'bearing', technician: 'Rubel', serviceCharge: 200, paidAmount: 500, status: 'Delivered', paymentMethod: 'Cash');
    t1 = (await repo.list(query: no)).first;
    check(t1.finalAmount == 500 && t1.dueAmount == 0 && t1.status == 'Delivered', 'repair: delivered, final 500, due 0');
    check((await rep('service_summary')).any((r) => r.join('|').contains('Delivered')), 'report: Service Summary shows Delivered');
    check((await rep('spare_parts')).any((r) => r.join('|').contains('SP-1')), 'report: Spare Parts Usage has SP-1');
    check((await rep('technician')).any((r) => r.join('|').contains('Rubel')), 'report: Technician Performance has Rubel');
    check((await rep('client_service')).any((r) => r.join('|').contains('Hasan')), 'report: Client Service History has Hasan');

    // ---- AMC ----
    final amc = AmcRepository();
    final cno = await amc.createContract(
      clientName: 'Mizan', clientPhone: '01611111111', clientAddress: 'Dhaka', productName: 'AC', model: 'A1', serial: 'AS1',
      startDate: DateTime.now(), endDate: DateTime.now().add(const Duration(days: 360)), frequency: 'Quarterly', visitsTotal: 4,
      amount: 4000, paidAmount: 1000, checklist: 'gas, filter', notes: '', paymentMethod: 'Cash', createdBy: 'qa');
    check(cno.isNotEmpty, 'amc: contract created $cno');
    var due = await amc.listDueVisits();
    check(due.length == 4, 'amc: 4 visits scheduled');
    await amc.markVisitDone(due.first.id, 'Sumon');
    check((await amc.listDueVisits()).length == 3, 'amc: one visit marked done');
    check((await amc.listContracts()).first.visitsDone == 1, 'amc: contract visits_done = 1');
    await amc.receivePayment(contractNo: cno, amount: 500, method: 'bKash', createdBy: 'qa');
    check((await amc.listContracts()).first.paidAmount == 1500, 'amc: payment 500 added, paid 1500');
    err = '';
    try { await amc.receivePayment(contractNo: cno, amount: 9999, method: 'Cash', createdBy: 'qa'); } catch (e) { err = '$e'; }
    check(err.isNotEmpty, 'amc: over-payment refused');
    check((await rep('amc')).any((r) => r.join('|').contains('Mizan')), 'report: AMC & Maintenance has Mizan');

    // ---- warranty ----
    final wr = WarrantyRepository();
    await wr.addManual(code: 'W-1', product: 'Heater', serial: 'HS1', customer: 'Nasir', phone: '01711111111', months: 12, startDate: day);
    final found = await wr.search('01711111111');
    check(found.length == 1 && found.first.months == 12 && found.first.endDate.compareTo(day) > 0, 'warranty: manual entry saved, end date after start');
    check((await rep('product_warranty')) != null, 'report: Product Warranty runs');
    expect(problems, isEmpty, reason: problems.join('; '));
  });

  testWidgets('AMC Visits screen: pick a visit, mark done', (t) async {
    t.view.physicalSize = const Size(500, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: AmcVisitsScreen()));
    await settle(t);
    final visits = find.byWidgetPredicate((w) => w.key != null && RegExp(r"amcv-\d+").hasMatch('${w.key}'));
    expect(visits, findsWidgets);
    final before = visits.evaluate().length;
    await t.tap(visits.first);
    await settle(t, rounds: 3);
    await t.enterText(find.byKey(const Key('amcv-tech')), 'Sumon');
    await t.tap(find.byKey(const Key('amcv-done')));
    await settle(t, rounds: 10);
    expect(visits.evaluate().length, lessThan(before));
    print('OK   screen: AMC Visits mark done removed the visit');
  });

  testWidgets('Service Settings screen loads saved values', (t) async {
    t.view.physicalSize = const Size(500, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: ServiceSettingsScreen()));
    await settle(t);
    expect(find.widgetWithText(TextField, '6'), findsOneWidget);
    expect(find.textContaining('Rubel'), findsOneWidget);
    print('OK   screen: Service Settings shows 6 months and technicians');
  });
}
