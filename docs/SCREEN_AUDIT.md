# KME POS Mobile — screen open/render audit

Last updated: 2027-01-01 (UTC)  
Branch: `arena/7d24b737-kme-pos-mobile`

## Scope

`kme_src/test/screen_audit_test.dart` is a real-widget smoke audit, run by the normal GitHub Flutter QA workflow. It opens screens with the real SQLite schema and checks for widget exceptions. It does not replace the real-entry form tests or claim physical-device verification.

Coverage includes:

- Application shell and startup: `HomeShell`, `KmePosApp` startup gate, and `LicenseScreen` (including License/Renew routing).
- Billing and stock: `BillingScreen`, `ReturnScreen`, `ScanScreen`, `InventoryScreen`, `DueManagerScreen`, `ExpenseScreen`, `VendorLedgerScreen`, `GrnScreen`, `GrnImportScreen`, `GrnPaymentScreen`, and `ProductImportScreen`.
- Service and warranty: `RepairScreen`, `AmcScreen`, `AmcVisitsScreen`, `ServiceSettingsScreen`, and `WarrantyScreen`.
- Direct Sell: `DirectSellReconciliationScreen`, `DsCollectionScreen`, `DsReturnScreen`, `DsExpenseScreen`, and `DsAdvanceScreen`.
- Accounting and settings: `AccountingScreen`, `AccountsScreen`, `VatScreen`, `SettingsScreen`, `BackupScreen`, `SystemSpeedScreen`, `ChangePasswordScreen`, `StaffUsersScreen`, and `CloudSyncScreen`.
- Reports and tools: `ReportCenterScreen`, `CustomReportBuilderScreen`, `ReportsScreen`, `InvoicePrintScreen`, `ReportExportScreen`, `BooksDoctorScreen`, `UpdateInfoScreen`, `GrnPolicyScreen`, and `UserGuideScreen`.
- Every one of the 50 report catalog destinations, including the screen-backed `dashboard`, `warranty_mgmt`, and `ds_recon` entries.
- Vendor and Repair detail views, opened through their real parent-screen navigation.
- Every tab of `AccountingScreen`, `AccountsScreen`, `AmcScreen`, `EodWizardScreen`, and `VatScreen`.

The test also has an inventory assertion that every page/report registered in `appMenus` has corresponding audit coverage. No screen, form, window, module, or option was removed.

## Findings fixed during the audit

- `AccountingScreen`, `AmcScreen`, and `VatScreen` created `TabController`s without disposing them. Added the missing `dispose()` calls; this prevents active-ticker leaks when leaving those screens.
- The Repair ticket detail header could overflow on a narrow screen. Changed that header to a wrapping layout while retaining the same text and Add part action.
- The scanner audit initially failed because `flutter test` has no Android camera implementation. Added test-only method/event-channel mocks with a valid fake view configuration. This verifies the real `ScanScreen` UI without claiming a physical-camera test; production scanner code was not changed for the mock.
- The Opening/Stock tab test now waits for its real SQLite suggestion reads and flushes the test synchronization timer before disposal.
- The full registered-screen audit now runs at **390 × 844 logical pixels**. It found and fixed narrow EOD header/tab/control overflow and Custom Report Builder overflow; HomeShell uses two columns on narrow phones. No menu/form option was removed.
- BackupScreen and SystemSpeedScreen are real destinations, not Settings redirects. License/Renew opens the actual activation/renewal screen.

## Real-entry expansion (code checkpoint `7c4f182`)

`kme_src/test/real_entry_service_screens_test.dart` adds real-widget entry and SQLite read-back coverage for the remaining service windows:

- Inventory product editing, including preservation of APK-only metadata and sales history.
- AMC contract creation with an advance, payment receipt, and visit completion.
- Repair ticket intake, work/detail saving, and adding a stock part with FIFO stock consumption and derived totals.
- Accounting manual journal posting, opening balances, and a stock-take variance.
- Billing manual scanner entry through the real scanner window, cart, checkout, and sale read-back.

The new tests use a 390-logical-pixel-wide test surface. The scanner test mocks only the `mobile_scanner` Android platform contract; it does not claim a physical-camera test. The code checkpoint passed the complete QA suite in run `53157665360`.

## Verification and limits

The audit is part of `.github/workflows/qa.yml`; code checkpoint `5e1c4ac` passed the complete suite in QA run `53205172053`, including the 390 × 844 screen audit, real SQLite backup/restore tests, license startup/hourly expiry tests, and System Speed SQLite tests. See the branch's latest run for subsequent documentation-only checkpoints.

Still requiring device/integration verification: physical camera scanning, Android ID/license hardware behavior, printers, PDF/share sheets, real file picking, the actual Android documents path, live cloud sync, and APK installation. Direct Sell/store-credit isolation remains a separate focused logic audit. These limits are intentional; a green widget smoke test is not a claim that every device action works.
