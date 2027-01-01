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
| Direct Sell isolation / store credit | Desktop isolates DS money until reconciliation and has separate advance/credit behavior. | Audit continues; no new conclusion is claimed here. | Pending; do not infer parity from the green general test suite. | `lib/direct_sell/`, `lib/billing/store_credit_repository.dart` | Still requires focused probes/tests. |
| `daily_income`, `pnl`, `item_profit` | Desktop uses cash-inflow income statement, full FIFO P&L with service/returns/due discounts, and item aggregation with legacy/return adjustments. | APK report implementations are known to be simpler; no report rewrite is claimed in this document. | Pending logic/formula work only; report options remain present. | `lib/reports/report_catalog.dart` | Needs focused fixtures and comparison tests. |

## Completed-work log

The following commits are retained on the current branch. Earlier commits are historical checkpoints; the two latest CI runs verify their respective trees, not every historical commit independently.

| Commit | Work recorded |
|---|---|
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

## Verification limits and remaining work

- Local SQLite validators passed: 392 splitter statements, financial-trigger regressions, new-schema regressions, and the focused EOD guard probe.
- No local Flutter/Dart SDK or device/APK verification is claimed. The successful checks are the listed GitHub Actions runs.
- The three catalog entries without a SQL runner are intentional screen-backed entries: `dashboard`, `warranty_mgmt`, and `ds_recon`; they are not missing reports.
- Remaining focused work: Direct Sell/store-credit isolation, the three report formula audits above, and updating the historical handover/gap documents after those checks.
- `docs/HANDOVER.md` and `docs/GAP_LIST_desktop_vs_mobile.md` contain older v7.69/historical claims. Use this file and the current source/CI results as the current reference; do not use the old gap list as a reason to remove APK functionality.
