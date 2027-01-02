# KME POS Mobile — Phase A + B + C1 + C2 + D1 + D2 (Store Credit + Membership + AMC + Direct Sell)

Ported from `kme_pos_2026_FINAL_v7_68.py` (desktop). Android only, per the
agreed scope. **Phase A** = foundation (schema, license screen, app
shell). **Phase B** (this update) = the 3 daily-use modules: Billing,
Inventory/Stock, Due Manager. See the bottom of this file for exactly
what's in and what's still pending for Phase C.

## What's in this folder

```
pubspec.yaml
assets/schema.sql           <- the real DB schema, extracted + verified (see below)
lib/main.dart                <- app entry, license-check gate on every launch
lib/license/                 <- KME8 license verification + the license screen
lib/db/database_helper.dart  <- opens the SQLite DB, runs schema.sql on first run
lib/home/home_shell.dart     <- main menu: Billing/Inventory/Due wired to real
                                 screens, the rest still placeholders (Phase C)
lib/inventory/               <- product list + add/edit (Phase B)
lib/billing/                 <- cart -> checkout -> real bill_no + sales +
                                 sales_details + stock decrement (Phase B)
lib/due/                     <- live due list (reads party_due_rollup) +
                                 collecting a payment (Phase B)
```

This is **not** a full `flutter create` output — the native Android
embedding (gradle files, AndroidManifest.xml, MainActivity, etc.) isn't
included, because Flutter's own tooling generates that far more reliably
than hand-writing it. Follow the build steps below; they do that for you
in about a minute.

## How to build it (on your Windows PC)

You'll need (same spirit as the desktop build — real tools, not hand-rolled):

1. **Flutter SDK** — https://docs.flutter.dev/get-started/install/windows
   (includes Dart; run `flutter doctor` after installing and fix anything
   it flags, especially Android toolchain / licenses).
2. **Android Studio** (for the Android SDK + an emulator, or just plug in
   a real phone with USB debugging on).

Then:

```bat
flutter create --platforms=android --org com.kmesoftware kme_pos_mobile
cd kme_pos_mobile
```

Now copy these files from this delivery INTO that generated project,
overwriting where they already exist:

- `pubspec.yaml` → replace the generated one
- `assets/` → copy the whole folder in
- `lib/` → replace the whole folder

Then:

```bat
flutter pub get
flutter run --dart-define=KME8_LICENSE_SECRET=<same value as your desktop build's kme_build_secret.key>
```

(`flutter run` installs to a connected phone/emulator and launches it. For
a real installable APK: `flutter build apk --release --dart-define=KME8_LICENSE_SECRET=...`,
output lands in `build\app\outputs\flutter-apk\app-release.apk`.)

⚠️ **The `--dart-define=KME8_LICENSE_SECRET=...` value must be the exact
same secret your desktop build uses** (the one `kme_build_prep.py` wrote
into `kme_build_secret.key`) — otherwise a key `kme_keygen.py` generates
won't verify on the phone. Never commit this value into source control;
pass it only at build time, same philosophy as the desktop's
`kme_build_prep.py`.

## How licensing works on the phone

1. First launch shows the **Device ID** (the phone's Android ID — see
   "Why Android ID and not IMEI" below) and a box to paste a license key.
2. Run `kme_keygen.py <that Device ID> --days 30` (or `--expiry
   YYYY-MM-DD`, or any of the presets in `kme_keygen_menu.bat`) on your
   own machine, same tool you already use for desktop clients.
3. Paste the generated `KME8-...` key into the phone. It verifies with
   the exact same HMAC-SHA256 scheme as `kme.py`'s
   `kme_verify_key_kme8()` — ported to Dart in
   `lib/license/kme8_license.dart` and cross-checked (see below).
4. The key + device id are stored in the `sys_security` table — the
   **same table** the desktop app uses, not a separate mechanism.
5. Every app launch re-verifies the stored key (expiry, device match) —
   same as the desktop app re-checking at every startup, not just once.

### Why Android ID instead of IMEI

Confirmed before building anything: Android 10+ (nearly every phone in
use now) blocks ordinary apps from reading the real IMEI — only
system-signed apps can. iOS blocks it entirely, no exceptions. So "show
the IMEI" isn't something more development effort can unlock; it's an OS
restriction. Android ID is the closest per-device equivalent and is what
this build uses, per our conversation.

### What was NOT ported in Phase A (on purpose, documented, not silent)

- The obfuscated anti-tamper **guard-file** / grace-period bookkeeping
  that desktop's `_kme_db_guard()` / `_kmeg_guard_read()` /
  `_kmeg_guard_write()` do. That's a separate hardening layer on top of
  core verification, not core verification itself.
- The per-table **data-integrity guard triggers**
  (`kme_install_amount_guards()` / `kme_install_delete_guards()` /
  `kme_install_input_vat()` — reject negative amounts, block deleting
  financial history, auto-link VAT). These depend on business-rule
  tables (`KME_AMOUNT_GUARDS`, `KME_DELETE_GUARDS`) defined elsewhere in
  kme.py that this phase didn't need to resolve yet — planned for
  whichever phase builds the matching feature module (so they're
  ported correctly alongside the screens that actually use them, not
  guessed at now).

Both are noted again at the top of `assets/schema.sql` itself, so this
isn't buried in a README no one re-reads.

## Database schema — how it was built, and how it was checked

This was **not** hand-typed from memory. The process:

1. Parsed `kme_pos_2026_FINAL_v7_68.py` with Python's `ast` module and
   pulled every string literal containing `CREATE TABLE`,
   `ALTER TABLE ... ADD COLUMN`, `CREATE INDEX`, `CREATE TRIGGER` —
   **90 tables**, **117 ALTER TABLE ADD COLUMN migrations**, **114
   indexes**, **9 triggers** (`party_due_rollup` maintenance).
2. A naive split on the SQL text's `;` characters would have shredded
   the 9 triggers' `BEGIN ... END` bodies (which contain their own
   internal semicolons, and `CASE ... END` expressions) — this was
   caught, not missed: a BEGIN/CASE/END-aware splitter was written and
   used both to re-extract the schema and inside the Dart DB helper
   itself (`database_helper.dart`), so both sides use the identical
   algorithm.
3. All 117 ALTER-added columns were merged into their table's base
   definition (since a brand-new phone DB has no old rows to migrate,
   it can start directly at the final shape) — with columns placed
   **before** any table-level constraint (`PRIMARY KEY`, `UNIQUE`, …),
   because SQLite's grammar requires that ordering; this was initially
   gotten wrong and caught by the verification step below, then fixed.
4. The **entire resulting schema.sql was executed against a real
   SQLite database** (not just visually reviewed): all 222 statements
   run cleanly, a test sale was inserted, and the `party_due_rollup`
   trigger was confirmed to fire and populate correctly. Several
   specific merged columns (`sales.vat_amount`, `products.track_serial`,
   `staff_users.permissions_json`, etc.) were spot-checked present.

## kme8_license.dart — how it was cross-checked

The base32 decode algorithm written for Dart was first validated in
Python against `base64.b32decode()`'s actual output on real
`kme_keygen.py`-generated keys (not assumed correct from reading the
RFC). The HMAC-SHA256/payload/regex logic mirrors
`kme_verify_key_kme8()` line-for-line, with the one deliberate,
documented difference being the device-id source (Android ID vs.
Windows machine id).

## Phase B — Billing, Inventory/Stock, Due Manager

All three were integration-tested the same way as Phase A's schema: not
just read over, but actually **run against a real SQLite database** with
the exact SQL each screen issues -- insert a product, run a full
checkout (bill numbering, `sales` + `sales_details` insert, stock
decrement, client sync), confirm the Phase A due-rollup trigger fires
and produces the right live-due number, then collect a partial payment
and confirm the balance drops correctly. All of that passed before this
was packaged.

**Billing**: bill numbers use the *exact* scheme as desktop's
`generate_bill()` -- `INV-{YYYYMMDD}-{seq:04d}`, with the per-day counter
stored in the same `meta` table key (`seq:sale:{YYYYMMDD}`) the desktop
app uses, so numbering stays consistent if data is ever merged. Stock is
decremented directly on `products.stock`.

**Due Manager**: reads live due straight from `party_due_rollup` (the
table the Phase A triggers maintain) rather than re-implementing due
tracking -- the exact same formula desktop's `kme_live_due_balance()`
uses: `invoice_due - collected_amt - due_discount + return_due_adj`.
Collecting a payment inserts into `customer_due_collections`, same as
desktop, and the trigger updates the rollup automatically.

### What Phase B deliberately did NOT port (documented, not silent)

Desktop's real `generate_bill()` is ~1,160 lines. Phase B ports the
**core path only**:

- Single payment method per bill (no split-tender across two methods)
- Direct `products.stock` decrement -- **no FIFO batch allocation**
  (`product_batches`, serial numbers, expiry/warranty tracking per unit)
- No store-credit redemption, no membership-plan discounts
- No "Direct Sell" mode, no quotation-to-bill conversion
- No VAT calculation on the bill (the `vat_*` columns exist in the
  schema from Phase A but Billing doesn't populate them yet)
- Due Manager doesn't fold in `party_opening_balances` (no opening
  balances exist yet on a brand-new phone install, so this is a
  "nothing to carry forward yet" gap, not a bug)

These are real, substantial pieces of the desktop app's business logic
-- not left out by oversight, but because doing each one right (FIFO
allocation especially) is its own focused piece of work, same approach
taken throughout this engagement. Tell me which of these matters most
for how your staff actually use it day-to-day, and that's a natural next
slice to prioritize.

## Phase C1 -- Vendor Ledger, GRN/Purchases, Warranty

Phase C1 adds the **purchase side**: the one place stock actually enters
the shop, and the vendor-due counterpart to Billing's customer-due flow.

**GRN / Purchases (`lib/purchase/`)**: ports kme.py's real "New Purchase
(GRN)" flow, read directly from `kme_grn_window()`/`kme_next_grn_no_tx()`
in the source, not guessed:

- GRN numbering: `GRN-{YYYYMM}-{seq:04d}`, found via a `MAX(id)+1`
  collision probe against `grn_header` -- this is genuinely a
  *different* numbering scheme from Billing's `meta`-table-based
  `INV-{YYYYMMDD}-{seq:04d}`, confirmed by reading both desktop
  functions, not an inconsistency introduced on the mobile side.
- Saving a GRN, in one transaction: inserts `grn_header` + one
  `grn_items` row per line, **increases** `products.stock` per line
  (the mirror image of Billing's decrement -- and can create a brand
  new `products` row on the fly if the vendor's item isn't in Inventory
  yet, same as the desktop), inserts one `vendor_ledger` row for the
  whole bill, and updates `vendors.due_payable += due_amount`.
- If a line has `warrantyMonths > 0`, writes a vendor-side `kme_warranty`
  row (`grn_no`/`vendor`/`purchase_date`/`vendor_end`) -- this is the
  *vendor* warranty record; the *customer*-facing warranty row kme.py
  also writes at sale time is a separate, still-deferred piece (Phase
  B's simplified Product model has no per-product warranty-duration
  field yet to drive that automatically).
- Deliberately NOT ported: landed-cost allocation, batch/serial-numbered
  receiving, bonus-qty handling, input-VAT linking
  (`kme_install_input_vat`'s `kme_iv_grn` trigger), split GRN payments
  at creation time (a GRN payment here is a separate later action, same
  as the desktop's own "GRN Payment" window).

**Vendor Ledger (`lib/vendor/`)**: vendor list with live `due_payable`,
tap to see that vendor's `vendor_ledger` history, add a payment. Confirmed
by reading kme.py that `vendors.due_payable` is a **directly maintained
running balance**, NOT trigger-backed like the customer-side
`party_due_rollup` -- every GRN save does
`due_payable = due_payable + due_amount` and every vendor payment does
`due_payable = MAX(0, due_payable - amount)`, both inside the same
transaction as the `vendor_ledger` insert. This module replicates that
exact pattern rather than inventing a vendor-side trigger that doesn't
exist on the desktop.

**Warranty (`lib/warranty/`)**: search by phone/serial/code/bill number
across `kme_warranty` (shared with the GRN-created vendor-side rows),
plus a manual-entry form (`manual=1` rows, same convention kme.py uses
for warranty honored on items sold before the system tracked them).

### A real bug caught and fixed during Phase C1's verification

While integration-testing GRN against real SQLite, adding a **second**
barcode-less product crashed with `UNIQUE constraint failed:
products.primary_barcode`. Tracing it back to kme.py's actual source
(`CREATE UNIQUE INDEX idx_products_barcode ON products(primary_barcode)
WHERE primary_barcode IS NOT NULL AND primary_barcode <> ''`, line 3895)
showed the index is a **partial** unique index on the desktop -- it only
enforces uniqueness for products that actually *have* a barcode, which
the earlier schema-extraction pass (Phase A) had dropped, along with the
`WHERE` clause on every other partial index in the schema (14 more,
all performance-only -- this was the only one that was also `UNIQUE`,
so the only one that could actually break the app). All 15 are now
fixed in `assets/schema.sql` to match kme.py's source exactly, and the
fix is confirmed against real SQLite: three products with no barcode
now insert cleanly where the second one used to crash. This is exactly
the kind of thing the real-SQLite verification step exists to catch --
not assumed fixed, checked.

### What's still deferred

VAT, Repair/Service, Accounting (GL), Reports -- Phase C2. Plus, from
Phase B: FIFO batches, VAT-on-bill, split payment, store credit/
membership, opening-balance carry-forward. Phase D = full
feature-parity pass + APK signing/release packaging.

## Phase C2 -- VAT, Repair/Service, Accounting (GL), Reports

All 10 modules from kme.py's own menu now have real screens.

**Accounting (GL) (`lib/accounting/`)**: ports kme.py's double-entry
engine (`kme_gl_post`/`kme_gl_balance`/`kme_gl_trial`, source ~line
10796). Chart of accounts (29 accounts, copied verbatim from
`KME_GL_CHART`) is seeded automatically when the phone DB is first
created. "New Entry" posts a manual journal with the *exact* same
validation as kme_gl_post: debit/credit must balance (0.009 tolerance),
every account code must exist, an empty posting is refused -- a journal
is never half-booked. "Trial Balance" and "Journal" are direct ports of
`kme_gl_trial`/the journal list.

SCOPE NOTE: this is the posting *engine* and reporting, not kme.py's
*automatic* posting from Billing/GRN/Expenses (every sale/purchase/
expense on the desktop quietly posts its own journal). That needs an
exact per-source account mapping (COGS vs Inventory vs AR vs VAT) --
its own focused piece of work once this core engine is confirmed
useful. For now, journal entries are posted manually.

**VAT (`lib/vat/`)**: the BD 2026-27 VAT/tax rate table (20 rows, copied
verbatim from `KME_BD_RATES_2026`) is seeded the same way, shown as a
reference list for counter use. "Payments to NBR" ports `kme_vat_pay`'s
exact validation (valid amount/method, no future dates, no duplicate
challan numbers) and, going further than the desktop's deferred
"GL sync" event, posts the Dr VAT Payable / Cr Cash-or-Bank journal
immediately through the GL engine above.

NOT ported: `kme_vat_capture`/`kme_output_vat` -- the engine that
calculates how much VAT a *sale* actually owes and auto-links it. That
needs Billing to capture a VAT category per bill, which Phase B's
checkout doesn't do yet (documented there as deferred). So "VAT
collected so far" isn't computed; what's real is the rate reference and
the payment ledger.

**Repair / Service (`lib/repair/`)**: full intake-to-delivery flow on
`service_tickets`. Ticket numbering is `SRV-{YYYYMM}-{seq:04d}`, found
the same way `kme_next_ticket_no()` does it (highest existing ticket_no
for the month + 1 -- confirmed to be a *different* scheme from GRN's
MAX(id) probe by reading both functions). Status workflow: Received ->
Diagnosis -> Ready -> Delivered (or Cancelled). `final_amount` is always
`parts_total + service_charge`; `due_amount` is always
`final_amount - paid_amount`, recomputed on every save, matching every
one of the desktop's own ticket-update sites.

NOT ported at this point in the history (Phase C2): AMC contracts (a
separate recurring-service-plan feature, done in Phase D2 -- see
further down), parts consumption against Inventory stock (done in
Phase D1), SLA/gate-pass printing, automatic warranty-covered-repair
detection.

**Reports (`lib/reports/`)**: Daily Sales Summary (14 days, grouped by
`substr(date,1,10)` -- the same day-key convention confirmed against
kme.py's own `idx_sales_day` index), Stock Summary + low-stock list,
and a Due Summary combining `clients.due_amount` (Phase A's
party_due_rollup-synced cache) with `vendors.due_payable` (Phase C1's
directly-maintained balance) -- reusing both existing due-tracking
mechanisms rather than recomputing either a third way.

### Verification

Same standard as every phase: all Dart files brace/paren-balanced
(checked), and every piece of new business logic exercised against a
real in-memory SQLite database -- chart-of-accounts seeding, a balanced
journal posting, an *unbalanced* journal being refused, a journal citing
an *unknown account* being refused, a trial balance computed correctly
across a sale + a VAT payment, VAT-payment-to-GL posting producing the
correct VAT-payable balance, repair ticket numbering across two tickets
in the same month, a ticket's final/due amounts recomputed correctly on
update, and the reports' aggregation queries. All passed.

## Phase D1 — "finish the deferred pieces" pass

Driven by one instruction: close out as many of the cross-phase gaps
above as a focused pass reasonably can, each fully verified against real
SQLite (not just read over) before moving to the next, same discipline
as every phase before it.

**Guard triggers** (`assets/schema.sql`, +608 lines): the per-table
"invalid amount" / "can't delete financial history" / ledger-removal-
archive triggers kme.py installs dynamically at runtime
(`kme_install_amount_guards`/`kme_install_delete_guards`/
`kme_install_ledger_history`, source ~line 39420-41646) are generated
here as **static SQL** (since the mobile schema is fixed, unlike the
desktop's PRAGMA-introspected, ever-evolving one) by a one-off script
that introspects a real in-memory copy of this exact schema and emits
only the guards that apply to columns that actually exist. Result: 30
amount-guard triggers (15 tables × insert+update) + 5 delete-guard
triggers + the `transaction_ledger`-delete archive trigger = 45 new
triggers, verified against real SQLite to (a) still let every
previously-working operation from Phase A-C2 through unchanged, (b)
reject negative/absurd/text-garbage amounts, and (c) refuse to delete a
product/client/vendor with real financial history behind it.

**FIFO batch allocation** (`lib/inventory/product_repository.dart`,
`lib/purchase/grn_repository.dart`, `lib/billing/sale_repository.dart`):
GRN now creates a `product_batches` row per line instead of a flat
`products.stock +=`; Billing allocates oldest-batch-first from that same
pool (skipping expired batches, same as `kme_fifo_allocate`, source
~line 24554), recording each batch's *real* purchase cost onto
`sales_details.cost_price` instead of the product's possibly-stale
`purchase_price`. `products.stock` is now always a derived cache -- `SUM
(product_batches.qty_remaining)` -- recomputed after every batch change,
exactly like kme.py's `kme_sync_product_stock`. A product that only ever
had flat stock (added directly in Inventory, never through a GRN) gets a
one-time "LEGACY" batch auto-created from its current stock/cost so
nothing is lost (`kme_ensure_legacy_batch`, ported verbatim). An
over-sold line throws instead of inventing stock, rolling back the whole
sale.

**VAT-on-bill** (`lib/vat/vat_profile_repository.dart`): every bill now
runs through the shop's standing VAT/AIT election (`kme_vat_profile()`,
TRADER75 @ 7.5% by default), the same JSON-in-`meta` storage the desktop
itself uses (`kme_get_setting`/`kme_set_setting`), so a phone's election
setting is forward-compatible with a desktop DB. The bill total is
treated as VAT-INCLUSIVE per NBR Rule 40(1)(g) (`vat_base =
total/(1+rate/100)`, never `total*rate/100`), AIT charged on that
pre-tax base when enabled -- exact port of `kme_bill_tax_split`/
`kme_ait_amount`. Checkout has a "VAT/TAX সহ" toggle reproducing the
desktop's per-bill EXEMPT override.

**Split-tender payment**: one bill can now be paid across two payment
methods (e.g. part Cash, part bKash); `sales.payment_method` is written
as the same human-readable composite kme.py's own `generate_bill()`
builds (`"Cash (৳600.00) + bKash (৳475.00)"`).

**GL auto-posting** (`lib/accounting/gl_repository.dart` +
`GrnRepository`/`SaleRepository`): Billing and GRN now post their own
balanced journal automatically (gated by the VAT profile's
`auto_post_gl` flag, on by default), exact account mapping as
`kme_post_sale_gl`/`kme_post_grn_gl` (source ~line 11023/11187) --
payment/due debits, revenue/VAT credits, and FIFO-cost COGS/inventory-
relief lines on the sale side; stock-at-cost/vendor-payable on the GRN
side. Unlike the desktop (which posts the GL as a separate best-effort
step so a GL failure never blocks a sale), this runs inside the SAME
transaction as the sale/GRN -- a stronger guarantee a single-device
mobile app can afford. Still not auto-posted: **Expenses** -- there is
no Expenses module on mobile at all yet, a real standing gap, not
something this pass glosses over.

**Repair: parts-from-stock** (`lib/repair/repair_repository.dart`):
"Add part" now draws real stock via the same FIFO pool Billing/GRN use,
recording both the customer-facing charge and the real FIFO cost
separately on `service_parts` (exact port of the desktop's "Add Part"
handler, source ~line 29514), and cascades the ticket's
`parts_total`/`final_amount`/`due_amount` from the sum of what's
actually been drawn. A ticket with no stock-tracked parts still accepts
a flat manually-typed parts cost, same as before this pass.

### Verification (Phase D1)

Same standard as every phase: brace/paren-balanced Dart, and every piece
of new logic run against a real in-memory SQLite database loaded with
the actual `schema.sql` (294 statements, 45 triggers) -- FIFO allocation
ordering (oldest-batch-first, expired batches skipped), legacy-batch
migration, a full GRN-receive -> FIFO-sale round trip with accurate
stock sync and cost_price, VAT-inclusive split math cross-checked
against `kme_bill_tax_split`/`kme_ait_amount`'s exact formulas (including
the EXEMPT-toggle and zero-total edge cases), split-tender combined
payment-method string, a balanced GL auto-post for a split-tender VAT
sale with a capped overpayment ("change" correctly excluded from the
journal), a GRN GL post, an EXEMPT-sale GL post, an unbalanced journal
correctly refused, and a Repair parts-from-stock draw with correct FIFO
cost, stock decrement, ticket-total cascade, and insufficient-stock
detection. All passed.

## Phase D2 — Store credit (redemption + overpayment-to-advance)

Billing now ports the piece of kme.py's `finalize_sale` (source
~line 9253-9290) that handles a customer's store-credit balance, via a
new `StoreCreditRepository` (`lib/billing/store_credit_repository.dart`)
wired into `SaleRepository.checkout()`:

- **Redemption**: `checkout()` takes an optional `storeCreditRequested`.
  It looks up the phone's Open balance (`availableBalance`), clamps to
  `min(requested, available, total)` -- the exact `sc_use` clamp kme.py
  uses -- and redeems it FIFO by `id ASC` against that phone's Open
  `store_credits` rows (`redeem`, inside the same sale transaction),
  reducing `due` accordingly.
- **Overpayment -> new advance**: if tenders plus redeemed credit exceed
  the bill total, the excess is **not** discarded as unbooked "change"
  (a simplification shipped briefly during this pass and corrected
  before release) -- it becomes a brand-new `ADV-{billNo}` Open store
  credit for the named/phoned customer (`createAdvance`), exactly
  mirroring the desktop's `_leftover` branch.
- **Anonymous Walking Customer blocked**: with no phone and no name
  given, an overpayment has nowhere to be attributed, so (matching
  kme.py's own `"Extra cash given but no customer..."` guard exactly)
  `checkout()` throws and nothing is saved -- no invoice, no stock draw,
  no partial credit row.
- **GL**: the journal carries a `1220` (Advance from Customers) debit
  line when credit is redeemed and a `1220` credit line when a new
  advance is created, so the journal balances either way without
  capping the cash/bank debit lines anymore (a correction to the Phase
  D1 GL block, which had silently excluded "change" from the journal --
  see note above).
- **Billing UI**: typing a phone looks up and shows the available store
  credit; a checkbox + amount field lets the cashier apply some or all
  of it; the result dialog shows how much credit was used and/or how
  much was kept as a new advance.

### Verification (Phase D2)

`test_store_credit.py` (real in-memory SQLite, `store_credits` +
`kme_gl_accounts`/`kme_gl_journal`/`kme_gl_line`): full redemption
against an existing credit (due reduced, balance drained, correct 1220
GL debit, balanced journal); partial redemption leaving the remainder
Open; overpayment for a named/phoned customer creating a new `ADV-*`
Open credit with a correct 1220 GL credit and the *full* cash tendered
booked (not capped); an anonymous Walking Customer's overpayment
raising and blocking the sale with nothing committed; and an ordinary
exact-payment sale with no store credit involved, unaffected. All
passed.

## Phase D2 — Membership (client-wise discount)

Ports kme.py's v7.58.15 "MEMBERSHIP" feature (`kme_membership_plans`/
`kme_members`/`kme_member_usage`, source ~line 4212 onward; checkout data
API ~line 10528 onward) via a new `MembershipRepository`
(`lib/membership/membership_repository.dart`):

- **Plans**: `kme_membership_plans` ships with the SAME three default
  plans kme.py seeds a fresh DB with (Bronze 2%, Silver 5%, Gold 10%,
  seeded once in `DatabaseHelper._seedMembershipPlans`), editable later
  from the (not yet built) plan manager -- a plan manager screen wasn't
  in scope for this pass; only the Billing-side lookup/apply/enrol flow.
- **Auto-detect**: typing a phone in Billing looks up an active,
  non-expired, not-over-its-use-cap member for that phone (`kme.py`'s
  `kme_active_member_for_phone`, including both the member's OWN
  `max_uses` cap and its PLAN's `max_uses` cap) and shows a banner to
  apply it.
- **Apply = pre-fill the SAME discount box, not a second discount**:
  exactly like kme.py's checkout screen (selecting a member just writes
  into the one discount field it already has), applying a member
  computes `subtotal * pct/100` (or the plan's flat BDT amount) and
  writes that into Billing's existing Discount field -- there's no
  separate "membership discount" added on top.
- **Enrol a new member** right from Billing ("Enrol as member") --
  name/phone/plan, inheriting the plan's discount/validity, same as
  kme.py's "+ Add New" quick-add.
- **Audit trail + usage ledger**: `sales.member_id`/`member_plan`/
  `discount_pct` are stamped on every bill (recomputed from the final
  discount/subtotal, not just copied from the plan, in case the cashier
  edited the discount after applying), and `kme_member_usage` gets a row
  while the member's `uses_count`/`total_discount` are bumped -- exact
  port of `kme_record_member_usage`, run in the same sale transaction.

SCOPE LIMIT: a membership applied once doesn't auto-rescale if the cart
changes afterward (kme.py recalculates live because its checkout window
keeps recomputing `_calc()` on every keystroke; this port computes the
BDT amount once, against the subtotal at the moment "Apply" is pressed --
re-press Apply after changing the cart). No plan-manager screen (create/
edit/deactivate plans) is built yet -- the three seeded defaults are
usable as-is from Billing.

### Verification (Phase D2 membership)

`test_membership.py` (real in-memory SQLite): active-member lookup by
phone with percent-to-BDT conversion; an expired member correctly
excluded; a member at its own `max_uses` cap excluded; a member excluded
once its PLAN's `max_uses` cap is hit; `recordUsage` bumping
`uses_count`/`total_discount` and logging each bill, across two
consecutive bills; and an end-to-end sale row correctly carrying
`member_id`/`member_plan`/`discount_pct` plus the right discount/total.
All passed.

## Phase D2 — AMC Contracts

A new standalone "AMC Contracts" module (`lib/amc/`), ported from kme.py's
AMC / Maintenance Contract feature (`amc_contracts`/`amc_visits` schema
source ~line 28883; `kme_amc_window`'s contract creation + visit-schedule
generation source ~line 29720-29799; `kme_mark_visit_done` source
~line 30589; the `kme_income_add`/`kme_amc_recorded`/`kme_amc_receive`
trio source ~line 41508-41533):

- **New Contract**: client/product/serial, start/end date, frequency
  (Monthly/Quarterly/Half-Yearly/Annual), total visits, contract amount
  and an optional advance paid now. Saving schedules every visit up
  front in one transaction: spacing is `(end-start) / visitsTotal` when
  more than one visit is requested, otherwise the frequency's own
  day-step -- exact port of kme.py's spacing formula, including the same
  early-stop once a computed due date would fall past the contract's end
  date.
- **Due Visits tab**: every `amc_visits` row still `Due`, earliest
  first; marking one Done bumps the contract's `visits_done` -- exact
  port of `kme_mark_visit_done`.
- **Receive payment**: against any contract with a remaining balance,
  capped at `amount - paid_amount` exactly like `kme_amc_receive`,
  recorded in the shared `kme_income` table (kind `'AMC'`) the same way
  the desktop's income ledger uses it, and reflected immediately in the
  contract's `paid_amount`.

An advance paid at contract creation is recorded in `kme_income` the
same way (not a separate code path), matching `save_amc`'s own call to
`kme_income_add`.

### Verification (Phase D2 AMC)

`test_amc.py` (real in-memory SQLite): a quarterly 1-year/4-visit
contract schedules all 4 visits with the first due on the start date and
records its advance; sequential contract numbering across two contracts
in the same year; a short-window single-visit contract still schedules
its one visit; marking a visit Done removes it from the Due list and
bumps `visits_done`; and receiving payment updates `paid_amount` and
`kme_income` correctly, rejects an amount beyond the remaining balance
without side effects, then succeeds for exactly the remainder. All
passed.

SCOPE LIMIT: no AMC calendar/month view, no "pending work" unified
dashboard tying AMC visits into Repair's pending-work list (both exist
on the desktop as separate UI conveniences over the same tables this
port already writes correctly), and no reminder popup on app start.

## Phase D2 — Direct Sell mode (bill-save + Reconciliation)

Ports kme.py's isolated Direct Sell POS track (`_ds_mode`, source ~line
9094 onward) -- a second checkout path that reuses the exact same
cart/VAT/split-tender screen but keeps its bills completely out of the
normal books (no stock movement, no store credit, no membership, no GL
posting, no client-master sync) until a later, deliberate
**Reconciliation** step sweeps a calendar month of them into the GL at
once via account 1230 (Direct Sell Clearing).

The user confirmed the scope for this via an in-chat question: **"Full
port (bill save + reconciliation)"**, out of three offered options (the
other two being "bill-save only" and "skip for now"). What "full port"
means here is explained in the scope note below -- it is deliberately
narrower than kme.py's own Reconciliation subsystem, which is one of the
largest features in the whole desktop app.

**Bill-save side** (`SaleRepository.checkout(directSell: true)`):
- A guard refuses store credit on a Direct Sell bill outright (`throw
  ArgumentError`, matching kme.py's own refusal, source ~line
  9095-9096) -- Direct Sell customers are, by definition, outside the
  normal customer ledger for that bill.
- `sales.sale_mode` is written as `'DIRECT_SELL'` instead of
  `'STOCK_SELL'`; the entire FIFO/batch-allocation/`sales_details`/
  stock-sync loop is skipped (`if (!directSell) { ... }`), so a Direct
  Sell bill moves zero stock and writes zero `sales_details` rows --
  matching kme.py's own `[] if _ds_mode else ...` guards (source ~line
  9111/9210).
- No membership-usage recording, no GL auto-post at save time (kme.py's
  `kme_post_sale_gl` explicitly refuses Direct Sell bills: "Direct Sell
  bill posts only through Reconciliation.", source ~line 11034-11035),
  and no `clients` master sync (source ~line 9237).
- An overpayment on a Direct Sell bill is simply not converted into a
  new store-credit advance (kme.py: `0.0 if _ds_mode else ...`, source
  ~line 9172/9281) -- the money just isn't tracked as credit, since
  Direct Sell customers aren't in the credit ledger either.
- `billing_screen.dart` has a "Direct Sell mode" switch above the
  customer fields; turning it on hides the store-credit and membership
  UI entirely (both are force-disabled in the checkout call too, as a
  second line of defence) and shows a one-line reminder that these
  bills reconcile later.

**Reconciliation side** (`DirectSellReconciliationRepository`, new
`lib/direct_sell/` folder, screen registered in `home_shell.dart`):
- `buildProposal(monthKey)` sums that calendar month's still-unswept
  `DIRECT_SELL` bills (`ds_recon_period IS NULL/''`) into a proposed
  `finalSales`/`dueOutstanding`/bill-id-list.
- `post(...)` takes the cashier's actual-cost, adjustment-expense,
  adjustment-discount and cash-received figures, inserts the
  `direct_sell_reconciliations` row, stamps every included bill's
  `ds_recon_period`, and posts one balanced GL journal: Cash/1110,
  5310 (expense), 5210 (discount), 4110 (sales net of VAT), 2110
  (output VAT), and 1230 as the plug line that always makes debit equal
  credit, whichever way the other lines land -- an exact port of the
  signed `(max(v,0), max(-v,0))` line-building formula in kme.py's
  `kme_gl_sync` Direct Sell block (source ~line 38810-38828).
- The VAT split inside a posting uses the same ratio formula as kme.py's
  `kme_ds_recon_vat` (source ~line 38688): `vat = finalSales * (sum of
  included bills' vat_amount) / (sum of included bills' total)`, falling
  back to the raw VAT sum when the denominator is ~0.
- A calendar month can be reconciled **more than once** as new Direct
  Sell bills keep arriving after an earlier posting: each posting picks
  its own `period_key` (the plain `YYYY-MM` the first time, then
  `YYYY-MM#2`, `YYYY-MM#3`, ...), so a month is never permanently locked
  out just because it was posted once.

### SCOPE LIMIT (Direct Sell)

This is explicitly the "narrowed full port" the user chose, not kme.py's
entire Direct Sell Reconciliation subsystem. Not ported, on purpose:
- `direct_sell_collections`, `direct_sell_returns`,
  `direct_sell_expenses`, `direct_sell_advances` -- there is no mobile
  UI to create any of these, so a Direct Sell bill's only lifecycle
  events are "save" and "swept into a Reconciliation posting". Returns,
  separate collection runs, standalone Direct Sell expenses, and
  advances against a Direct Sell customer all have no mobile equivalent.
- Per-channel cash breakdown (`channel_json`) -- this port uses a single
  lump "cash received" figure instead of splitting it by payment
  channel.
- GRN/vendor-purchase linking (`purchase_json`) for a reconciliation
  period.
- Bundling several months into one posting (`included_months` in
  kme.py can span more than one month per post; here it's always
  exactly the one month being reconciled).
- Period locking/unlocking as an explicit admin action -- there's no
  "unlock and re-edit a posted period" here; the only way more of a
  month's money reaches the books is a fresh posting under a new
  `#N` key, and nothing un-posts an existing one.
- The VAT ratio formula omits kme.py's subtraction of
  `direct_sell_returns` from the gross figure, since returns aren't
  ported at all.

### Verification (Phase D2 Direct Sell)

`test_direct_sell.py` (real in-memory SQLite, 4 scenarios, all passed):
a Direct Sell bill-save leaves `products.stock`, `sales_details`,
`clients` and `kme_gl_journal` completely untouched while still
computing the VAT-inclusive split correctly; `buildProposal` aggregates
only the current month's unreconciled bills (a backdated bill in a
different month is correctly excluded) and reports accurate
`finalSales`/`dueOutstanding`; posting a period produces a balanced GL
journal, stamps both included bills' `ds_recon_period`, computes
`est_profit` correctly, and leaves nothing left to reconcile for that
period afterward; and a brand-new Direct Sell bill arriving *after* a
month was already posted is still fully reconcilable via a second
posting under a `#2` key, proving the month isn't permanently locked
out by its first posting.

No Dart SDK is available in this environment (confirmed throughout the
whole engagement), so as with every other phase, verification is via a
real-SQLite Python mirror of the exact Dart logic plus brace/paren
balance checks on every edited file -- never an actual Dart compile.

## What's still deferred (cross-phase, for a later pass)

- Billing: quotation-to-bill conversion, opening-balance carry-forward
  in Due Manager, serial-number *selection* (the `product_serials`
  table and per-unit serial tracking at sale time -- FIFO now tracks
  batches/cost correctly, but not individual serials); a
  membership-plan manager screen (create/edit/deactivate plans --
  Billing's lookup/apply/enrol flow is done, the three seeded defaults
  work, but there's no UI to add a 4th plan or change an existing one's
  rate yet). Store credit and membership discounts are now covered
  above; the desktop's name-only fallback match for a phone-less
  store-credit customer is still explicitly not ported (see the class
  doc comment on `StoreCreditRepository`).
- GRN: landed-cost allocation, bonus-qty handling, input-VAT linking
  (`kme_install_input_vat`) -- so a GRN's GL post never has an input-VAT
  line, and claiming input-VAT credit on a mobile-entered purchase isn't
  possible yet.
- Accounting/VAT: no Expenses module on mobile at all yet, so nothing to
  auto-post there; no automatic output-VAT *backfill* for old bills
  (`kme_vat_capture`) -- only new bills get the VAT split going forward.
- Repair: removing/returning a part once drawn from stock. AMC
  contracts are now covered above (an AMC calendar view and the
  Repair/AMC "pending work" unified dashboard are not -- see the Phase
  D2 AMC section's scope limit).
- Direct Sell mode is now covered above (bill-save + Reconciliation) --
  see that section's own SCOPE LIMIT for the parts of kme.py's much
  larger Reconciliation subsystem that are intentionally not ported
  (collections/returns/expenses/advances/per-channel cash/GRN-purchase
  linking/period locking).

Phase D3 (not started) = APK signing/release packaging, whenever the
feature set is considered "done enough" to ship. Every item tracked
under the original "finish off every incomplete piece" directive
(store credit, membership, AMC, Direct Sell) is now done.
