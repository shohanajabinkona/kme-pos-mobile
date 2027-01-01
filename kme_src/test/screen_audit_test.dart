// Open/render audit for the application's real screens.
//
// This is deliberately a smoke audit, not a replacement for the real-entry
// form tests. It opens every registered top-level screen and every report
// destination with the real schema, then opens the two detail views through
// their parent screens. Camera, printing, sharing and file-picker actions are
// intentionally not triggered here; those need device/plugin integration
// tests. Any widget exception is attributed to the screen name in CI.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/accounting/accounting_screen.dart';
import 'package:kme_pos_mobile/accounts/accounts_screen.dart';
import 'package:kme_pos_mobile/amc/amc_screen.dart';
import 'package:kme_pos_mobile/barcode/scan_screen.dart';
import 'package:kme_pos_mobile/billing/billing_screen.dart';
import 'package:kme_pos_mobile/billing/return_screen.dart';
import 'package:kme_pos_mobile/common/kme_theme.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/direct_sell/direct_sell_reconciliation_screen.dart';
import 'package:kme_pos_mobile/direct_sell/ds_money_screens.dart';
import 'package:kme_pos_mobile/direct_sell/ds_cancel_bill_screen.dart';
import 'package:kme_pos_mobile/due/due_manager_screen.dart';
import 'package:kme_pos_mobile/eod/eod_screen.dart';
import 'package:kme_pos_mobile/excel_io/product_import_screen.dart';
import 'package:kme_pos_mobile/excel_io/report_export_screen.dart';
import 'package:kme_pos_mobile/expense/expense_screen.dart';
import 'package:kme_pos_mobile/home/app_menu.dart';
import 'package:kme_pos_mobile/home/home_shell.dart';
import 'package:kme_pos_mobile/inventory/inventory_screen.dart';
import 'package:kme_pos_mobile/license/license_screen.dart';
import 'package:kme_pos_mobile/main.dart' as app;
import 'package:kme_pos_mobile/printing/invoice_print_screen.dart';
import 'package:kme_pos_mobile/purchase/grn_import_screen.dart';
import 'package:kme_pos_mobile/purchase/grn_payment_screen.dart';
import 'package:kme_pos_mobile/purchase/grn_screen.dart';
import 'package:kme_pos_mobile/repair/repair_repository.dart';
import 'package:kme_pos_mobile/repair/repair_screen.dart';
import 'package:kme_pos_mobile/reports/custom_report.dart';
import 'package:kme_pos_mobile/reports/report_catalog.dart';
import 'package:kme_pos_mobile/reports/report_center_screen.dart';
import 'package:kme_pos_mobile/reports/report_table_screen.dart';
import 'package:kme_pos_mobile/reports/reports_screen.dart';
import 'package:kme_pos_mobile/service/service_screens.dart';
import 'package:kme_pos_mobile/settings/backup_screen.dart';
import 'package:kme_pos_mobile/settings/settings_screen.dart';
import 'package:kme_pos_mobile/settings/system_speed_screen.dart';
import 'package:kme_pos_mobile/sync/sync_engine.dart';
import 'package:kme_pos_mobile/staff/staff_screens.dart';
import 'package:kme_pos_mobile/tools/tools_screens.dart';
import 'package:kme_pos_mobile/vat/vat_screen.dart';
import 'package:kme_pos_mobile/vendor/vendor_ledger_screen.dart';
import 'package:kme_pos_mobile/vendor/vendor_repository.dart';
import 'package:kme_pos_mobile/warranty/warranty_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class AuditScreenCase {
  final String name;
  final Widget Function() build;
  const AuditScreenCase(this.name, this.build);
}

const _scannerMethod = MethodChannel('dev.steenbakker.mobile_scanner/scanner/method');
const _scannerEvents = EventChannel('dev.steenbakker.mobile_scanner/scanner/event');
const _scannerOrientationEvents = EventChannel('dev.steenbakker.mobile_scanner/scanner/deviceOrientation');

final List<AuditScreenCase> _auditCases = <AuditScreenCase>[
  AuditScreenCase('HomeShell', () => const HomeShell()),
  AuditScreenCase('AccountingScreen', () => const AccountingScreen()),
  AuditScreenCase('AccountsScreen', () => const AccountsScreen()),
  AuditScreenCase('AmcScreen', () => const AmcScreen()),
  AuditScreenCase('ScanScreen', () => const ScanScreen()),
  AuditScreenCase('BillingScreen', () => const BillingScreen()),
  AuditScreenCase('ReturnScreen', () => const ReturnScreen()),
  AuditScreenCase('DirectSellReconciliationScreen', () => const DirectSellReconciliationScreen()),
  AuditScreenCase('DsCollectionScreen', () => const DsCollectionScreen()),
  AuditScreenCase('DsCancelBillScreen', () => const DsCancelBillScreen()),
  AuditScreenCase('DsAdvanceScreen', () => const DsAdvanceScreen()),
  AuditScreenCase('DsExpenseScreen', () => const DsExpenseScreen()),
  AuditScreenCase('DsReturnScreen', () => const DsReturnScreen()),
  AuditScreenCase('DueManagerScreen', () => const DueManagerScreen()),
  AuditScreenCase('EodWizardScreen', () => const EodWizardScreen()),
  AuditScreenCase('ProductImportScreen', () => const ProductImportScreen()),
  AuditScreenCase('ReportExportScreen', () => const ReportExportScreen()),
  AuditScreenCase('ExpenseScreen', () => const ExpenseScreen()),
  AuditScreenCase('InventoryScreen', () => const InventoryScreen()),
  AuditScreenCase('LicenseScreen', () => LicenseScreen(onLicensed: () {})),
  AuditScreenCase('InvoicePrintScreen', () => const InvoicePrintScreen()),
  AuditScreenCase('GrnImportScreen', () => const GrnImportScreen()),
  AuditScreenCase('GrnPaymentScreen', () => const GrnPaymentScreen()),
  AuditScreenCase('GrnScreen', () => const GrnScreen()),
  AuditScreenCase('RepairScreen', () => const RepairScreen()),
  AuditScreenCase('CustomReportBuilderScreen', () => const CustomReportBuilderScreen()),
  AuditScreenCase('ReportCenterScreen', () => const ReportCenterScreen()),
  AuditScreenCase('ReportsScreen', () => const ReportsScreen()),
  AuditScreenCase('AmcVisitsScreen', () => const AmcVisitsScreen()),
  AuditScreenCase('ServiceSettingsScreen', () => const ServiceSettingsScreen()),
  AuditScreenCase('SettingsScreen', () => const SettingsScreen()),
  AuditScreenCase('BackupScreen', () => const BackupScreen()),
  AuditScreenCase('SystemSpeedScreen', () => const SystemSpeedScreen()),
  AuditScreenCase('ChangePasswordScreen', () => const ChangePasswordScreen()),
  AuditScreenCase('StaffUsersScreen', () => const StaffUsersScreen()),
  AuditScreenCase('BooksDoctorScreen', () => const BooksDoctorScreen()),
  AuditScreenCase('UpdateInfoScreen', () => const UpdateInfoScreen()),
  AuditScreenCase('GrnPolicyScreen', () => const GrnPolicyScreen()),
  AuditScreenCase('UserGuideScreen', () => const UserGuideScreen()),
  AuditScreenCase('CloudSyncScreen', () => const CloudSyncScreen()),
  AuditScreenCase('VatScreen', () => const VatScreen()),
  AuditScreenCase('VendorLedgerScreen', () => const VendorLedgerScreen()),
  AuditScreenCase('WarrantyScreen', () => const WarrantyScreen()),
  // Every catalog destination gets a real widget test, including the three
  // screen-backed entries. The report runner itself is tested elsewhere.
  for (final d in reportCatalog)
    AuditScreenCase('report/${d.id}', () => d.run == null ? d.open!() : ReportTableScreen(def: d)),
];

late String _auditTicketNo;

Future<void> _settle(WidgetTester t, {int rounds = 6}) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _pumpScreen(WidgetTester t, Widget screen) async {
  // 390 x 844 logical pixels: a narrow phone, not a desktop-sized audit.
  t.view.physicalSize = const Size(390 * 2, 844 * 2);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(theme: kmeTheme(), home: screen));
  await _settle(t);
}

Future<void> _disposeScreen(WidgetTester t) async {
  await t.pumpWidget(const SizedBox.shrink());
  await t.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kme-screen-audit');
  DatabaseHelper.testPath = '${tmp.path}/audit.db';

  setUpAll(() async {
    await DatabaseHelper.instance.database;
    await VendorRepository().upsert(const Vendor(
      name: 'Audit Vendor',
      phone: '01700000000',
      company: 'Audit Company',
      duePayable: 100,
    ));
    _auditTicketNo = await RepairRepository().createTicket(
      clientName: 'Audit Client',
      clientPhone: '01811111111',
      productName: 'Audit Product',
      model: 'A-1',
      serial: 'AUDIT-SN-1',
      faultDesc: 'Audit fault',
      estParts: 100,
      estService: 200,
    );
  });

  tearDownAll(() async {
    CloudSyncEngine.instance.stop();
    await (await DatabaseHelper.instance.database).close();
  });

  setUp(() {
    // mobile_scanner has no Android implementation in flutter test. Mock its
    // platform contract so this audit renders the real ScanScreen UI without
    // claiming to test a physical camera.
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_scannerMethod, (call) async {
      if (call.method == 'state') return 1; // authorized
      if (call.method == 'start') {
        return <String, Object?>{
          'textureId': 1,
          'cameraDirection': 1, // back camera
          'size': <String, double>{'width': 100, 'height': 100},
          'numberOfCameras': 1,
          'currentTorchState': 0,
          'handlesCropAndRotation': true,
          'naturalDeviceOrientation': 'PORTRAIT_UP',
          'sensorOrientation': 90,
        };
      }
      return null;
    });
    for (final channel in [_scannerEvents, _scannerOrientationEvents]) {
      messenger.setMockMethodCallHandler(
        MethodChannel(channel.name, channel.codec),
        (call) async => null,
      );
    }
  });

  testWidgets('screen audit: application startup gate', (t) async {
    t.view.physicalSize = const Size(390 * 2, 844 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(const app.KmePosApp());
    await _settle(t);
    expect(find.byType(LicenseScreen), findsOneWidget, reason: 'an unlicensed fresh database should open LicenseScreen');
    expect(t.takeException(), isNull, reason: 'application startup gate threw');
    CloudSyncEngine.instance.stop();
    await _disposeScreen(t);
  });

  test('screen audit inventory covers every menu page and screen-backed report', () {
    final auditedTypes = <Type>{for (final c in _auditCases) c.build().runtimeType};
    for (final m in appMenus) {
      for (final e in m.items) {
        if (e.page != null) {
          final type = e.page!().runtimeType;
          expect(auditedTypes.contains(type), isTrue, reason: '${m.name}: ${e.label} (${type})');
        }
        if (e.report != null) {
          final d = reportCatalog.firstWhere((r) => r.id == e.report);
          if (d.run == null) {
            final type = d.open!().runtimeType;
            expect(auditedTypes.contains(type), isTrue, reason: '${m.name}: ${e.label} (${type})');
          }
        }
      }
    }
    for (final d in reportCatalog) {
      expect(_auditCases.any((c) => c.name == 'report/${d.id}'), isTrue, reason: 'missing report audit: ${d.id}');
    }
  });

  for (final c in _auditCases) {
    testWidgets('screen audit: ${c.name}', (t) async {
      await _pumpScreen(t, c.build());
      expect(find.byType(Scaffold), findsWidgets, reason: '${c.name} should render a Scaffold');
      expect(t.takeException(), isNull, reason: '${c.name} threw during open/render');
      await _disposeScreen(t);
    });
  }

  testWidgets('screen audit: vendor detail navigation', (t) async {
    await _pumpScreen(t, const VendorLedgerScreen());
    final vendor = find.textContaining('Audit Vendor').first;
    await t.ensureVisible(vendor);
    await t.tap(vendor);
    await _settle(t);
    expect(find.textContaining('বর্তমান পাওনা'), findsOneWidget, reason: 'vendor detail should open');
    expect(t.takeException(), isNull, reason: 'vendor detail threw during navigation/render');
    await _disposeScreen(t);
  });

  testWidgets('screen audit: repair detail navigation', (t) async {
    await _pumpScreen(t, const RepairScreen());
    final ticket = find.textContaining(_auditTicketNo).first;
    await t.ensureVisible(ticket);
    await t.tap(ticket);
    await _settle(t);
    expect(find.textContaining('Fault:'), findsOneWidget, reason: 'repair detail should open');
    expect(t.takeException(), isNull, reason: 'repair detail threw during navigation/render');
    await _disposeScreen(t);
  });

  final tabCases = <AuditScreenCase>[
    AuditScreenCase('Accounting', () => const AccountingScreen()),
    AuditScreenCase('Accounts', () => const AccountsScreen()),
    AuditScreenCase('AMC', () => const AmcScreen()),
    AuditScreenCase('EOD', () => const EodWizardScreen()),
    AuditScreenCase('VAT', () => const VatScreen()),
  ];
  final tabLabels = <String, List<String>>{
    'Accounting': ['Trial Balance', 'New Entry', 'Journal', 'Chart', 'Opening/Stock'],
    'Accounts': ['Ledger', 'Transfer', 'Opening', 'Cash Count'],
    'AMC': ['Contracts', 'Due Visits'],
    'EOD': ['১) খরচ', '২) ক্যাশ মিলান', '৩) চেক', '৪) লক'],
    'VAT': ['Rates', 'Payments to NBR'],
  };
  for (final c in tabCases) {
    testWidgets('screen audit tabs: ${c.name}', (t) async {
      await _pumpScreen(t, c.build());
      for (final label in tabLabels[c.name]!) {
        final tab = find.widgetWithText(Tab, label);
        expect(tab, findsOneWidget, reason: '${c.name}: missing tab $label');
        await t.ensureVisible(tab);
        await t.tap(tab);
        // Finish TabController's animation in fake time before using runAsync
        // for real SQLite work; mixing the clocks during a tap causes a false
        // negative animation assertion in widget tests.
        await t.pump(const Duration(milliseconds: 400));
        await t.pump();
        if (label == 'Opening/Stock') {
          // Opening/Stock starts several sequential SQLite reads. Let the
          // real operations finish and flush sqflite's synchronization timer
          // before the widget is disposed.
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
          await t.pump(const Duration(seconds: 11));
        }
        await _settle(t, rounds: label == 'Opening/Stock' ? 10 : 2);
        expect(t.takeException(), isNull, reason: '${c.name}: $label tab threw');
      }
      await _disposeScreen(t);
    });
  }
}
