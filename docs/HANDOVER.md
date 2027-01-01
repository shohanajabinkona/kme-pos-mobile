# KME POS Mobile — Handover / Closing Document

Read this first. It lets a new developer or AI agent understand the whole project and continue it.
Last updated: 2027-01-01. State: active parity branch; complete Flutter QA passed at code checkpoint `573f8ae` (run `53206015196`), but device/APK verification is not claimed and the licensed APK build still requires the `KME8_LICENSE_SECRET` repository secret. See `docs/PARITY_COMPARISON.md` for the binding owner policy and completed-work comparison log.

## 1. What this is
Android (Flutter/Dart, Material 3) port of the desktop **KME POS** (`kme_pos_2026_FINAL_v7_68.py`, Python/Tkinter/SQLite). Data is a **local SQLite database on the phone** (works offline). Owner: Shojib (Bangla/Banglish speaker; UI text is Bangla + English). Rule from the owner: desktop v7.68 is the baseline for logic, formulas, and calculations; correct APK-only logic and options are retained, and **no form, sub-form, window, module, or option may be removed**. See `docs/PARITY_COMPARISON.md` for differences and verification.

## 2. Repository layout
```
.github/workflows/qa.yml     tests (runs on push to qa/** and arena/**, or manually)
.github/workflows/build.yml  release APK (runs on push to main, or manually) + GitHub Release
kme_src/pubspec.yaml         dependencies
kme_src/assets/schema.sql    the REAL desktop schema (90 tables, indexes, triggers)
kme_src/assets/user_guide.md desktop user guide (shown in Help > User Guide)
kme_src/lib/                 app code (see section 4)
kme_src/test/                real-entry tests (section 6)
docs/                        this file + gap list
```
No `android/` folder is committed on purpose: CI runs `flutter create --platforms=android --org com.kmesoftware kme_pos_mobile` and copies `kme_src/{pubspec.yaml,assets,lib,test}` into it. build.yml also raises compileSdk to 36, sets minSdk 23 and adds the CAMERA permission.

## 3. Hard facts about the working environment (important)
- The cloud workspace used to write this has **no Flutter/Dart and cannot reach pub.dev**. Compile, analyze and tests run **only in GitHub Actions**. Work on the current Arena branch, push that branch, and watch its QA run; do not switch branches or claim a release build from a QA run.
- A full QA run takes 10–15 minutes. Actions need a working GitHub billing/spending limit (a failed payment once blocked all runs).
- Secrets: repo secret `KME8_LICENSE_SECRET` is required for the release build (license key checking, same value as the desktop build). **Never write secrets or the default admin password into any file.** The admin password is stored only as a hash in code and is changeable in Settings.
- Never commit APKs into git; they go to GitHub Releases.

## 4. Code map (`kme_src/lib`)
| Folder | What it holds |
|---|---|
| `main.dart`, `license/` | startup + hourly KME8 license re-check (Android ID), License/Renew screen; cloud sync starts only for a valid license |
| `db/database_helper.dart` | opens SQLite, runs `schema.sql` on first run, WAL + `temp_store=MEMORY`; `DatabaseHelper.testPath` redirects to a temp file in tests |
| `home/` | `app_menu.dart` = desktop menu bar as an in-app menu (every entry opens a screen or a report, permission-checked) + command palette; `home_shell.dart` |
| `common/` | `kme_theme.dart` (desktop colours), `draggable_fab.dart` (floating "Add item" style button, position saved in `meta` fab_x/fab_y), `date_range.dart` (From–To bar used by every search), `ledger.dart` (`logLedger` = desktop `kme_log_ledger` -> `transaction_ledger`) |
| `billing/` | POS cart/checkout (`sale_repository`), returns, store credit |
| `inventory/` | products, batches (FIFO), demo stock |
| `purchase/` | GRN entry, **GRN import from PDF/Excel/CSV** (`grn_import*`), **GRN-wise vendor payment** (`grn_payment*`) |
| `vendor/` | vendor list/ledger |
| `due/`, `expense/`, `repair/`, `warranty/`, `amc/`, `service/`, `membership/` | the matching desktop modules |
| `direct_sell/` | Direct Sell (isolated mode): channels, collections, returns, expenses, advances, and **Reconciliation** (`direct_sell_reconciliation_*`) |
| `accounting/`, `accounts/`, `vat/` | General Ledger (`gl_repository.postWithExecutor`), accounts/contra, VAT |
| `reports/` | 50-report catalog (`report_catalog.dart`), report centre, custom report builder, PDF/Excel export |
| `printing/` | A4 / 80mm / 58mm documents (`doc_spec*`), invoice print by date range, PDF save, WhatsApp share |
| `eod/` | End-of-Day wizard |
| `staff/` | users, roles, 19 permission keys (`kmePermissions`), switch user, lock admin |
| `settings/` | settings, admin password change, verified SQLite backup/restore/share, License/Renew routing, System Speed maintenance |
| `excel_io/` | product import template (12 headings), xlsx read/write helpers |
| `barcode/` | camera scanning (mobile_scanner) for billing/GRN/stock/serials |
| `tools/` | GRN policy, User Guide, Books Doctor, Update From File, Cloud Sync screen + `CloudSyncRepository` |
| `sync/sync_engine.dart` | cloud sync engine (section 7) |

Pattern used everywhere: a `*_repository.dart` (all SQL + business rules, unit-testable, no UI) and a `*_screen.dart` (UI only). Keep it that way.

## 5. Database
- `assets/schema.sql` was extracted from the desktop source; column names/types match the desktop so a desktop DB and the mobile DB are compatible, and cloud sync works table-by-table.
- 90 tables. Main groups: **sales** (`sales`, `sales_details`, `sales_returns`, `sales_return_items`, `quotations`, `store_credits`), **stock** (`products`, `product_batches` FIFO, `product_serials`, `product_barcodes`, `price_history`, `kme_warehouses`, `kme_wh_stock`), **purchase** (`grn_header`, `grn_items`, `grn_payments`, `purchases`, `vendors`, `vendor_ledger`, `kme_vendor_credits`), **customers/due** (`clients`, `customer_due_collections`, `party_due_rollup` + triggers), **accounting** (`kme_gl_accounts`, `kme_gl_journal`, `kme_gl_line`, `transaction_ledger`, `account_transfers`, `account_opening_balances`, VAT tables `kme_vat_*`, `kme_doc_vat`), **expenses**, **warranty/service** (`kme_warranty`, `service_*`, `amc_*`), **Direct Sell** (`direct_sell_*`, `kme_ds_return_effects`), **EOD** (`day_closes`, `eod_*`, `kme_cash_*`), **staff** (`staff_users`), **misc** (`meta` key/value settings, `audit_log`, `sys_security` license).
- Conventions: money is REAL; dates are `YYYY-MM-DD` text; settings live in `meta(key,value)`.
- Mobile live DB: `getApplicationDocumentsDirectory()/kme_pos.db` (normally an app-private Android files directory). Manual backups are timestamped `.db` files under `kme_backups/` in that same documents directory; restore safety copies use `pre_restore_...db`. `BackupRepository` uses SQLite `VACUUM INTO` online snapshots, read-only integrity/schema checks and read-back queries—never a live WAL file copy. Export/Email uses Android share sheet; there is no automatic daily backup or SMTP password flow.

### Rules that are easy to get wrong
- **Direct Sell (DS)**: bills have `sale_mode='DIRECT_SELL'`, never touch stock, and their money stays in isolated `direct_sell_*` tables until a **Reconciliation** is posted. Posting (a) stamps `ds_recon_period` on bills/collections/returns/expenses/advances, (b) books one GL journal (`DSRECON`, plug account 1230), (c) creates one **DS_RECON GRN per sold item** (vendor, rate, warranty, paid) with `product_batches.qty_remaining=0` and no stock change (cost goes to 5110), (d) applies **return effects**: `VENDOR` = purchase-return credit against the earlier GRN (`grn_payments` method `Due`, ref `RETURN-CREDIT`; any over-paid excess -> `kme_vendor_credits`), `STOCK` = new batch back to main stock, `DAMAGED` = nothing; summary in `kme_ds_return_effects`.
- **Vendor payment is always GRN-wise** (`GrnPaymentRepository.payFifo`): oldest GRN first, one `grn_payments` row each, recalculates header paid/due/status, vendor ledger + `vendors.due_payable`, GL Dr 2210 / Cr cash-bank, `GRN_PAYMENT` ledger row. A payment made at GRN creation also writes `grn_payments`.
- **Warranty**: vendor clock starts at purchase date, customer clock at sale date, tracked separately (`kme_warranty`, `product_serials`).
- **GL**: every journal must balance; use `GlRepository.postWithExecutor(txn, ...)` inside the same transaction as the document.
- **sqflite**: never use the shared connection inside `db.transaction` (deadlock) — load anything you need *before* the transaction and pass the `txn`.
- Every new document write should also log `logLedger(...)` like the desktop does.

## 6. Tests (the real-entry rule)
The owner's rule: **every form is tested with real entries through the real repositories/screens, checking it saves, balances, and is bug-free.** `kme_src/test/*_test.dart`: forms, billing, GRN (+ payments + import from Excel/CSV/real PDF), DS money, DS reconciliation (+ purchase panel + return effects), accounts, GL, EOD, staff, menu, print/find, date filters, floating button, tools, sync. The CI job runs the complete suite; do not hard-code a test count in this handover.
Test patterns that avoid hangs: use `sqflite_common_ffi` with `DatabaseHelper.testPath`; open/seed the DB with `t.runAsync` *before* pumping widgets; use a `settle` helper (real delay + pump); tall test surface; call a button's `onPressed!()` when a tap misses; pump `SizedBox.shrink()` + 1s at the end to dispose tickers; dispose controllers in `State.dispose`.

`kme_src/test/real_entry_service_screens_test.dart` extends this rule to the remaining Inventory edit, AMC contract/payment/visit, Repair intake/detail/stock-part, Accounting journal/opening/stock-take, and Billing manual-scanner windows. These tests enter through the real widgets and read the resulting SQLite rows; only the scanner platform contract is mocked, not the manual-entry or save logic.

`backup_restore_test.dart` proves retrieval with real SQLite: an independently opened saved backup returns its marker, live changes are replaced by `.db` and ZIP restores, the pre-restore safety copy retains the later state, and corrupt input is refused. Its widget flow uses an immediate repository double only to avoid fake-async plugin deadlocks; the real data proof is the plain SQLite test. `license_expiry_test.dart` covers inclusive expiry, wrong device/signature/date, startup Renew, successful renewal, and hourly expiry while running. `system_speed_test.dart` exercises real stats, query plans, optimize and integrity read-back.

The focused Direct Sell coverage in `ds_money_test.dart`, `ds_purchase_test.dart`, `ds_recon_test.dart`, and `ds_recon_screen_test.dart` additionally exercises stale collection/return writes, duplicate reconciliation refusal, return-line identity, proposal snapshots, and real reconciliation-screen GRN/GL read-back. `store_credit_isolation_test.dart` is a focused probe for the separate phone/store-credit follow-on, not a claim that the whole follow-on or desktop parity is complete.

## 7. Cloud sync
`lib/sync/sync_engine.dart` ports the desktop `kme_cloud_sync.py` wire protocol (server: `KME_Cloud_Server`, Flask, `/api/device/register`, `/api/sync/push`, `/api/sync/pull`, `/api/status`).
- SQLite triggers (`_sync_trg_*`) queue each insert/update/delete into `_sync_outbox`; a 10 s timer (app open) pushes, then pulls other counters' changes (`_sync_state.pulled_seq`).
- Counter columns (`products.stock`, `product_batches.qty_remaining`, `clients.due_amount`, `vendors.due_payable`, …) travel as **deltas**; each counter's ids start at `device_no × 10⁹`.
- Only shared `meta` settings sync (company_/invoice_/vat_ … prefixes). `cloud_*` keys, licence, caches and summaries are local-only.
- Config in `meta`: `cloud_server`, `cloud_tenant`, `cloud_device_no`, `cloud_token`, `cloud_enabled`. HTTPS only.
- Verified only against an in-memory fake server (`test/sync_test.dart`) and trigger install on the real schema. **Not yet tried against a live server.** Needs SQLite JSON1 (older Android versions may lack it). No background (app-closed) sync yet.

## 8. Needs a human on a real phone (CI cannot check)
Camera barcode scanning · WiFi/Bluetooth printers (A4/80mm/58mm) · WhatsApp/share sheet · PDF save/share on device · real file picking and the exact Android documents path · live cloud sync · very old Android versions.

## 9. Open / next work
- Completed at `573f8ae` (QA `53206015196`): real manual mobile backup/restore with `.db`/ZIP retrieval proof, safety snapshots and corrupt-input refusal; License/Renew startup + hourly expiry behavior; real Backup/System Speed destinations; narrow 390 × 844 layout fixes; restore refuses symlinked live-database selection. Physical Android path, file picker/share sheet and licensed APK still need device verification.
- Focused Direct Sell entry/snapshot probes and real-widget SQLite read-back were added in `ds_money_test.dart`, `ds_purchase_test.dart`, `ds_recon_test.dart`, and `ds_recon_screen_test.dart`; complete QA passed at `cee148b` (run `53184816291`). The separate store-credit isolation follow-on is not claimed complete. Desktop-source comparison is still required for the upper-bound backlog rule and empty-purchase semantics; physical-device and licensed-APK verification remain pending.
- Completed: `daily_income`, `pnl`, and `item_profit` now use the v7.68 calculation paths, with fixtures in `kme_src/test/financial_reports_parity_test.dart` and comparison notes in `docs/PARITY_COMPARISON.md`. The three screen-backed catalog entries remain intentional, not missing reports.
- Completed: the real-widget open/render audit for all registered screens, all 50 report destinations, detail navigation, and tabbed screens is in `kme_src/test/screen_audit_test.dart`; findings and device limits are recorded in `docs/SCREEN_AUDIT.md`.
- Completed: the additional real-entry screen/SQLite coverage listed in section 6 passed with the complete QA suite at code checkpoint `7c4f182` (run `53157665360`). Inventory edits now update existing product rows instead of deleting/reinserting them, preserving metadata and sales history.
- Release blocker: add `KME8_LICENSE_SECRET` under GitHub Settings > Secrets and variables > Actions, then rerun the APK workflow. No licensed APK or GitHub Release has been produced yet; cancelled build checks are not successful builds.
- Real-device fixes and background sync (WorkManager) remain separate from logic parity.
- `docs/GAP_LIST_desktop_vs_mobile.md` is historical; use `docs/PARITY_COMPARISON.md` for current decisions and do not treat old missing-feature claims as permission to remove APK options.

## 10. How to continue (checklist)
1. Read the matching desktop v7.68 function and record the comparison in `docs/PARITY_COMPARISON.md` before changing logic, formula, or calculation.
2. Preserve every existing form, sub-form, window, module, and option. APK-only correct behavior is retained and labelled as an enhancement.
3. Repository first, then any required screen work, then a real-entry test in `kme_src/test`.
4. Work only on the current session branch `arena/7d24b737-kme-pos-mobile`; push that branch and wait for QA to pass.
5. Do not claim local Flutter tests, device verification, or an APK build unless those checks actually ran. Batch work and build once when a release is requested.
