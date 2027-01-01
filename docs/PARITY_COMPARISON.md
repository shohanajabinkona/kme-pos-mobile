# KME POS Mobile — parity decisions and completed-work log

Last updated: 2027-01-01 (UTC)  
Branch: `arena/7d24b737-kme-pos-mobile`  
Current desktop reference: `kme_pos_2026_FINAL_v7_68.py`

## Owner policy (binding for this branch)

- Completed work is preserved; do not revert it or redo it merely because an older document says it is missing.
- Desktop v7.68 is the reference for **logic, formulas, and calculations**.
- If an APK rule is correct and useful but is not present in desktop v7.68, retain the APK rule and label it as an APK enhancement. Do not remove it just to force a textual match.
- **No form, sub-form, window, module, or option may be removed.** This policy does not authorize UI removal.
- Every intentional logic difference must record its file/location, reason, and verification in this document.
- A green CI run is evidence for the tested tree only; it is not a claim of device testing, APK building, or complete desktop parity.

Bangla summary: desktop `7.68.py` হবে logic/formula/calculation-এর baseline; APK-এর সঠিক বাড়তি logic ও option রাখা যাবে, কিন্তু কোনো form/window/module/option বাদ দেওয়া যাবে না। করা change ও তার location documents-এ থাকবে।

## Comparison of decisions made so far

Paths below are relative to `kme_src/` unless they name a document or commit.

| Area | Desktop v7.68 reference | APK/current implementation | Decision and reason | Location | Verification |
|---|---|---|---|---|---|
| Due-receipt GL | `kme_post_due_gl` parses split tenders, sends an unparsed paid residual to `1220`, debits discount to `5210`, and credits `1210` for paid + discount. | The same split/residual/discount/AR rules are now used for manager collections and checkout old-due receipts. A rejected journal rolls back the mobile collection/checkout; `auto_post_gl` is honored. | Adopt desktop calculation; retain mobile's atomic failure handling. No checkout validation was weakened. | `lib/due/due_repository.dart`, `lib/billing/sale_repository.dart`, `lib/accounting/gl_repository.dart` | Flutter QA run `53143520042` passed; new `due_gl_parity_test.dart` covers split, residual, discount, auto-post setting, and rollback. |
| Payment labels/channels | `kme_pay_acct` and `kme_normalize_channel` normalize cash-like and localized labels before choosing `1110`/`1120`. | The APK now uses the same canonical alias rules, including the Cash/Nagad distinction, for GL mapping and split parsing. | Adopt desktop normalization; do not remove any channel. | `lib/accounts/accounts_repository.dart`, `lib/accounting/gl_repository.dart` | Pure regression assertions in `due_gl_parity_test.dart`; QA passed. |
| Opening-balance due rollup | Capped opening allocations are added back to invoice-live due, then remaining opening is added by client sync. | APK retains the same formula. | No double-count fix was made because the direct probe did not show one. | `lib/common/party_due.dart`, desktop `kme_live_due_balance` / `kme_sync_client_due` | SQLite probe: opening 100 + invoice 80 gives totals 180; opening-only 20 gives 160; invoice-only 20 gives 160; mixed 20+20 gives 140. |
| EOD cash over | Desktop writes a signed negative contra-expense/payment for cash over; its ordinary amount guard can reject that sign. | APK retains the signed contra-expense calculation, with a narrow schema exception only for identified `AUTO_RECONCILE` cash-over rows and their matching payment. Ordinary negative amounts remain refused. Database schema version is 3 so existing v2 databases reinstall the guarded triggers. | Keep the APK-safe implementation of the desktop sign convention; do not weaken ordinary amount validation. | `assets/schema.sql`, `lib/db/database_helper.dart`, `lib/eod/eod_repository.dart` | SQLite guard probe and Flutter QA run `53143976710` passed; main/DS, idempotency, isolation, and ordinary-guard tests added. |
| Accounts opening-balance channels / vendor balances | Presence of every APK-only opening-balance/channel/vendor option in v7.68 was not established by this audit. | Existing APK opening-balance and vendor-related behavior is retained. No Accounts form or option was removed. | Treat as APK functionality to preserve unless a separate, explicitly verified calculation change is requested. | `lib/accounts/accounts_screen.dart`, `lib/accounts/accounts_repository.dart`, `lib/accounting/gl_opening_repository.dart` | No UI change in this pass; retain for product review. |
| Direct Sell entry isolation / reconciliation snapshots | The desktop v7.68 source file is not present in this checkout, so no textual parity conclusion is claimed. | Added transaction-time collection/return revalidation, `sales_details`-id return tracking, proposal-scoped return quantities, stale/duplicate reconciliation refusal, finite-amount checks, and a phone-required overpayment guard. Later returns on an already reconciled bill remain available for a later reconciliation; empty purchase lists remain supported for manually costed/non-stocked proposals. These are APK safety/consistency safeguards, not a claim of desktop parity. | Retain the safeguards and record the remaining desktop comparison separately. The upper-bound backlog rule and empty-purchase semantics are not changed without the desktop source. The store-credit isolation follow-on remains separate. | `lib/direct_sell/ds_money_repository.dart`, `lib/direct_sell/direct_sell_reconciliation_repository.dart`, `lib/billing/checkout_settlement.dart`, `lib/billing/store_credit_repository.dart` | Focused repository/widget/SQLite tests and complete Flutter QA run `53184816291` passed at `cee148b`; physical-device and desktop-source verification remain pending. |
| `daily_income` | `kme_compute_daily_income` reports invoice sales, immediate payments, due recoveries, delivered-service receipts, cash refunds, expenses, and net cash surplus. | `_runDailyIncome` now produces the desktop cash/income rows and summary, including recognized split-tender fallback and the `rollup_v2` KPI path with direct-table fallback. The report keeps its catalog entry and date filter; its table uses the desktop particulars/details/amount structure. | Adopt the desktop cash formulas. Use the actual invoice count rather than the desktop's payment-group count; this is a recorded APK correctness improvement, not a removed option. | `lib/reports/report_catalog.dart` (`_runDailyIncome`, `_dailyRollupKpis`); `test/financial_reports_parity_test.dart` | Fixture: inflow 410.00, surplus 290.00; direct and materialized KPI paths agree. Flutter QA run `53146216762` passed. |
| `pnl` | `_kme_compute_profit_and_loss_uncached` plus Direct Sell, AMC, and tax wrappers: FIFO sold/returned cost, legacy JSON fallback, service revenue/parts, due discounts, and recorded tax adjustments. | `_runPnl` now assembles those calculations and adjustment rows in desktop order. It reads existing tables only; it does not post journals or capture VAT. The report retains its catalog entry/date filter and uses the desktop account/details/amount structure. | Adopt the desktop formulas; no report option was removed. VAT is deducted from P&L when present, so the older real-checkout fixture now asserts `-76.98`, not `-70.00`. | `lib/reports/report_catalog.dart` (`_runPnl`, `_dsReconTotals`, `_outputVat`, `_taxAdjustments`); `test/financial_reports_parity_test.dart`, `test/reports_test.dart`, `test/audit_flow_test.dart` | Fixture: net product sales 200.00, actual FIFO COGS 80.00, gross profit 390.00, final net profit 557.00. Flutter QA run `53146216762` passed. |
| `item_profit` | `kme_items_in_range`: detail-backed FIFO aggregation, legacy JSON fallback, ex-VAT sales, original-invoice/product-cost fallback, and return reversal. | `_runItemProfit` now includes all of those sources and return adjustments while retaining the seven item-profit columns and the existing report entry. | Adopt the desktop calculation; retain the APK report's existing title and options. | `lib/reports/report_catalog.dart` (`_runItemProfit`); `test/financial_reports_parity_test.dart` | Fixture row after legacy sale and return: qty 2, sales 195.00, FIFO cost 80.00, profit 115.00, margin 59.0%. Flutter QA run `53146216762` passed. |

## Real-entry fixes recorded in this pass

- **Product edit preservation** — `lib/inventory/product_repository.dart`: existing product codes are updated instead of inserted with SQLite `REPLACE`. The old delete/reinsert behavior could erase APK-only metadata and conflict with the sales-history delete guard. New codes are still inserted normally; no form or option was removed. Verified by the real Inventory edit/screen test in `test/real_entry_service_screens_test.dart`, including retained category, barcode, tax/serial settings, and sales details. Code checkpoint `7c4f182`, QA run `53157665360`.
- **Remaining screen entries** — `test/real_entry_service_screens_test.dart`: real-widget/SQLite coverage now includes AMC contract/payment/visit, Repair intake/detail/stock-part, Accounting manual journal/opening/stock-take, and Billing manual-scanner checkout. Stable keys were added to existing Accounting and Repair controls without changing their behavior. The same QA run passed; physical camera, printer, share/file-picker, live-sync, and device/APK verification remain explicitly unverified.

### Direct Sell focused entry and isolation coverage

- `lib/direct_sell/ds_money_repository.dart`: collection and return writes now re-read live database state inside their transactions, reject stale/invalid quantities, and track returns by `sales_details` id (with a legacy-name fallback). This prevents a stale screen from over-collecting or over-returning and keeps duplicate product lines independent.
- `lib/direct_sell/direct_sell_reconciliation_repository.dart`: posting refuses a proposal whose rows were already stamped or are missing, rejects non-finite reconciliation amounts, and limits purchase return quantities to the proposal's return IDs. A later return remains for a later proposal rather than silently changing an open snapshot.
- `kme_src/test/ds_money_test.dart`, `ds_purchase_test.dart`, `ds_recon_test.dart`, and `ds_recon_screen_test.dart`: added stale-write, duplicate-post, return-identity, snapshot, real-widget, GRN, and balanced-GL read-back coverage. The earlier report fixtures and completed report parity work were not changed.
- `lib/billing/checkout_settlement.dart` and `store_credit_repository.dart`: the phone-required overpayment safeguard is covered separately; it is not presented as completion of the earlier store-credit isolation follow-on or as a desktop-parity claim.
- Final tree `cee148b`: complete Flutter analyzer/test QA run `53184816291` passed. APK run `53184816327` failed at the existing missing `KME8_LICENSE_SECRET` check; no release is claimed.

## Completed-work log

The following commits are retained on the current branch. Earlier commits are historical checkpoints; each listed CI run verifies its respective tree, not every historical commit independently.

| Commit | Work recorded |
|---|---|
| `cee148b` | Final Direct Sell safety/snapshot tree with focused repository, widget, SQLite, and isolation coverage; complete QA run `53184816291` passed. The licensed APK remains blocked by the unset repository secret. |
| `ddafc94` | Restored mobile source and financial rollup trigger checkpoint. |
| `5890f97` | Desktop schema and due-parity checkpoint. |
| `f8f9784` | Separated current-bill, old-due, and excess settlement handling. |
| `e219fc5` | Added old-due checkout regression coverage. |
| `281b3ef` | Added checkout old-due selection and tender input. |
| `ac530a3` | Added CI failure-diagnostics capture. |
| `063ca98` | Hardened checkout forms and startup parity behavior. |
| `5e0b92f` | Used exact-tender EOD fixtures and retained CI diagnostics. |
| `4e885f0` | Avoided duplicate account-opening balance events; account-opening trigger behavior was probed and CI run `53142785907` passed. |
| `77f1bfb` | Matched desktop due-payment GL splitting/residual handling, normalized payment labels, checked GL results, and added rollback/auto-post tests. CI run `53143520042` passed. |
| `f7e24d4` | Allowed narrowly guarded EOD cash-over contra entries, added DB v3 trigger repair, and added main/DS EOD regressions. CI run `53143976710` passed. |
| `0bbb037` | Recorded the binding parity policy, completed-work locations, and historical-document cautions. |
| `f353530` | Ported the three financial report calculations and added focused fixtures; the first run exposed the old VAT-blind P&L assertion. |
| `3d62bd7` | Made the real-checkout regression assert the desktop output-VAT adjustment (`-6.98`, net `-76.98`). CI run `53145898904` passed. |
| `074028a` | Covered recognized split-tender fallback and the desktop `rollup_v2` KPI path. CI run `53146216762` passed. |
| `c22116f` | Recorded the three completed report audits and added real-render coverage for `dashboard`, `warranty_mgmt`, and `ds_recon`. CI run `53146594672` passed. |
| `696dbca` | Preserved product metadata and sales history during real Inventory edits by updating existing rows rather than using SQLite `REPLACE`. |
| `51ff817`, `64f77fd`, `7c4f182` | Added real-entry screen/SQLite coverage for AMC, Repair, Accounting, and manual-scanner Billing flows; complete QA passed at `7c4f182` in run `53157665360`. |

## Verification limits and remaining work

- Local SQLite validators passed: 392 splitter statements, financial-trigger regressions, new-schema regressions, the focused EOD guard probe, and the independent financial-report fixture replay (`/tmp/kme_financial_reports_probe.py`).
- `test/financial_reports_parity_test.dart` covers legacy JSON, ex-VAT item sales, return cost reversal, split tenders, service parts, Direct Sell effects, AMC, tax/VAT, and both direct and `rollup_v2` daily-income paths. Its expected totals are daily inflow `410.00`/surplus `290.00`, item profit `115.00`, and final P&L `557.00`.
- Flutter QA runs `53145898904`, `53146216762`, and `53146594672` passed analyzer and the complete test suite for their respective trees. Later documentation/test-only checkpoints are checked independently; run IDs are evidence for their respective trees, not every historical commit independently.
- No local Flutter/Dart SDK or device/APK verification is claimed. The successful checks are the listed GitHub Actions runs and SQLite probes, not a device or release-build test.
- The three catalog entries without a SQL runner are intentional screen-backed entries: `dashboard`, `warranty_mgmt`, and `ds_recon`; they are not missing reports. The catalog still contains all 50 entries, and `reports_test.dart` explicitly checks those screen callbacks.
- The real-widget screen audit in `test/screen_audit_test.dart` covers all registered screens, all 50 report destinations, detail navigation, and tabbed screens. It found and fixed missing `TabController.dispose()` calls in Accounting/AMC/VAT and a narrow Repair-detail layout overflow; see `docs/SCREEN_AUDIT.md`.
- The licensed APK build remains blocked because the repository secret `KME8_LICENSE_SECRET` is not set. No APK, uploaded artifact, or GitHub Release is claimed; cancelled build checks are not successful builds.
- Latest focused Direct Sell tree `cee148b` passed complete Flutter QA run `53184816291`; this verifies the tested tree only, not physical-device behavior or complete desktop parity. Remaining desktop-source comparisons are the upper-bound backlog rule and empty-purchase semantics. The earlier store-credit isolation follow-on remains separate, and real upgraded-database/device/APK verification is still pending. The three report formula audits above are complete for the tested fixture/tree.
- `docs/HANDOVER.md` and `docs/GAP_LIST_desktop_vs_mobile.md` contain older v7.69/historical claims. Use this file and the current source/CI results as the current reference; do not use the old gap list as a reason to remove APK functionality.
