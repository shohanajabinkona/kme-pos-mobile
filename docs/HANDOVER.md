# KME POS Mobile — Handover / Closing Document

Read this first. It lets a new developer or AI agent understand the whole project and continue it.
Last updated: 2026-12-31. State: all planned work finished; 48 automated tests pass; one release APK built.

## 1. What this is
Android (Flutter/Dart, Material 3) port of the desktop **KME POS** (`kme_pos_2026_FINAL_v7_69.py`, Python/Tkinter/SQLite, ~40k lines). Data is a **local SQLite database on the phone** (works offline). Owner: Shojib (Bangla/Banglish speaker; UI text is Bangla + English). Rule from the owner: **the mobile app must behave exactly like the desktop** (same forms, same logic, same reports, same accounting).

## 2. Repository layout
```
.github/workflows/qa.yml     tests (runs on push to qa/**, or manually)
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
- The cloud workspace used to write this has **no Flutter/Dart and cannot reach pub.dev**. Compile, analyze and tests run **only in GitHub Actions**. Workflow: `git push origin qa/real-entry` -> watch the QA run -> fix -> merge to `main` (which builds the APK).
- A full QA run takes 10–15 minutes. Actions need a working GitHub billing/spending limit (a failed payment once blocked all runs).
- Secrets: repo secret `KME8_LICENSE_SECRET` is required for the release build (license key checking, same value as the desktop build). **Never write secrets or the default admin password into any file.** The admin password is stored only as a hash in code and is changeable in Settings.
- Never commit APKs into git; they go to GitHub Releases.

## 4. Code map (`kme_src/lib`)
| Folder | What it holds |
|---|---|
| `main.dart`, `license/` | startup gate: KME8 license check (Android ID), starts the cloud sync engine |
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
| `settings/` | settings, admin password change |
| `excel_io/` | product import template (12 headings), xlsx read/write helpers |
| `barcode/` | camera scanning (mobile_scanner) for billing/GRN/stock/serials |
| `tools/` | GRN policy, User Guide, Books Doctor, Update From File, Cloud Sync screen + `CloudSyncRepository` |
| `sync/sync_engine.dart` | cloud sync engine (section 7) |

Pattern used everywhere: a `*_repository.dart` (all SQL + business rules, unit-testable, no UI) and a `*_screen.dart` (UI only). Keep it that way.

## 5. Database
- `assets/schema.sql` was extracted from the desktop source; column names/types match the desktop so a desktop DB and the mobile DB are compatible, and cloud sync works table-by-table.
- 90 tables. Main groups: **sales** (`sales`, `sales_details`, `sales_returns`, `sales_return_items`, `quotations`, `store_credits`), **stock** (`products`, `product_batches` FIFO, `product_serials`, `product_barcodes`, `price_history`, `kme_warehouses`, `kme_wh_stock`), **purchase** (`grn_header`, `grn_items`, `grn_payments`, `purchases`, `vendors`, `vendor_ledger`, `kme_vendor_credits`), **customers/due** (`clients`, `customer_due_collections`, `party_due_rollup` + triggers), **accounting** (`kme_gl_accounts`, `kme_gl_journal`, `kme_gl_line`, `transaction_ledger`, `account_transfers`, `account_opening_balances`, VAT tables `kme_vat_*`, `kme_doc_vat`), **expenses**, **warranty/service** (`kme_warranty`, `service_*`, `amc_*`), **Direct Sell** (`direct_sell_*`, `kme_ds_return_effects`), **EOD** (`day_closes`, `eod_*`, `kme_cash_*`), **staff** (`staff_users`), **misc** (`meta` key/value settings, `audit_log`, `sys_security` license).
- Conventions: money is REAL; dates are `YYYY-MM-DD` text; settings live in `meta(key,value)`.

### Rules that are easy to get wrong
- **Direct Sell (DS)**: bills have `sale_mode='DIRECT_SELL'`, never touch stock, and their money stays in isolated `direct_sell_*` tables until a **Reconciliation** is posted. Posting (a) stamps `ds_recon_period` on bills/collections/returns/expenses/advances, (b) books one GL journal (`DSRECON`, plug account 1230), (c) creates one **DS_RECON GRN per sold item** (vendor, rate, warranty, paid) with `product_batches.qty_remaining=0` and no stock change (cost goes to 5110), (d) applies **return effects**: `VENDOR` = purchase-return credit against the earlier GRN (`grn_payments` method `Due`, ref `RETURN-CREDIT`; any over-paid excess -> `kme_vendor_credits`), `STOCK` = new batch back to main stock, `DAMAGED` = nothing; summary in `kme_ds_return_effects`.
- **Vendor payment is always GRN-wise** (`GrnPaymentRepository.payFifo`): oldest GRN first, one `grn_payments` row each, recalculates header paid/due/status, vendor ledger + `vendors.due_payable`, GL Dr 2210 / Cr cash-bank, `GRN_PAYMENT` ledger row. A payment made at GRN creation also writes `grn_payments`.
- **Warranty**: vendor clock starts at purchase date, customer clock at sale date, tracked separately (`kme_warranty`, `product_serials`).
- **GL**: every journal must balance; use `GlRepository.postWithExecutor(txn, ...)` inside the same transaction as the document.
- **sqflite**: never use the shared connection inside `db.transaction` (deadlock) — load anything you need *before* the transaction and pass the `txn`.
- Every new document write should also log `logLedger(...)` like the desktop does.

## 6. Tests (the real-entry rule)
The owner's rule: **every form is tested with real entries through the real repositories/screens, checking it saves, balances, and is bug-free.** `kme_src/test/*_test.dart` (48 tests): forms, billing, GRN (+ payments + import from Excel/CSV/real PDF), DS money, DS reconciliation (+ purchase panel + return effects), accounts, GL, EOD, staff, menu, print/find, date filters, floating button, tools, sync.
Test patterns that avoid hangs: use `sqflite_common_ffi` with `DatabaseHelper.testPath`; open/seed the DB with `t.runAsync` *before* pumping widgets; use a `settle` helper (real delay + pump); tall test surface; call a button's `onPressed!()` when a tap misses; pump `SizedBox.shrink()` + 1s at the end to dispose tickers; dispose controllers in `State.dispose`.

## 7. Cloud sync
`lib/sync/sync_engine.dart` ports the desktop `kme_cloud_sync.py` wire protocol (server: `KME_Cloud_Server`, Flask, `/api/device/register`, `/api/sync/push`, `/api/sync/pull`, `/api/status`).
- SQLite triggers (`_sync_trg_*`) queue each insert/update/delete into `_sync_outbox`; a 10 s timer (app open) pushes, then pulls other counters' changes (`_sync_state.pulled_seq`).
- Counter columns (`products.stock`, `product_batches.qty_remaining`, `clients.due_amount`, `vendors.due_payable`, …) travel as **deltas**; each counter's ids start at `device_no × 10⁹`.
- Only shared `meta` settings sync (company_/invoice_/vat_ … prefixes). `cloud_*` keys, licence, caches and summaries are local-only.
- Config in `meta`: `cloud_server`, `cloud_tenant`, `cloud_device_no`, `cloud_token`, `cloud_enabled`. HTTPS only.
- Verified only against an in-memory fake server (`test/sync_test.dart`) and trigger install on the real schema. **Not yet tried against a live server.** Needs SQLite JSON1 (older Android versions may lack it). No background (app-closed) sync yet.

## 8. Needs a human on a real phone (CI cannot check)
Camera barcode scanning · WiFi/Bluetooth printers (A4/80mm/58mm) · WhatsApp share · PDF save/share on device · live cloud sync · very old Android versions.

## 9. Open / next work
- Cash / AMC / other transaction-ledger types; blocking entries on a closed day.
- Client opening balances + full client form; stock item form with warranty (partly covered).
- Real-device fixes from the first field test; background sync (WorkManager).
- Full list of desktop features vs mobile: `docs/GAP_LIST_desktop_vs_mobile.md`.

## 10. How to continue (checklist)
1. Read the matching desktop function first (`kme_pos_2026_FINAL_v7_69.py`) — copy its rules exactly.
2. Design/check the screen (must scroll vertically; search forms need a From–To date range; tables must align header/data).
3. Repository first, then screen, then a real-entry test in `kme_src/test`.
4. `git push origin qa/real-entry`; wait for the QA run to be green.
5. Only then merge to `main`; the push builds the APK and publishes it to GitHub Releases.
6. Do not rebuild APKs repeatedly — batch work, test, build once.
