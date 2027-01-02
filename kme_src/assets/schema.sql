-- KME POS mobile DB schema -- extracted verbatim from kme_pos_2026_FINAL_v7_68.py
-- (AST walk over every CREATE TABLE / ALTER TABLE ADD COLUMN / CREATE INDEX /
-- CREATE TRIGGER string literal in the file, with a BEGIN/CASE/END-aware
-- statement splitter so multi-statement trigger bodies stay intact, and all
-- 117 ALTER TABLE ADD COLUMN migrations merged into their base table, columns
-- placed before any table-level constraint per SQLite's CREATE TABLE grammar --
-- a fresh phone DB can start directly at the final column set instead of
-- replaying kme.py's historical ALTER-by-ALTER migration path.)
--
-- NOT yet included in this Phase A schema (deferred to the phase that builds the
-- matching feature module, since they depend on business-rule tables defined
-- elsewhere in kme.py -- KME_AMOUNT_GUARDS / KME_DELETE_GUARDS -- not yet resolved):
--   * kme_install_amount_guards() -- per-table 'negative/invalid amount' guard
--     triggers (kme_guard_<table>_i / _u)
--   * kme_install_delete_guards()  -- per-table 'can't delete financial history'
--     guard triggers (kme_guard_<table>_d)
--   * kme_install_input_vat()      -- kme_iv_grn / kme_iv_exp_i / kme_iv_exp_u
--     (auto-links GRN/expense VAT into kme_doc_vat)
--   * kme_ledger_keep trigger       -- archives deleted transaction_ledger rows

-- ==== TABLES (90) ====

-- account_opening_balances
CREATE TABLE IF NOT EXISTS account_opening_balances (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    channel TEXT NOT NULL,
    amount REAL DEFAULT 0,
    as_on TEXT DEFAULT '',
    note TEXT DEFAULT '',
    updated_at TEXT DEFAULT ''
);

-- account_transfers
CREATE TABLE IF NOT EXISTS account_transfers (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    date TEXT NOT NULL,
    from_acc TEXT NOT NULL,
    to_acc TEXT NOT NULL,
    amount REAL NOT NULL DEFAULT 0,
    ref_no TEXT DEFAULT '',
    note TEXT DEFAULT '',
    created_by TEXT DEFAULT '',
    created_at TEXT DEFAULT ''
);

-- amc_contracts
CREATE TABLE IF NOT EXISTS amc_contracts (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    contract_no TEXT UNIQUE,
    date TEXT,
    client_name TEXT,
    client_phone TEXT,
    client_address TEXT,
    product_name TEXT,
    model TEXT,
    serial TEXT,
    start_date TEXT,
    end_date TEXT,
    frequency TEXT DEFAULT 'Monthly',
    visits_total INTEGER DEFAULT 12,
    visits_done INTEGER DEFAULT 0,
    amount REAL DEFAULT 0,
    paid_amount REAL DEFAULT 0,
    notes TEXT,
    active INTEGER DEFAULT 1
);

-- amc_visits
CREATE TABLE IF NOT EXISTS amc_visits (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    contract_id INTEGER,
    due_date TEXT,
    done_date TEXT,
    status TEXT DEFAULT 'Due',
    technician TEXT,
    checklist TEXT,
    notes TEXT
);

-- audit_log
CREATE TABLE IF NOT EXISTS audit_log (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    date TEXT,
    action TEXT,
    detail TEXT
);

-- barcode_scans
CREATE TABLE IF NOT EXISTS barcode_scans (
    scan_id INTEGER PRIMARY KEY AUTOINCREMENT,
    ts TEXT DEFAULT '',
    payload TEXT NOT NULL,
    context TEXT DEFAULT 'POS',
    matched_code TEXT DEFAULT '',
    action TEXT DEFAULT ''
);

-- cash_channel_daily
CREATE TABLE IF NOT EXISTS cash_channel_daily (
    day TEXT PRIMARY KEY,
    in_cash REAL DEFAULT 0,
    in_bank REAL DEFAULT 0,
    in_bkash REAL DEFAULT 0,
    in_nagad REAL DEFAULT 0,
    in_rocket REAL DEFAULT 0,
    in_card REAL DEFAULT 0,
    in_cheque REAL DEFAULT 0,
    out_cash REAL DEFAULT 0,
    out_bank REAL DEFAULT 0,
    out_bkash REAL DEFAULT 0,
    out_nagad REAL DEFAULT 0,
    out_rocket REAL DEFAULT 0,
    out_card REAL DEFAULT 0,
    out_cheque REAL DEFAULT 0,
    built_at TEXT
);

-- clients
CREATE TABLE IF NOT EXISTS clients (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    phone TEXT UNIQUE NOT NULL,
    company TEXT DEFAULT '',
    address TEXT DEFAULT '',
    due_amount REAL DEFAULT 0,
    notes TEXT DEFAULT '',
    vat_bin TEXT DEFAULT ''
);

-- cogs_daily
CREATE TABLE IF NOT EXISTS cogs_daily (
    day_key TEXT NOT NULL,
    product_id TEXT,
    name TEXT,
    qty REAL DEFAULT 0,
    line_total REAL DEFAULT 0,
    cost_total REAL DEFAULT 0,
    PRIMARY KEY (day_key, product_id, name)
);

-- customer_due_collections
CREATE TABLE IF NOT EXISTS customer_due_collections (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    receipt_no TEXT UNIQUE NOT NULL,
    date TEXT NOT NULL,
    customer_name TEXT NOT NULL,
    customer_phone TEXT NOT NULL,
    amount_paid REAL NOT NULL,
    payment_method TEXT DEFAULT 'Cash',
    notes TEXT,
    due_discount REAL DEFAULT 0,
    allocated_json TEXT DEFAULT '[]',
    created_by TEXT DEFAULT ''
);

-- daily_summary_cache
CREATE TABLE IF NOT EXISTS daily_summary_cache (
    cache_key TEXT PRIMARY KEY,
    today_key TEXT NOT NULL,
    payload_json TEXT NOT NULL,
    updated_at TEXT DEFAULT ''
);

-- daily_summary_rollup
CREATE TABLE IF NOT EXISTS daily_summary_rollup (
    day_key TEXT PRIMARY KEY,
    sale_count INTEGER DEFAULT 0,
    gross_sales REAL DEFAULT 0,
    sale_paid REAL DEFAULT 0,
    sale_due REAL DEFAULT 0,
    due_collected REAL DEFAULT 0,
    due_discount REAL DEFAULT 0,
    expenses_total REAL DEFAULT 0,
    return_total REAL DEFAULT 0,
    return_refund REAL DEFAULT 0,
    return_due_adj REAL DEFAULT 0,
    updated_at TEXT DEFAULT ''
);

-- day_closes
CREATE TABLE IF NOT EXISTS day_closes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    day_key TEXT NOT NULL,
    track TEXT NOT NULL,
    status TEXT DEFAULT 'CLOSED',
    closed_at TEXT DEFAULT '',
    closed_by TEXT DEFAULT '',
    override_reason TEXT DEFAULT '',
    cash_variance REAL DEFAULT 0,
    variance_posted INTEGER DEFAULT 0,
    UNIQUE(day_key, track)
);

-- direct_sell_advances
CREATE TABLE IF NOT EXISTS direct_sell_advances (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    date TEXT,
    customer_name TEXT DEFAULT '',
    customer_phone TEXT DEFAULT '',
    amount REAL DEFAULT 0,
    payment_method TEXT DEFAULT 'Cash',
    applied REAL DEFAULT 0,
    note TEXT DEFAULT '',
    status TEXT DEFAULT 'Open',
    ds_recon_period TEXT DEFAULT '',
    created_by TEXT DEFAULT '',
    created_at TEXT DEFAULT ''
);

-- direct_sell_channels
CREATE TABLE IF NOT EXISTS direct_sell_channels (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL UNIQUE,
    sort INTEGER DEFAULT 0,
    is_active INTEGER DEFAULT 1,
    created_at TEXT DEFAULT ''
);

-- direct_sell_collections
CREATE TABLE IF NOT EXISTS direct_sell_collections (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    date TEXT,
    bill_no TEXT,
    customer_name TEXT,
    customer_phone TEXT,
    amount REAL DEFAULT 0,
    payment_method TEXT DEFAULT 'Cash',
    allocated_json TEXT DEFAULT '[]',
    notes TEXT DEFAULT '',
    created_by TEXT DEFAULT '',
    created_at TEXT DEFAULT '',
    ds_recon_period TEXT DEFAULT '',
    cash_part REAL DEFAULT 0,
    advance_part REAL DEFAULT 0
);

-- direct_sell_exp_categories
CREATE TABLE IF NOT EXISTS direct_sell_exp_categories (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL UNIQUE,
    sort INTEGER DEFAULT 0,
    is_active INTEGER DEFAULT 1,
    created_at TEXT DEFAULT ''
);

-- direct_sell_expenses
CREATE TABLE IF NOT EXISTS direct_sell_expenses (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    date TEXT,
    category TEXT DEFAULT '',
    amount REAL DEFAULT 0,
    payment_method TEXT DEFAULT 'Cash',
    note TEXT DEFAULT '',
    ds_recon_period TEXT DEFAULT '',
    created_by TEXT DEFAULT '',
    created_at TEXT DEFAULT '',
    source TEXT DEFAULT 'USER'
);

-- direct_sell_reconciliations
CREATE TABLE IF NOT EXISTS direct_sell_reconciliations (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    period_type TEXT,
    period_key TEXT,
    final_sales REAL DEFAULT 0,
    actual_cost REAL DEFAULT 0,
    adj_expense REAL DEFAULT 0,
    adj_discount REAL DEFAULT 0,
    notes TEXT DEFAULT '',
    included_months TEXT DEFAULT '',
    posted_at TEXT,
    posted_by TEXT DEFAULT '',
    status TEXT DEFAULT 'POSTED',
    proposal_json TEXT DEFAULT '',
    cash_received REAL DEFAULT 0,
    due_outstanding REAL DEFAULT 0,
    est_profit REAL DEFAULT 0,
    channel_json TEXT DEFAULT '',
    modified INTEGER DEFAULT 0,
    purchase_json TEXT DEFAULT '[]',
    UNIQUE(period_type, period_key)
);

-- direct_sell_returns
CREATE TABLE IF NOT EXISTS direct_sell_returns (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    return_no TEXT,
    date TEXT,
    original_bill_no TEXT,
    customer_name TEXT,
    customer_phone TEXT,
    refund_amount REAL DEFAULT 0,
    refund_mode TEXT DEFAULT 'Cash',
    note TEXT DEFAULT '',
    ds_recon_period TEXT DEFAULT '',
    created_by TEXT DEFAULT '',
    created_at TEXT DEFAULT '',
    items_json TEXT DEFAULT '',
    cost_amount REAL DEFAULT 0,
    goods_action TEXT DEFAULT 'VENDOR',
    due_adjust REAL DEFAULT 0
);

-- eod_drafts
CREATE TABLE IF NOT EXISTS eod_drafts (
    day_key TEXT NOT NULL,
    track TEXT NOT NULL,
    draft_json TEXT DEFAULT '{}',
    updated_at TEXT DEFAULT '',
    PRIMARY KEY (day_key, track)
);

-- eod_fix_logs
CREATE TABLE IF NOT EXISTS eod_fix_logs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    idempotency_key TEXT UNIQUE,
    day_key TEXT DEFAULT '',
    track TEXT DEFAULT '',
    rule TEXT DEFAULT '',
    target TEXT DEFAULT '',
    detail TEXT DEFAULT '',
    source TEXT DEFAULT 'AUTO_RECONCILE',
    created_at TEXT DEFAULT ''
);

-- eod_locks
CREATE TABLE IF NOT EXISTS eod_locks (
    lock_key TEXT PRIMARY KEY,
    held_at TEXT DEFAULT '',
    held_by TEXT DEFAULT ''
);

-- eod_presets
CREATE TABLE IF NOT EXISTS eod_presets (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    grp TEXT DEFAULT '',
    name TEXT NOT NULL,
    frequency TEXT DEFAULT 'daily',
    required_at_eod INTEGER DEFAULT 0,
    sort INTEGER DEFAULT 0,
    is_active INTEGER DEFAULT 1
);

-- expense_categories
CREATE TABLE IF NOT EXISTS expense_categories (
    name TEXT PRIMARY KEY,
    monthly_budget REAL DEFAULT 0,
    active INTEGER DEFAULT 1
);

-- expense_payments
CREATE TABLE IF NOT EXISTS expense_payments (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    expense_id INTEGER NOT NULL,
    date TEXT NOT NULL,
    amount REAL NOT NULL,
    method TEXT DEFAULT 'Cash',
    ref TEXT DEFAULT '',
    notes TEXT DEFAULT '',
    source TEXT DEFAULT 'USER'
);

-- expenses
CREATE TABLE IF NOT EXISTS expenses (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    date TEXT NOT NULL,
    category TEXT NOT NULL,
    amount REAL NOT NULL,
    payment_method TEXT DEFAULT 'Cash',
    description TEXT,
    voucher_no TEXT DEFAULT '',
    payee TEXT DEFAULT '',
    ref_no TEXT DEFAULT '',
    base_amount REAL DEFAULT 0,
    tax_amount REAL DEFAULT 0,
    status TEXT DEFAULT 'Paid',
    paid_amount REAL DEFAULT 0,
    recurring TEXT DEFAULT 'No',
    voided INTEGER DEFAULT 0,
    void_reason TEXT DEFAULT '',
    created_at TEXT DEFAULT '',
    updated_at TEXT DEFAULT '',
    source TEXT DEFAULT 'USER'
);

-- fin_daily
CREATE TABLE IF NOT EXISTS fin_daily (
    day_key TEXT PRIMARY KEY,
    inv_cnt INTEGER DEFAULT 0,
    gross_sales REAL DEFAULT 0,
    sales_discount REAL DEFAULT 0,
    no_detail_cnt INTEGER DEFAULT 0,
    due_discount REAL DEFAULT 0,
    built_at TEXT
);

-- fin_snapshot
CREATE TABLE IF NOT EXISTS fin_snapshot (
    k TEXT PRIMARY KEY,
    payload TEXT,
    built_at TEXT,
    row_count INTEGER DEFAULT 0
);

-- grn_header
CREATE TABLE IF NOT EXISTS grn_header (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    grn_no TEXT UNIQUE,
    date TEXT,
    vendor_name TEXT,
    vendor_phone TEXT,
    invoice_no TEXT,
    challan_no TEXT,
    subtotal REAL DEFAULT 0,
    discount REAL DEFAULT 0,
    total REAL DEFAULT 0,
    paid_amount REAL DEFAULT 0,
    due_amount REAL DEFAULT 0,
    status TEXT DEFAULT 'Unpaid',
    source TEXT DEFAULT 'MANUAL',
    notes TEXT,
    created_by TEXT,
    created_at TEXT,
    rebate_amount REAL DEFAULT 0,
    landed_cost_total REAL DEFAULT 0,
    payment_alloc_json TEXT DEFAULT '[]',
    ds_recon_id INTEGER DEFAULT 0
);

-- grn_items
CREATE TABLE IF NOT EXISTS grn_items (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    grn_id INTEGER,
    code TEXT,
    name TEXT,
    uom TEXT,
    qty REAL DEFAULT 0,
    rate REAL DEFAULT 0,
    total REAL DEFAULT 0,
    note TEXT,
    bonus_qty REAL DEFAULT 0,
    batch_id INTEGER,
    batch_barcode TEXT DEFAULT '',
    expiry_date TEXT DEFAULT '',
    serials_json TEXT DEFAULT '[]',
    landed_cost_share REAL DEFAULT 0,
    effective_rate REAL DEFAULT 0,
    warranty_start TEXT DEFAULT '',
    warranty_months INTEGER DEFAULT 0,
    warranty_end TEXT DEFAULT ''
);

-- grn_payments
CREATE TABLE IF NOT EXISTS grn_payments (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    grn_id INTEGER,
    grn_no TEXT,
    date TEXT,
    amount REAL DEFAULT 0,
    method TEXT DEFAULT 'Cash',
    reference TEXT,
    note TEXT,
    created_at TEXT
);

-- kme_balance_events
CREATE TABLE IF NOT EXISTS kme_balance_events(
    id INTEGER PRIMARY KEY,
    kind TEXT NOT NULL,
    source_id INTEGER,
    party_key TEXT,
    effective_date TEXT NOT NULL,
    delta REAL NOT NULL,
    note TEXT DEFAULT ''
);

-- kme_cash_counts
CREATE TABLE IF NOT EXISTS kme_cash_counts (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    cdate TEXT NOT NULL,
    shift TEXT DEFAULT 'Day',
    username TEXT DEFAULT '',
    opening REAL DEFAULT 0,
    expected REAL DEFAULT 0,
    counted REAL DEFAULT 0,
    over_short REAL DEFAULT 0,
    status TEXT DEFAULT 'OPEN',
    journal_id INTEGER DEFAULT 0,
    notes TEXT DEFAULT '',
    created_at TEXT DEFAULT '',
    closed_at TEXT DEFAULT ''
);

-- kme_cash_denoms
CREATE TABLE IF NOT EXISTS kme_cash_denoms (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    count_id INTEGER NOT NULL,
    denom REAL DEFAULT 0,
    qty INTEGER DEFAULT 0,
    value REAL DEFAULT 0
);

-- kme_contacts
CREATE TABLE IF NOT EXISTS kme_contacts (
    phone TEXT PRIMARY KEY,
    name TEXT DEFAULT '',
    source TEXT DEFAULT '',
    is_member INTEGER DEFAULT 0,
    promo_ok INTEGER DEFAULT 0,
    added_at TEXT
);

-- kme_credit_events
CREATE TABLE IF NOT EXISTS kme_credit_events(
    id INTEGER PRIMARY KEY,
    credit_id INTEGER,
    effective_date TEXT NOT NULL,
    delta REAL NOT NULL,
    note TEXT DEFAULT ''
);

-- kme_doc_vat
CREATE TABLE IF NOT EXISTS kme_doc_vat (
    kind TEXT NOT NULL,
    doc_id INTEGER NOT NULL,
    amount REAL NOT NULL,
    PRIMARY KEY (kind, doc_id)
);

-- kme_ds_return_effects
CREATE TABLE IF NOT EXISTS kme_ds_return_effects (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    recon_id INTEGER NOT NULL,
    date TEXT,
    stock_value REAL DEFAULT 0,
    credit_applied REAL DEFAULT 0,
    credit_excess REAL DEFAULT 0,
    vat REAL DEFAULT 0
);

-- kme_fx_reval
CREATE TABLE IF NOT EXISTS kme_fx_reval (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    pkey TEXT NOT NULL,
    currency TEXT NOT NULL,
    qty REAL DEFAULT 0,
    rate_old REAL DEFAULT 0,
    rate_new REAL DEFAULT 0,
    bdt_old REAL DEFAULT 0,
    bdt_new REAL DEFAULT 0,
    gain_loss REAL DEFAULT 0,
    journal_id INTEGER DEFAULT 0,
    created_at TEXT DEFAULT ''
);

-- kme_gl_accounts
CREATE TABLE IF NOT EXISTS kme_gl_accounts (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    code TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL,
    aclass TEXT NOT NULL,
    normal TEXT DEFAULT 'DR',
    is_system INTEGER DEFAULT 1,
    is_active INTEGER DEFAULT 1,
    notes TEXT DEFAULT '',
    created_at TEXT DEFAULT ''
);

-- kme_gl_journal
CREATE TABLE IF NOT EXISTS kme_gl_journal (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    jdate TEXT NOT NULL,
    period TEXT DEFAULT '',
    src_type TEXT DEFAULT '',
    src_no TEXT DEFAULT '',
    description TEXT DEFAULT '',
    amount REAL DEFAULT 0,
    status TEXT DEFAULT 'POSTED',
    created_at TEXT DEFAULT '',
    created_by TEXT DEFAULT '',
    posted_at TEXT DEFAULT '',
    posted_by TEXT DEFAULT '',
    reversal_of INTEGER DEFAULT 0,
    reversed_from INTEGER DEFAULT 0,
    locked INTEGER DEFAULT 0,
    note TEXT DEFAULT ''
);

-- kme_gl_line
CREATE TABLE IF NOT EXISTS kme_gl_line (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    journal_id INTEGER NOT NULL,
    account_code TEXT NOT NULL,
    debit REAL DEFAULT 0,
    credit REAL DEFAULT 0,
    memo TEXT DEFAULT ''
);

-- kme_income
CREATE TABLE IF NOT EXISTS kme_income (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    date TEXT NOT NULL,
    kind TEXT NOT NULL,
    ref TEXT NOT NULL,
    party TEXT DEFAULT '',
    phone TEXT DEFAULT '',
    amount REAL NOT NULL CHECK(amount>0 AND amount<=1e11),
    method TEXT NOT NULL,
    note TEXT DEFAULT '',
    created_by TEXT DEFAULT ''
);

-- kme_ledger_removed
CREATE TABLE IF NOT EXISTS kme_ledger_removed (
    removed_at TEXT,
    row_json TEXT,
    ref_no TEXT,
    entry_type TEXT
);

-- kme_member_usage
CREATE TABLE IF NOT EXISTS kme_member_usage (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    member_id INTEGER,
    plan_name TEXT DEFAULT '',
    bill_no TEXT DEFAULT '',
    sale_date TEXT DEFAULT '',
    subtotal REAL DEFAULT 0,
    discount_given REAL DEFAULT 0,
    created_at TEXT DEFAULT ''
);

-- kme_members
CREATE TABLE IF NOT EXISTS kme_members (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    client_id INTEGER DEFAULT 0,
    plan_id INTEGER DEFAULT 0,
    member_code TEXT UNIQUE,
    member_name TEXT NOT NULL,
    member_phone TEXT NOT NULL,
    email TEXT DEFAULT '',
    address TEXT DEFAULT '',
    discount_pct REAL DEFAULT 0,
    discount_amount REAL DEFAULT 0,
    start_date TEXT DEFAULT '',
    end_date TEXT DEFAULT '',
    status TEXT DEFAULT 'Active',
    uses_count INTEGER DEFAULT 0,
    max_uses INTEGER DEFAULT 0,
    total_discount REAL DEFAULT 0,
    points_earned REAL DEFAULT 0,
    notes TEXT DEFAULT '',
    created_by TEXT DEFAULT '',
    created_at TEXT DEFAULT ''
);

-- kme_membership_plans
CREATE TABLE IF NOT EXISTS kme_membership_plans (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL UNIQUE,
    discount_pct REAL DEFAULT 0,
    discount_amount REAL DEFAULT 0,
    min_bill REAL DEFAULT 0,
    valid_days INTEGER DEFAULT 365,
    max_uses INTEGER DEFAULT 0,
    points_rate REAL DEFAULT 0,
    is_active INTEGER DEFAULT 1,
    notes TEXT DEFAULT '',
    created_at TEXT DEFAULT ''
);

-- kme_partitions
CREATE TABLE IF NOT EXISTS kme_partitions (
    base TEXT,
    ym TEXT,
    table_name TEXT,
    row_count INTEGER DEFAULT 0,
    created_at TEXT DEFAULT '',
    PRIMARY KEY (base, ym)
);

-- kme_points
CREATE TABLE IF NOT EXISTS kme_points (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    date TEXT,
    phone TEXT NOT NULL,
    name TEXT DEFAULT '',
    ref TEXT NOT NULL,
    kind TEXT NOT NULL,
    points REAL NOT NULL,
    value REAL DEFAULT 0,
    note TEXT DEFAULT '',
    UNIQUE(ref, kind, phone)
);

-- kme_serial_warranty_before
CREATE TABLE IF NOT EXISTS kme_serial_warranty_before (
    serial_no TEXT PRIMARY KEY,
    warranty_start TEXT,
    warranty_end TEXT
);

-- kme_sms_log
CREATE TABLE IF NOT EXISTS kme_sms_log (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    date TEXT,
    phone TEXT,
    kind TEXT,
    ref TEXT DEFAULT '',
    status TEXT,
    detail TEXT,
    message TEXT
);

-- kme_tax_period
CREATE TABLE IF NOT EXISTS kme_tax_period (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    ptype TEXT NOT NULL,
    pkey TEXT NOT NULL UNIQUE,
    bin_no TEXT DEFAULT '',
    return_no TEXT DEFAULT '',
    date_from TEXT DEFAULT '',
    date_to TEXT DEFAULT '',
    due_date TEXT DEFAULT '',
    vat_output REAL DEFAULT 0,
    vat_input REAL DEFAULT 0,
    vat_net REAL DEFAULT 0,
    turnover_tax REAL DEFAULT 0,
    ait_receivable REAL DEFAULT 0,
    income_tax_floor REAL DEFAULT 0,
    fx_gain REAL DEFAULT 0,
    fx_loss REAL DEFAULT 0,
    cash_over REAL DEFAULT 0,
    cash_short REAL DEFAULT 0,
    sales_gross REAL DEFAULT 0,
    sales_base REAL DEFAULT 0,
    purchase_gross REAL DEFAULT 0,
    status TEXT DEFAULT 'OPEN',
    posted_at TEXT DEFAULT '',
    posted_by TEXT DEFAULT '',
    locked_by TEXT DEFAULT '',
    reversed_at TEXT DEFAULT '',
    note TEXT DEFAULT ''
);

-- kme_vat_payments
CREATE TABLE IF NOT EXISTS kme_vat_payments (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    date TEXT NOT NULL,
    period TEXT DEFAULT '',
    amount REAL NOT NULL,
    method TEXT NOT NULL,
    challan_no TEXT DEFAULT '',
    note TEXT DEFAULT '',
    created_by TEXT DEFAULT '',
    created_at TEXT,
    voided INTEGER DEFAULT 0
);

-- kme_vat_rates
CREATE TABLE IF NOT EXISTS kme_vat_rates (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    category TEXT NOT NULL,
    kind TEXT DEFAULT 'VAT',
    rate_pct REAL DEFAULT 0,
    fixed_amount REAL DEFAULT 0,
    sro_ref TEXT DEFAULT '',
    effective_from TEXT DEFAULT '',
    effective_to TEXT DEFAULT '',
    is_active INTEGER DEFAULT 1,
    notes TEXT DEFAULT ''
);

-- kme_vendor_credits
CREATE TABLE IF NOT EXISTS kme_vendor_credits (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    date TEXT,
    vendor_name TEXT,
    amount REAL NOT NULL,
    recon_id INTEGER,
    received_date TEXT DEFAULT '',
    method TEXT DEFAULT ''
);

-- kme_wa_log
CREATE TABLE IF NOT EXISTS kme_wa_log (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    date TEXT,
    phone TEXT,
    name TEXT,
    kind TEXT,
    ref TEXT DEFAULT '',
    status TEXT,
    detail TEXT DEFAULT ''
);

-- kme_warehouses
CREATE TABLE IF NOT EXISTS kme_warehouses (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT UNIQUE NOT NULL,
    address TEXT DEFAULT ''
);

-- kme_warranty
CREATE TABLE IF NOT EXISTS kme_warranty (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    bill_no TEXT NOT NULL,
    sale_date TEXT,
    code TEXT NOT NULL,
    product TEXT,
    serial TEXT DEFAULT '',
    qty REAL DEFAULT 1,
    returned REAL DEFAULT 0,
    customer TEXT,
    phone TEXT,
    months INTEGER DEFAULT 0,
    start_date TEXT,
    end_date TEXT,
    batch_id INTEGER DEFAULT 0,
    grn_no TEXT,
    vendor TEXT,
    purchase_date TEXT,
    vendor_end TEXT,
    sale_mode TEXT,
    manual INTEGER DEFAULT 0,
    notes TEXT DEFAULT ''
);

-- kme_webhook_log
CREATE TABLE IF NOT EXISTS kme_webhook_log (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    ts TEXT,
    event TEXT,
    url TEXT,
    status TEXT,
    attempts INTEGER DEFAULT 0,
    error TEXT DEFAULT ''
);

-- kme_webhooks
CREATE TABLE IF NOT EXISTS kme_webhooks (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    url TEXT,
    secret TEXT,
    event TEXT DEFAULT '*',
    active INTEGER DEFAULT 1,
    created_at TEXT DEFAULT ''
);

-- kme_wh_moves
CREATE TABLE IF NOT EXISTS kme_wh_moves (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    date TEXT,
    code TEXT,
    qty REAL,
    from_wh INTEGER,
    to_wh INTEGER,
    note TEXT,
    created_by TEXT
);

-- kme_wh_stock
CREATE TABLE IF NOT EXISTS kme_wh_stock (
    warehouse_id INTEGER NOT NULL,
    code TEXT NOT NULL,
    qty REAL NOT NULL CHECK(qty>=0),
    PRIMARY KEY(warehouse_id, code)
);

-- meta
CREATE TABLE IF NOT EXISTS meta (
    key TEXT PRIMARY KEY,
    value TEXT
);

-- monthly_summary_rollup
CREATE TABLE IF NOT EXISTS monthly_summary_rollup (
    month_key TEXT PRIMARY KEY,
    sale_count INTEGER DEFAULT 0,
    gross_sales REAL DEFAULT 0,
    sale_paid REAL DEFAULT 0,
    sale_due REAL DEFAULT 0,
    due_collected REAL DEFAULT 0,
    due_discount REAL DEFAULT 0,
    expenses_total REAL DEFAULT 0,
    return_total REAL DEFAULT 0,
    return_refund REAL DEFAULT 0,
    return_due_adj REAL DEFAULT 0,
    updated_at TEXT DEFAULT ''
);

-- party_due_rollup
CREATE TABLE IF NOT EXISTS party_due_rollup (
    party_key TEXT PRIMARY KEY,
    party_name TEXT DEFAULT '',
    party_phone TEXT DEFAULT '',
    invoice_due REAL DEFAULT 0,
    collected_amt REAL DEFAULT 0,
    due_discount REAL DEFAULT 0,
    return_due_adj REAL DEFAULT 0,
    updated_at TEXT DEFAULT '',
    k_phone TEXT DEFAULT '',
    k_name TEXT DEFAULT ''
);

-- party_opening_balances
CREATE TABLE IF NOT EXISTS party_opening_balances (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    party_type TEXT NOT NULL,
    party_key TEXT NOT NULL,
    party_name TEXT DEFAULT '',
    party_phone TEXT DEFAULT '',
    amount REAL DEFAULT 0,
    as_on TEXT DEFAULT '',
    note TEXT DEFAULT '',
    created_at TEXT DEFAULT ''
);

-- price_history
CREATE TABLE IF NOT EXISTS price_history (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    date TEXT,
    code TEXT,
    old_buy REAL,
    new_buy REAL,
    old_sell REAL,
    new_sell REAL,
    note TEXT
);

-- product_barcodes
CREATE TABLE IF NOT EXISTS product_barcodes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    product_id TEXT NOT NULL,
    barcode_value TEXT NOT NULL UNIQUE,
    label TEXT DEFAULT '',
    created_at TEXT DEFAULT ''
);

-- product_batches
CREATE TABLE IF NOT EXISTS product_batches (
    batch_id INTEGER PRIMARY KEY AUTOINCREMENT,
    product_id TEXT NOT NULL,
    grn_id INTEGER,
    grn_no TEXT DEFAULT '',
    batch_barcode TEXT DEFAULT '',
    purchase_date TEXT DEFAULT '',
    purchase_rate REAL DEFAULT 0,
    effective_rate REAL DEFAULT 0,
    sales_rate REAL DEFAULT 0,
    qty_in REAL DEFAULT 0,
    bonus_qty REAL DEFAULT 0,
    qty_remaining REAL DEFAULT 0,
    expiry_date TEXT DEFAULT '',
    serials_json TEXT DEFAULT '[]',
    landed_cost REAL DEFAULT 0,
    warranty_start TEXT DEFAULT '',
    warranty_months INTEGER DEFAULT 0,
    warranty_end TEXT DEFAULT '',
    note TEXT DEFAULT '',
    created_at TEXT DEFAULT ''
);

-- product_serials
CREATE TABLE IF NOT EXISTS product_serials (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    product_id TEXT NOT NULL,
    batch_id INTEGER,
    grn_no TEXT DEFAULT '',
    serial_no TEXT NOT NULL UNIQUE,
    status TEXT DEFAULT 'IN_STOCK',
    sale_bill_no TEXT DEFAULT '',
    warranty_end TEXT DEFAULT '',
    notes TEXT DEFAULT '',
    created_at TEXT DEFAULT '',
    warranty_start TEXT DEFAULT '',
    replaced_by TEXT DEFAULT ''
);

-- products
CREATE TABLE IF NOT EXISTS products (
    code TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    price REAL NOT NULL,
    purchase_price REAL NOT NULL,
    stock INTEGER NOT NULL,
    uom TEXT DEFAULT 'pcs',
    item_type TEXT DEFAULT 'Stocked',
    primary_barcode TEXT DEFAULT '',
    category TEXT DEFAULT '',
    tax_percent REAL DEFAULT 0,
    is_active INTEGER DEFAULT 1,
    reorder_level INTEGER DEFAULT 0,
    track_serial INTEGER DEFAULT 0,
    track_expiry INTEGER DEFAULT 0,
    warranty_start TEXT DEFAULT '',
    warranty_months INTEGER DEFAULT 0,
    warranty_end TEXT DEFAULT ''
);

-- purchases
CREATE TABLE IF NOT EXISTS purchases (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    date TEXT NOT NULL,
    code TEXT NOT NULL,
    name TEXT NOT NULL,
    vendor_name TEXT DEFAULT 'General Supplier',
    purchase_price REAL NOT NULL,
    qty REAL NOT NULL,
    total REAL NOT NULL,
    grn_no TEXT DEFAULT ''
);

-- quotations
CREATE TABLE IF NOT EXISTS quotations (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    quote_no TEXT UNIQUE,
    date TEXT NOT NULL,
    valid_until TEXT DEFAULT '',
    customer_name TEXT DEFAULT '',
    customer_phone TEXT DEFAULT '',
    customer_address TEXT DEFAULT '',
    items_json TEXT DEFAULT '[]',
    subtotal REAL DEFAULT 0,
    discount REAL DEFAULT 0,
    total REAL DEFAULT 0,
    status TEXT DEFAULT 'Open',
    converted_bill_no TEXT DEFAULT '',
    notes TEXT DEFAULT '',
    created_by TEXT DEFAULT '',
    created_at TEXT DEFAULT ''
);

-- sales
CREATE TABLE IF NOT EXISTS sales (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    bill_no TEXT NOT NULL UNIQUE,
    date TEXT NOT NULL,
    customer_name TEXT DEFAULT 'Walking Customer',
    customer_phone TEXT DEFAULT '',
    items_count INTEGER NOT NULL,
    details TEXT NOT NULL,
    subtotal REAL NOT NULL,
    discount REAL DEFAULT 0,
    total REAL NOT NULL,
    paid_amount REAL NOT NULL,
    due_amount REAL DEFAULT 0,
    payment_method TEXT DEFAULT 'Cash',
    items_data TEXT DEFAULT '',
    customer_address TEXT DEFAULT '',
    tendered_amount REAL DEFAULT 0,
    change_amount REAL DEFAULT 0,
    return_adjusted REAL DEFAULT 0,
    net_due_live REAL DEFAULT 0,
    status TEXT DEFAULT 'Completed',
    sale_mode TEXT DEFAULT 'STOCK_SELL',
    ds_recon_period TEXT DEFAULT '',
    member_id INTEGER DEFAULT 0,
    member_plan TEXT DEFAULT '',
    discount_pct REAL DEFAULT 0,
    vat_mode TEXT DEFAULT 'NONE',
    vat_rate_used REAL DEFAULT 0,
    vat_base REAL DEFAULT 0,
    vat_amount REAL DEFAULT 0,
    tax_amount REAL DEFAULT 0,
    buyer_bin TEXT DEFAULT '',
    fx_code TEXT DEFAULT '',
    fx_rate REAL DEFAULT 0,
    fx_bdt REAL DEFAULT 0,
    gl_posted INTEGER DEFAULT 0,
    created_by TEXT DEFAULT '',
    shadow_vat REAL DEFAULT 0,
    shadow_tax REAL DEFAULT 0
);

-- sales_details
CREATE TABLE IF NOT EXISTS sales_details (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    sale_id INTEGER,
    bill_no TEXT,
    product_id TEXT,
    batch_id INTEGER,
    barcode TEXT DEFAULT '',
    name TEXT,
    qty REAL DEFAULT 0,
    unit_price REAL DEFAULT 0,
    cost_price REAL DEFAULT 0,
    discount REAL DEFAULT 0,
    line_total REAL DEFAULT 0,
    serial_no TEXT DEFAULT '',
    expiry_date TEXT DEFAULT '',
    created_at TEXT DEFAULT ''
);

-- sales_return_items
CREATE TABLE IF NOT EXISTS sales_return_items (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    return_id INTEGER,
    return_no TEXT,
    product_id TEXT,
    batch_id INTEGER,
    barcode TEXT DEFAULT '',
    name TEXT,
    qty REAL DEFAULT 0,
    unit_price REAL DEFAULT 0,
    line_total REAL DEFAULT 0,
    restock_mode TEXT DEFAULT 'SELLABLE',
    reason TEXT DEFAULT '',
    cost_total REAL DEFAULT NULL
);

-- sales_returns
CREATE TABLE IF NOT EXISTS sales_returns (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    return_no TEXT UNIQUE,
    date TEXT,
    original_bill_no TEXT,
    customer_name TEXT DEFAULT '',
    customer_phone TEXT DEFAULT '',
    subtotal REAL DEFAULT 0,
    refund_amount REAL DEFAULT 0,
    refund_mode TEXT DEFAULT 'Cash',
    adjust_due_amount REAL DEFAULT 0,
    store_credit_amount REAL DEFAULT 0,
    note TEXT DEFAULT '',
    created_by TEXT DEFAULT '',
    created_at TEXT DEFAULT ''
);

-- service_history
CREATE TABLE IF NOT EXISTS service_history (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    ticket_id INTEGER,
    date TEXT,
    action TEXT,
    detail TEXT
);

-- service_parts
CREATE TABLE IF NOT EXISTS service_parts (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    ticket_id INTEGER,
    date TEXT,
    code TEXT,
    name TEXT,
    qty REAL,
    rate REAL,
    total REAL,
    cost_total REAL DEFAULT 0,
    note TEXT
);

-- service_technicians
CREATE TABLE IF NOT EXISTS service_technicians (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT UNIQUE,
    phone TEXT,
    active INTEGER DEFAULT 1
);

-- service_tickets
CREATE TABLE IF NOT EXISTS service_tickets (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    ticket_no TEXT UNIQUE,
    date TEXT,
    client_name TEXT,
    client_phone TEXT,
    client_address TEXT,
    product_name TEXT,
    model TEXT,
    serial TEXT,
    service_type TEXT DEFAULT 'Paid',
    status TEXT DEFAULT 'Received',
    fault_desc TEXT,
    accessories TEXT,
    photo_path TEXT,
    warranty_note TEXT,
    technician TEXT,
    location TEXT DEFAULT 'In-House Lab',
    diagnosis TEXT,
    est_parts REAL DEFAULT 0,
    est_service REAL DEFAULT 0,
    est_total REAL DEFAULT 0,
    approval TEXT DEFAULT 'Pending',
    parts_total REAL DEFAULT 0,
    service_charge REAL DEFAULT 0,
    final_amount REAL DEFAULT 0,
    paid_amount REAL DEFAULT 0,
    due_amount REAL DEFAULT 0,
    payment_method TEXT DEFAULT 'Cash',
    delivery_date TEXT,
    gate_pass_no TEXT,
    notes TEXT,
    amc_id INTEGER DEFAULT 0,
    sla_days INTEGER DEFAULT 7,
    updated TEXT,
    collected_later REAL DEFAULT 0
);

-- staff_users
CREATE TABLE IF NOT EXISTS staff_users (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    username TEXT NOT NULL UNIQUE,
    full_name TEXT DEFAULT '',
    password_hash TEXT NOT NULL,
    role TEXT DEFAULT 'Cashier',
    active INTEGER DEFAULT 1,
    created_at TEXT DEFAULT '',
    permissions_json TEXT DEFAULT ''
);

-- store_credits
CREATE TABLE IF NOT EXISTS store_credits (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    credit_no TEXT UNIQUE,
    date TEXT,
    customer_name TEXT DEFAULT '',
    customer_phone TEXT DEFAULT '',
    original_bill_no TEXT DEFAULT '',
    amount REAL DEFAULT 0,
    balance REAL DEFAULT 0,
    status TEXT DEFAULT 'Open',
    note TEXT DEFAULT '',
    created_at TEXT DEFAULT '',
    used_at TEXT DEFAULT ''
);

-- sys_security
CREATE TABLE IF NOT EXISTS sys_security (
    id INTEGER PRIMARY KEY,
    license_key TEXT,
    last_used_date TEXT,
    hw_hash TEXT DEFAULT '',
    guard_blob TEXT
);

-- transaction_ledger
CREATE TABLE IF NOT EXISTS transaction_ledger (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    ts TEXT NOT NULL,
    entry_type TEXT NOT NULL,
    ref_no TEXT DEFAULT '',
    party_type TEXT DEFAULT '',
    party_name TEXT DEFAULT '',
    party_phone TEXT DEFAULT '',
    debit REAL DEFAULT 0,
    credit REAL DEFAULT 0,
    due_delta REAL DEFAULT 0,
    due_discount REAL DEFAULT 0,
    balance_after REAL DEFAULT 0,
    method TEXT DEFAULT '',
    note TEXT DEFAULT '',
    meta_json TEXT DEFAULT '{}',
    created_by TEXT DEFAULT ''
);

-- uom_master
CREATE TABLE IF NOT EXISTS uom_master (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL UNIQUE,
    sort INTEGER DEFAULT 0,
    is_active INTEGER DEFAULT 1,
    created_at TEXT DEFAULT ''
);

-- vendor_ledger
CREATE TABLE IF NOT EXISTS vendor_ledger (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    date TEXT NOT NULL,
    vendor_name TEXT NOT NULL,
    vendor_phone TEXT,
    bill_no TEXT,
    total_bill REAL DEFAULT 0,
    paid_amount REAL DEFAULT 0,
    due_amount REAL DEFAULT 0,
    notes TEXT
);

-- vendor_opening_payments
CREATE TABLE IF NOT EXISTS vendor_opening_payments (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    date TEXT DEFAULT '',
    vendor_id INTEGER,
    vendor_name TEXT DEFAULT '',
    amount REAL DEFAULT 0,
    payment_method TEXT DEFAULT 'Cash',
    note TEXT DEFAULT '',
    created_by TEXT DEFAULT ''
);

-- vendors
CREATE TABLE IF NOT EXISTS vendors (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    phone TEXT DEFAULT '',
    company TEXT DEFAULT '',
    address TEXT DEFAULT '',
    due_payable REAL DEFAULT 0,
    notes TEXT DEFAULT ''
);

-- ==== INDEXES (114) ====

CREATE INDEX IF NOT EXISTS idx_wr_bill ON kme_warranty(bill_no);
CREATE INDEX IF NOT EXISTS idx_wr_serial ON kme_warranty(serial);
CREATE INDEX IF NOT EXISTS idx_wr_end ON kme_warranty(end_date);
CREATE INDEX IF NOT EXISTS idx_wr_code ON kme_warranty(code);
CREATE INDEX IF NOT EXISTS idx_wr_serial_lower ON kme_warranty(LOWER(serial));
CREATE INDEX IF NOT EXISTS idx_points_phone ON kme_points(phone);
CREATE INDEX IF NOT EXISTS idx_whs_code ON kme_wh_stock(code);
CREATE INDEX IF NOT EXISTS idx_income_date ON kme_income(date);
CREATE INDEX IF NOT EXISTS idx_srv_open_status ON service_tickets(status, date, sla_days) WHERE status NOT IN ('Delivered','Cancelled');
CREATE INDEX IF NOT EXISTS idx_srv_serial_upper ON service_tickets(UPPER(serial), date) WHERE serial IS NOT NULL AND serial <> '';
CREATE INDEX IF NOT EXISTS idx_sales_details_sale_prod ON sales_details(sale_id, product_id, name, qty, line_total, cost_price);
CREATE INDEX IF NOT EXISTS idx_sales_details_serial ON sales_details(serial_no) WHERE serial_no IS NOT NULL AND serial_no <> '';
CREATE INDEX IF NOT EXISTS idx_grn_items_gid_code ON grn_items(grn_id, code, name, qty, rate, total);
CREATE INDEX IF NOT EXISTS idx_cdc_date ON customer_due_collections(date);
CREATE INDEX IF NOT EXISTS idx_expenses_date ON expenses(date);
CREATE INDEX IF NOT EXISTS idx_sr_date ON sales_returns(date);
CREATE INDEX IF NOT EXISTS idx_sales_date_id ON sales(date, id);
CREATE INDEX IF NOT EXISTS idx_sales_active_id ON sales(id DESC) WHERE COALESCE(status,'Completed')!='Cancelled';
CREATE INDEX IF NOT EXISTS idx_sales_due_date ON sales(date, due_amount) WHERE due_amount > 0.0001 AND COALESCE(status,'Completed')!='Cancelled';
CREATE INDEX IF NOT EXISTS idx_clients_due ON clients(due_amount) WHERE due_amount > 0.001;
CREATE INDEX IF NOT EXISTS idx_cdc_alloc ON customer_due_collections(date) WHERE allocated_json IS NOT NULL AND allocated_json <> '';
CREATE INDEX IF NOT EXISTS idx_vl_vendor_id ON vendor_ledger(LOWER(vendor_name), id);
CREATE INDEX IF NOT EXISTS idx_vendors_name_nocase ON vendors(name COLLATE NOCASE);
CREATE INDEX IF NOT EXISTS idx_purchases_date_id ON purchases(date, id);
CREATE INDEX IF NOT EXISTS idx_cdc_phone ON customer_due_collections(customer_phone);
CREATE INDEX IF NOT EXISTS idx_cdc_name ON customer_due_collections(customer_name);
CREATE INDEX IF NOT EXISTS idx_exp_cat_date ON expenses(category, date);
CREATE INDEX IF NOT EXISTS idx_sales_mode_date ON sales(sale_mode, date);
CREATE INDEX IF NOT EXISTS idx_sret_bill ON sales_returns(original_bill_no);
CREATE INDEX IF NOT EXISTS idx_sales_gl_pending ON sales(date) WHERE COALESCE(gl_posted,0)=0;
CREATE INDEX IF NOT EXISTS idx_ledger_ref ON transaction_ledger(ref_no, entry_type);
CREATE INDEX IF NOT EXISTS idx_sales_day ON sales(substr(date,1,10));
CREATE INDEX IF NOT EXISTS idx_exp_day ON expenses(substr(date,1,10));
CREATE INDEX IF NOT EXISTS idx_cdc_day ON customer_due_collections(substr(date,1,10));
CREATE INDEX IF NOT EXISTS idx_exppay_exp ON expense_payments(expense_id);
CREATE INDEX IF NOT EXISTS idx_exppay_date ON expense_payments(date);
CREATE INDEX IF NOT EXISTS idx_pob_key ON party_opening_balances(party_type, party_key);
CREATE INDEX IF NOT EXISTS idx_sales_cphone ON sales(customer_phone);
CREATE INDEX IF NOT EXISTS idx_sales_cname ON sales(customer_name);
CREATE INDEX IF NOT EXISTS idx_sales_status ON sales(status);
CREATE INDEX IF NOT EXISTS idx_sales_date_status ON sales(date, status);
CREATE INDEX IF NOT EXISTS idx_sales_due ON sales(due_amount);
CREATE INDEX IF NOT EXISTS idx_sales_details_product ON sales_details(product_id);
CREATE INDEX IF NOT EXISTS idx_purchases_code ON purchases(code);
CREATE INDEX IF NOT EXISTS idx_purchases_vendor ON purchases(vendor_name);
CREATE INDEX IF NOT EXISTS idx_products_name ON products(name);
CREATE INDEX IF NOT EXISTS idx_clients_name ON clients(name);
CREATE INDEX IF NOT EXISTS idx_vendors_name ON vendors(name);
CREATE INDEX IF NOT EXISTS idx_vendors_phone ON vendors(phone);
CREATE INDEX IF NOT EXISTS idx_vendor_ledger_name ON vendor_ledger(vendor_name);
CREATE INDEX IF NOT EXISTS idx_vendor_ledger_phone ON vendor_ledger(vendor_phone);
CREATE INDEX IF NOT EXISTS idx_vendor_ledger_date ON vendor_ledger(date);
CREATE INDEX IF NOT EXISTS idx_ledger_party_phone ON transaction_ledger(party_phone);
CREATE INDEX IF NOT EXISTS idx_ledger_type ON transaction_ledger(entry_type);
CREATE INDEX IF NOT EXISTS idx_sr_phone ON sales_returns(customer_phone);
CREATE INDEX IF NOT EXISTS idx_audit_date ON audit_log(date);
CREATE INDEX IF NOT EXISTS idx_grn_hdr_date ON grn_header(date);
CREATE INDEX IF NOT EXISTS idx_grn_hdr_vendor ON grn_header(vendor_name);
CREATE INDEX IF NOT EXISTS idx_grn_hdr_due ON grn_header(due_amount);
CREATE INDEX IF NOT EXISTS idx_grn_hdr_status ON grn_header(status);
CREATE INDEX IF NOT EXISTS idx_grn_items_code ON grn_items(code);
CREATE INDEX IF NOT EXISTS idx_grn_pay_gid ON grn_payments(grn_id);
CREATE INDEX IF NOT EXISTS idx_grn_pay_date ON grn_payments(date);
CREATE INDEX IF NOT EXISTS idx_srv_tkt_date ON service_tickets(date);
CREATE INDEX IF NOT EXISTS idx_srv_tkt_serial ON service_tickets(serial);
CREATE INDEX IF NOT EXISTS idx_srv_tkt_phone ON service_tickets(client_phone);
CREATE INDEX IF NOT EXISTS idx_srv_parts_tid ON service_parts(ticket_id);
CREATE INDEX IF NOT EXISTS idx_srv_hist_tid ON service_history(ticket_id);
CREATE INDEX IF NOT EXISTS idx_price_hist_cd ON price_history(code, date);
CREATE INDEX IF NOT EXISTS idx_bscan_ts ON barcode_scans(ts);
CREATE INDEX IF NOT EXISTS idx_pbc_pid ON product_barcodes(product_id);
CREATE INDEX IF NOT EXISTS idx_batches_barcode ON product_batches(batch_barcode);
CREATE INDEX IF NOT EXISTS idx_at_date ON account_transfers(date);
CREATE INDEX IF NOT EXISTS idx_quot_date ON quotations(date, status);
CREATE INDEX IF NOT EXISTS idx_serial_pid_st ON product_serials(product_id, status);
CREATE INDEX IF NOT EXISTS idx_serial_bill ON product_serials(sale_bill_no);
CREATE INDEX IF NOT EXISTS idx_batches_rem_pid ON product_batches(qty_remaining, product_id);
CREATE INDEX IF NOT EXISTS idx_sd_bill_pid ON sales_details(bill_no, product_id);
CREATE INDEX IF NOT EXISTS idx_sri_ret_pid ON sales_return_items(return_id, product_id);
CREATE INDEX IF NOT EXISTS idx_srv_tkt_st_del ON service_tickets(status, delivery_date);
CREATE INDEX IF NOT EXISTS idx_grn_pay_meth_dt ON grn_payments(method, date);
CREATE INDEX IF NOT EXISTS idx_exp_meth_dt ON expenses(payment_method, date);
CREATE INDEX IF NOT EXISTS idx_serial_no_lower ON product_serials(LOWER(serial_no));
CREATE INDEX IF NOT EXISTS idx_serial_no_nocase ON product_serials(serial_no COLLATE NOCASE);
CREATE INDEX IF NOT EXISTS idx_sales_unpaid_partial ON sales(date, id) WHERE due_amount > 0.0001 AND COALESCE(status,'Completed')!='Cancelled';
CREATE INDEX IF NOT EXISTS idx_grn_unpaid_partial ON grn_header(due_amount, vendor_name) WHERE due_amount > 0.0001;
CREATE INDEX IF NOT EXISTS idx_batches_active_partial ON product_batches(product_id, purchase_date, batch_id) WHERE qty_remaining > 0;
CREATE INDEX IF NOT EXISTS idx_sc_open_partial ON store_credits(customer_phone, customer_name, id) WHERE status='Open' AND balance > 0.001;
CREATE INDEX IF NOT EXISTS idx_srv_due_partial ON service_tickets(due_amount) WHERE status='Delivered' AND due_amount > 0.001;
CREATE INDEX IF NOT EXISTS idx_cdc_alloc_partial ON customer_due_collections(id) WHERE allocated_json IS NOT NULL AND allocated_json <> '';
CREATE INDEX IF NOT EXISTS idx_kme_be_date ON kme_balance_events(kind,effective_date);
CREATE INDEX IF NOT EXISTS idx_kme_ce_date ON kme_credit_events(effective_date,credit_id);
CREATE UNIQUE INDEX IF NOT EXISTS idx_products_barcode ON products(primary_barcode) WHERE primary_barcode IS NOT NULL AND primary_barcode <> '';
CREATE INDEX IF NOT EXISTS idx_batches_product ON product_batches(product_id, purchase_date, batch_id);
CREATE INDEX IF NOT EXISTS idx_sales_details_batch ON sales_details(batch_id);
CREATE INDEX IF NOT EXISTS idx_ds_coll_phone ON direct_sell_collections(customer_phone);
CREATE INDEX IF NOT EXISTS idx_ds_ret_bill ON direct_sell_returns(original_bill_no);
CREATE INDEX IF NOT EXISTS idx_ds_adv_phone ON direct_sell_advances(customer_phone);
CREATE INDEX IF NOT EXISTS idx_ds_exp_recon ON direct_sell_expenses(ds_recon_period);
CREATE INDEX IF NOT EXISTS idx_ds_coll_recon ON direct_sell_collections(ds_recon_period);
CREATE INDEX IF NOT EXISTS idx_ds_ret_recon ON direct_sell_returns(ds_recon_period);
CREATE INDEX IF NOT EXISTS idx_kme_members_phone ON kme_members(member_phone);
CREATE INDEX IF NOT EXISTS idx_kme_members_plan ON kme_members(plan_id);
CREATE INDEX IF NOT EXISTS idx_kme_musage_member ON kme_member_usage(member_id);
CREATE INDEX IF NOT EXISTS idx_kme_musage_bill ON kme_member_usage(bill_no);
CREATE INDEX IF NOT EXISTS ix_glj_period ON kme_gl_journal(period);
CREATE INDEX IF NOT EXISTS ix_glj_src ON kme_gl_journal(src_no);
CREATE INDEX IF NOT EXISTS ix_glj_date ON kme_gl_journal(jdate);
CREATE INDEX IF NOT EXISTS ix_gll_journal ON kme_gl_line(journal_id);
CREATE INDEX IF NOT EXISTS ix_gll_acct ON kme_gl_line(account_code);
CREATE INDEX IF NOT EXISTS ix_cdenom_count ON kme_cash_denoms(count_id);
CREATE INDEX IF NOT EXISTS idx_ledger_ts ON transaction_ledger(ts);
CREATE INDEX IF NOT EXISTS idx_pdr_kphone ON party_due_rollup(k_phone);
CREATE INDEX IF NOT EXISTS idx_pdr_kname ON party_due_rollup(k_name);

-- Desktop FTS5 search indexes (installed opportunistically by DatabaseHelper).

CREATE VIRTUAL TABLE fts_clients USING fts5(name, phone, company, address, notes, tokenize='unicode61');

CREATE VIRTUAL TABLE fts_grn USING fts5(grn_no, vendor_name, invoice_no, notes, tokenize='unicode61');

CREATE VIRTUAL TABLE fts_products USING fts5(code, name, uom, primary_barcode, tokenize='unicode61');

CREATE VIRTUAL TABLE fts_purchases USING fts5(code, name, vendor_name, grn_no, tokenize='unicode61');

CREATE VIRTUAL TABLE fts_sales USING fts5(bill_no, customer_name, customer_phone, payment_method, details, tokenize='unicode61');

CREATE VIRTUAL TABLE fts_service USING fts5(ticket_no, client_name, client_phone, product_name, model, serial, fault_desc, technician, tokenize='unicode61');

-- Financial rollup and customer-live-due triggers ported from the selected desktop v7.68 baseline.
-- The party-due definitions include the desktop v7.59 cancellation/identity updates.

DROP TRIGGER IF EXISTS trg_rollup_sales_ins;
CREATE TRIGGER trg_rollup_sales_ins AFTER INSERT ON sales
            WHEN COALESCE(NEW.sale_mode,'STOCK_SELL')='STOCK_SELL'
             AND COALESCE(NEW.status,'Completed') != 'Cancelled' AND LENGTH(NEW.date) >= 10
            BEGIN
                INSERT INTO daily_summary_rollup (day_key, sale_count, gross_sales, sale_paid, sale_due, updated_at)
                VALUES (SUBSTR(NEW.date,1,10), 1, COALESCE(NEW.total,0), COALESCE(NEW.paid_amount,0), COALESCE(NEW.due_amount,0), strftime('%Y-%m-%d %H:%M:%f','now','localtime'))
                ON CONFLICT(day_key) DO UPDATE SET
                    sale_count = MAX(0, sale_count + 1),
                    gross_sales = gross_sales + excluded.gross_sales,
                    sale_paid = sale_paid + excluded.sale_paid,
                    sale_due = sale_due + excluded.sale_due,
                    updated_at = excluded.updated_at;
                INSERT INTO monthly_summary_rollup (month_key, sale_count, gross_sales, sale_paid, sale_due, updated_at)
                VALUES (SUBSTR(NEW.date,1,7), 1, COALESCE(NEW.total,0), COALESCE(NEW.paid_amount,0), COALESCE(NEW.due_amount,0), strftime('%Y-%m-%d %H:%M:%f','now','localtime'))
                ON CONFLICT(month_key) DO UPDATE SET
                    sale_count = MAX(0, sale_count + 1),
                    gross_sales = gross_sales + excluded.gross_sales,
                    sale_paid = sale_paid + excluded.sale_paid,
                    sale_due = sale_due + excluded.sale_due,
                    updated_at = excluded.updated_at;
            END;

DROP TRIGGER IF EXISTS trg_rollup_sales_del;
CREATE TRIGGER trg_rollup_sales_del AFTER DELETE ON sales
            WHEN COALESCE(OLD.sale_mode,'STOCK_SELL')='STOCK_SELL'
             AND COALESCE(OLD.status,'Completed') != 'Cancelled' AND LENGTH(OLD.date) >= 10
            BEGIN
                UPDATE daily_summary_rollup SET
                    sale_count = MAX(0, sale_count - 1),
                    gross_sales = gross_sales - COALESCE(OLD.total,0),
                    sale_paid = sale_paid - COALESCE(OLD.paid_amount,0),
                    sale_due = sale_due - COALESCE(OLD.due_amount,0),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE day_key = SUBSTR(OLD.date,1,10);
                UPDATE monthly_summary_rollup SET
                    sale_count = MAX(0, sale_count - 1),
                    gross_sales = gross_sales - COALESCE(OLD.total,0),
                    sale_paid = sale_paid - COALESCE(OLD.paid_amount,0),
                    sale_due = sale_due - COALESCE(OLD.due_amount,0),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE month_key = SUBSTR(OLD.date,1,7);
            END;

DROP TRIGGER IF EXISTS trg_rollup_sales_upd;
CREATE TRIGGER trg_rollup_sales_upd AFTER UPDATE ON sales
            WHEN COALESCE(NEW.sale_mode,'STOCK_SELL')='STOCK_SELL'
             AND COALESCE(OLD.sale_mode,'STOCK_SELL')='STOCK_SELL'
            BEGIN
                UPDATE daily_summary_rollup SET
                    sale_count = MAX(0, sale_count - (CASE WHEN COALESCE(OLD.status,'Completed')!='Cancelled' THEN 1 ELSE 0 END)),
                    gross_sales = gross_sales - (CASE WHEN COALESCE(OLD.status,'Completed')!='Cancelled' THEN COALESCE(OLD.total,0) ELSE 0 END),
                    sale_paid = sale_paid - (CASE WHEN COALESCE(OLD.status,'Completed')!='Cancelled' THEN COALESCE(OLD.paid_amount,0) ELSE 0 END),
                    sale_due = sale_due - (CASE WHEN COALESCE(OLD.status,'Completed')!='Cancelled' THEN COALESCE(OLD.due_amount,0) ELSE 0 END),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE day_key = SUBSTR(OLD.date,1,10);
                UPDATE monthly_summary_rollup SET
                    sale_count = MAX(0, sale_count - (CASE WHEN COALESCE(OLD.status,'Completed')!='Cancelled' THEN 1 ELSE 0 END)),
                    gross_sales = gross_sales - (CASE WHEN COALESCE(OLD.status,'Completed')!='Cancelled' THEN COALESCE(OLD.total,0) ELSE 0 END),
                    sale_paid = sale_paid - (CASE WHEN COALESCE(OLD.status,'Completed')!='Cancelled' THEN COALESCE(OLD.paid_amount,0) ELSE 0 END),
                    sale_due = sale_due - (CASE WHEN COALESCE(OLD.status,'Completed')!='Cancelled' THEN COALESCE(OLD.due_amount,0) ELSE 0 END),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE month_key = SUBSTR(OLD.date,1,7);
                INSERT INTO daily_summary_rollup (day_key, sale_count, gross_sales, sale_paid, sale_due, updated_at)
                SELECT SUBSTR(NEW.date,1,10), 1, COALESCE(NEW.total,0), COALESCE(NEW.paid_amount,0), COALESCE(NEW.due_amount,0), strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE COALESCE(NEW.status,'Completed')!='Cancelled' AND LENGTH(NEW.date)>=10
                ON CONFLICT(day_key) DO UPDATE SET
                    sale_count = sale_count + 1,
                    gross_sales = gross_sales + excluded.gross_sales,
                    sale_paid = sale_paid + excluded.sale_paid,
                    sale_due = sale_due + excluded.sale_due,
                    updated_at = excluded.updated_at;
                INSERT INTO monthly_summary_rollup (month_key, sale_count, gross_sales, sale_paid, sale_due, updated_at)
                SELECT SUBSTR(NEW.date,1,7), 1, COALESCE(NEW.total,0), COALESCE(NEW.paid_amount,0), COALESCE(NEW.due_amount,0), strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE COALESCE(NEW.status,'Completed')!='Cancelled' AND LENGTH(NEW.date)>=7
                ON CONFLICT(month_key) DO UPDATE SET
                    sale_count = sale_count + 1,
                    gross_sales = gross_sales + excluded.gross_sales,
                    sale_paid = sale_paid + excluded.sale_paid,
                    sale_due = sale_due + excluded.sale_due,
                    updated_at = excluded.updated_at;
            END;

DROP TRIGGER IF EXISTS trg_rollup_cdc_ins;
CREATE TRIGGER trg_rollup_cdc_ins AFTER INSERT ON customer_due_collections
            WHEN LENGTH(NEW.date) >= 10
            BEGIN
                INSERT INTO daily_summary_rollup (day_key, due_collected, due_discount, updated_at)
                VALUES (SUBSTR(NEW.date,1,10), COALESCE(NEW.amount_paid,0), COALESCE(NEW.due_discount,0), strftime('%Y-%m-%d %H:%M:%f','now','localtime'))
                ON CONFLICT(day_key) DO UPDATE SET
                    due_collected = due_collected + excluded.due_collected,
                    due_discount = due_discount + excluded.due_discount,
                    updated_at = excluded.updated_at;
                INSERT INTO monthly_summary_rollup (month_key, due_collected, due_discount, updated_at)
                VALUES (SUBSTR(NEW.date,1,7), COALESCE(NEW.amount_paid,0), COALESCE(NEW.due_discount,0), strftime('%Y-%m-%d %H:%M:%f','now','localtime'))
                ON CONFLICT(month_key) DO UPDATE SET
                    due_collected = due_collected + excluded.due_collected,
                    due_discount = due_discount + excluded.due_discount,
                    updated_at = excluded.updated_at;
            END;

DROP TRIGGER IF EXISTS trg_rollup_cdc_del;
CREATE TRIGGER trg_rollup_cdc_del AFTER DELETE ON customer_due_collections
            WHEN LENGTH(OLD.date) >= 10
            BEGIN
                UPDATE daily_summary_rollup SET
                    due_collected = due_collected - COALESCE(OLD.amount_paid,0),
                    due_discount = due_discount - COALESCE(OLD.due_discount,0),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE day_key = SUBSTR(OLD.date,1,10);
                UPDATE monthly_summary_rollup SET
                    due_collected = due_collected - COALESCE(OLD.amount_paid,0),
                    due_discount = due_discount - COALESCE(OLD.due_discount,0),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE month_key = SUBSTR(OLD.date,1,7);
            END;

DROP TRIGGER IF EXISTS trg_rollup_cdc_upd;
CREATE TRIGGER trg_rollup_cdc_upd AFTER UPDATE ON customer_due_collections
            BEGIN
                UPDATE daily_summary_rollup SET
                    due_collected = due_collected - COALESCE(OLD.amount_paid,0),
                    due_discount = due_discount - COALESCE(OLD.due_discount,0),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE LENGTH(OLD.date) >= 10 AND day_key = SUBSTR(OLD.date,1,10);
                UPDATE monthly_summary_rollup SET
                    due_collected = due_collected - COALESCE(OLD.amount_paid,0),
                    due_discount = due_discount - COALESCE(OLD.due_discount,0),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE LENGTH(OLD.date) >= 10 AND month_key = SUBSTR(OLD.date,1,7);
                INSERT INTO daily_summary_rollup (day_key, due_collected, due_discount, updated_at)
                SELECT SUBSTR(NEW.date,1,10), COALESCE(NEW.amount_paid,0), COALESCE(NEW.due_discount,0), strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE LENGTH(NEW.date) >= 10
                ON CONFLICT(day_key) DO UPDATE SET
                    due_collected = due_collected + excluded.due_collected,
                    due_discount = due_discount + excluded.due_discount,
                    updated_at = excluded.updated_at;
                INSERT INTO monthly_summary_rollup (month_key, due_collected, due_discount, updated_at)
                SELECT SUBSTR(NEW.date,1,7), COALESCE(NEW.amount_paid,0), COALESCE(NEW.due_discount,0), strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE LENGTH(NEW.date) >= 10
                ON CONFLICT(month_key) DO UPDATE SET
                    due_collected = due_collected + excluded.due_collected,
                    due_discount = due_discount + excluded.due_discount,
                    updated_at = excluded.updated_at;
            END;

DROP TRIGGER IF EXISTS trg_rollup_exp_ins;
CREATE TRIGGER trg_rollup_exp_ins AFTER INSERT ON expenses
            BEGIN
                INSERT INTO daily_summary_rollup (day_key, expenses_total, updated_at)
                VALUES (SUBSTR(NEW.date,1,10), COALESCE((SELECT SUM(amount) FROM expenses WHERE COALESCE(voided,0)=0 AND SUBSTR(date,1,10)=SUBSTR(NEW.date,1,10)),0), strftime('%Y-%m-%d %H:%M:%f','now','localtime'))
                ON CONFLICT(day_key) DO UPDATE SET expenses_total = excluded.expenses_total, updated_at = excluded.updated_at;
                INSERT INTO monthly_summary_rollup (month_key, expenses_total, updated_at)
                VALUES (SUBSTR(NEW.date,1,7), COALESCE((SELECT SUM(expenses_total) FROM daily_summary_rollup WHERE SUBSTR(day_key,1,7)=SUBSTR(NEW.date,1,7)),0), strftime('%Y-%m-%d %H:%M:%f','now','localtime'))
                ON CONFLICT(month_key) DO UPDATE SET expenses_total = excluded.expenses_total, updated_at = excluded.updated_at;
            END;

DROP TRIGGER IF EXISTS trg_rollup_exp_del;
CREATE TRIGGER trg_rollup_exp_del AFTER DELETE ON expenses
            BEGIN
                INSERT INTO daily_summary_rollup (day_key, expenses_total, updated_at)
                VALUES (SUBSTR(OLD.date,1,10), COALESCE((SELECT SUM(amount) FROM expenses WHERE COALESCE(voided,0)=0 AND SUBSTR(date,1,10)=SUBSTR(OLD.date,1,10)),0), strftime('%Y-%m-%d %H:%M:%f','now','localtime'))
                ON CONFLICT(day_key) DO UPDATE SET expenses_total = excluded.expenses_total, updated_at = excluded.updated_at;
                INSERT INTO monthly_summary_rollup (month_key, expenses_total, updated_at)
                VALUES (SUBSTR(OLD.date,1,7), COALESCE((SELECT SUM(expenses_total) FROM daily_summary_rollup WHERE SUBSTR(day_key,1,7)=SUBSTR(OLD.date,1,7)),0), strftime('%Y-%m-%d %H:%M:%f','now','localtime'))
                ON CONFLICT(month_key) DO UPDATE SET expenses_total = excluded.expenses_total, updated_at = excluded.updated_at;
            END;

DROP TRIGGER IF EXISTS trg_rollup_exp_upd;
CREATE TRIGGER trg_rollup_exp_upd AFTER UPDATE ON expenses
            BEGIN
                INSERT INTO daily_summary_rollup (day_key, expenses_total, updated_at)
                VALUES (SUBSTR(NEW.date,1,10), COALESCE((SELECT SUM(amount) FROM expenses WHERE COALESCE(voided,0)=0 AND SUBSTR(date,1,10)=SUBSTR(NEW.date,1,10)),0), strftime('%Y-%m-%d %H:%M:%f','now','localtime'))
                ON CONFLICT(day_key) DO UPDATE SET expenses_total = excluded.expenses_total, updated_at = excluded.updated_at;
                INSERT INTO monthly_summary_rollup (month_key, expenses_total, updated_at)
                VALUES (SUBSTR(NEW.date,1,7), COALESCE((SELECT SUM(expenses_total) FROM daily_summary_rollup WHERE SUBSTR(day_key,1,7)=SUBSTR(NEW.date,1,7)),0), strftime('%Y-%m-%d %H:%M:%f','now','localtime'))
                ON CONFLICT(month_key) DO UPDATE SET expenses_total = excluded.expenses_total, updated_at = excluded.updated_at;
                INSERT INTO daily_summary_rollup (day_key, expenses_total, updated_at)
                VALUES (SUBSTR(OLD.date,1,10), COALESCE((SELECT SUM(amount) FROM expenses WHERE COALESCE(voided,0)=0 AND SUBSTR(date,1,10)=SUBSTR(OLD.date,1,10)),0), strftime('%Y-%m-%d %H:%M:%f','now','localtime'))
                ON CONFLICT(day_key) DO UPDATE SET expenses_total = excluded.expenses_total, updated_at = excluded.updated_at;
                INSERT INTO monthly_summary_rollup (month_key, expenses_total, updated_at)
                VALUES (SUBSTR(OLD.date,1,7), COALESCE((SELECT SUM(expenses_total) FROM daily_summary_rollup WHERE SUBSTR(day_key,1,7)=SUBSTR(OLD.date,1,7)),0), strftime('%Y-%m-%d %H:%M:%f','now','localtime'))
                ON CONFLICT(month_key) DO UPDATE SET expenses_total = excluded.expenses_total, updated_at = excluded.updated_at;
            END;

DROP TRIGGER IF EXISTS trg_rollup_ret_ins;
CREATE TRIGGER trg_rollup_ret_ins AFTER INSERT ON sales_returns
            WHEN LENGTH(NEW.date) >= 10
            BEGIN
                INSERT INTO daily_summary_rollup (day_key, return_total, return_refund, return_due_adj, updated_at)
                VALUES (SUBSTR(NEW.date,1,10),
                        COALESCE(NEW.refund_amount,0)+COALESCE(NEW.adjust_due_amount,0)+COALESCE(NEW.store_credit_amount,0),
                        COALESCE(NEW.refund_amount,0), COALESCE(NEW.adjust_due_amount,0), strftime('%Y-%m-%d %H:%M:%f','now','localtime'))
                ON CONFLICT(day_key) DO UPDATE SET
                    return_total = return_total + excluded.return_total,
                    return_refund = return_refund + excluded.return_refund,
                    return_due_adj = return_due_adj + excluded.return_due_adj,
                    updated_at = excluded.updated_at;
                INSERT INTO monthly_summary_rollup (month_key, return_total, return_refund, return_due_adj, updated_at)
                VALUES (SUBSTR(NEW.date,1,7),
                        COALESCE(NEW.refund_amount,0)+COALESCE(NEW.adjust_due_amount,0)+COALESCE(NEW.store_credit_amount,0),
                        COALESCE(NEW.refund_amount,0), COALESCE(NEW.adjust_due_amount,0), strftime('%Y-%m-%d %H:%M:%f','now','localtime'))
                ON CONFLICT(month_key) DO UPDATE SET
                    return_total = return_total + excluded.return_total,
                    return_refund = return_refund + excluded.return_refund,
                    return_due_adj = return_due_adj + excluded.return_due_adj,
                    updated_at = excluded.updated_at;
            END;

DROP TRIGGER IF EXISTS trg_rollup_ret_del;
CREATE TRIGGER trg_rollup_ret_del AFTER DELETE ON sales_returns
            WHEN LENGTH(OLD.date) >= 10
            BEGIN
                UPDATE daily_summary_rollup SET
                    return_total = return_total - (COALESCE(OLD.refund_amount,0)+COALESCE(OLD.adjust_due_amount,0)+COALESCE(OLD.store_credit_amount,0)),
                    return_refund = return_refund - COALESCE(OLD.refund_amount,0),
                    return_due_adj = return_due_adj - COALESCE(OLD.adjust_due_amount,0),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE day_key = SUBSTR(OLD.date,1,10);
                UPDATE monthly_summary_rollup SET
                    return_total = return_total - (COALESCE(OLD.refund_amount,0)+COALESCE(OLD.adjust_due_amount,0)+COALESCE(OLD.store_credit_amount,0)),
                    return_refund = return_refund - COALESCE(OLD.refund_amount,0),
                    return_due_adj = return_due_adj - COALESCE(OLD.adjust_due_amount,0),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE month_key = SUBSTR(OLD.date,1,7);
            END;

DROP TRIGGER IF EXISTS trg_rollup_ret_upd;
CREATE TRIGGER trg_rollup_ret_upd AFTER UPDATE ON sales_returns
            BEGIN
                UPDATE daily_summary_rollup SET
                    return_total = return_total - (COALESCE(OLD.refund_amount,0)+COALESCE(OLD.adjust_due_amount,0)+COALESCE(OLD.store_credit_amount,0)),
                    return_refund = return_refund - COALESCE(OLD.refund_amount,0),
                    return_due_adj = return_due_adj - COALESCE(OLD.adjust_due_amount,0),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE LENGTH(OLD.date) >= 10 AND day_key = SUBSTR(OLD.date,1,10);
                UPDATE monthly_summary_rollup SET
                    return_total = return_total - (COALESCE(OLD.refund_amount,0)+COALESCE(OLD.adjust_due_amount,0)+COALESCE(OLD.store_credit_amount,0)),
                    return_refund = return_refund - COALESCE(OLD.refund_amount,0),
                    return_due_adj = return_due_adj - COALESCE(OLD.adjust_due_amount,0),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE LENGTH(OLD.date) >= 10 AND month_key = SUBSTR(OLD.date,1,7);
                INSERT INTO daily_summary_rollup (day_key, return_total, return_refund, return_due_adj, updated_at)
                SELECT SUBSTR(NEW.date,1,10),
                       COALESCE(NEW.refund_amount,0)+COALESCE(NEW.adjust_due_amount,0)+COALESCE(NEW.store_credit_amount,0),
                       COALESCE(NEW.refund_amount,0), COALESCE(NEW.adjust_due_amount,0), strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE LENGTH(NEW.date) >= 10
                ON CONFLICT(day_key) DO UPDATE SET
                    return_total = return_total + excluded.return_total,
                    return_refund = return_refund + excluded.return_refund,
                    return_due_adj = return_due_adj + excluded.return_due_adj,
                    updated_at = excluded.updated_at;
                INSERT INTO monthly_summary_rollup (month_key, return_total, return_refund, return_due_adj, updated_at)
                SELECT SUBSTR(NEW.date,1,7),
                       COALESCE(NEW.refund_amount,0)+COALESCE(NEW.adjust_due_amount,0)+COALESCE(NEW.store_credit_amount,0),
                       COALESCE(NEW.refund_amount,0), COALESCE(NEW.adjust_due_amount,0), strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE LENGTH(NEW.date) >= 10
                ON CONFLICT(month_key) DO UPDATE SET
                    return_total = return_total + excluded.return_total,
                    return_refund = return_refund + excluded.return_refund,
                    return_due_adj = return_due_adj + excluded.return_due_adj,
                    updated_at = excluded.updated_at;
            END;

DROP TRIGGER IF EXISTS trg_party_due_sales_ins;
CREATE TRIGGER trg_party_due_sales_ins AFTER INSERT ON sales
            WHEN COALESCE(NEW.sale_mode,'STOCK_SELL')='STOCK_SELL'
             AND COALESCE(NEW.status,'Completed') != 'Cancelled'
             AND COALESCE(NULLIF(NEW.customer_phone,''), NULLIF(NEW.customer_name,'')) IS NOT NULL
             AND COALESCE(NEW.due_amount,0) != 0
            BEGIN
                INSERT INTO party_due_rollup (party_key, party_name, party_phone, k_phone, k_name, invoice_due, updated_at)
                VALUES (COALESCE(NULLIF(TRIM(NEW.customer_phone),''), LOWER(TRIM(NEW.customer_name))), COALESCE(NEW.customer_name,''), COALESCE(NEW.customer_phone,''), TRIM(COALESCE(NEW.customer_phone,'')), LOWER(TRIM(COALESCE(NEW.customer_name,''))), COALESCE(NEW.due_amount,0), strftime('%Y-%m-%d %H:%M:%f','now','localtime'))
                ON CONFLICT(party_key) DO UPDATE SET
                    party_name = CASE WHEN excluded.party_name != '' THEN excluded.party_name ELSE party_due_rollup.party_name END,
                    party_phone = CASE WHEN excluded.party_phone != '' THEN excluded.party_phone ELSE party_due_rollup.party_phone END,
                    invoice_due = invoice_due + excluded.invoice_due,
                    updated_at = excluded.updated_at;
                UPDATE party_due_rollup SET
                    invoice_due = invoice_due + COALESCE((SELECT q.invoice_due FROM party_due_rollup q WHERE q.k_phone = '' AND q.k_name = LOWER(TRIM(COALESCE(NEW.customer_name,'')))), 0),
                    collected_amt = collected_amt + COALESCE((SELECT q.collected_amt FROM party_due_rollup q WHERE q.k_phone = '' AND q.k_name = LOWER(TRIM(COALESCE(NEW.customer_name,'')))), 0),
                    due_discount = due_discount + COALESCE((SELECT q.due_discount FROM party_due_rollup q WHERE q.k_phone = '' AND q.k_name = LOWER(TRIM(COALESCE(NEW.customer_name,'')))), 0),
                    return_due_adj = return_due_adj + COALESCE((SELECT q.return_due_adj FROM party_due_rollup q WHERE q.k_phone = '' AND q.k_name = LOWER(TRIM(COALESCE(NEW.customer_name,'')))), 0),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE k_phone = TRIM(COALESCE(NEW.customer_phone,'')) AND k_phone != ''
                  AND k_name = LOWER(TRIM(COALESCE(NEW.customer_name,'')));
                UPDATE party_due_rollup SET invoice_due = 0, collected_amt = 0, due_discount = 0, return_due_adj = 0
                WHERE k_phone = '' AND TRIM(COALESCE(NEW.customer_phone,'')) != ''
                  AND k_name = LOWER(TRIM(COALESCE(NEW.customer_name,'')));
            END;

DROP TRIGGER IF EXISTS trg_party_due_sales_del;
CREATE TRIGGER trg_party_due_sales_del AFTER DELETE ON sales
            WHEN COALESCE(OLD.sale_mode,'STOCK_SELL')='STOCK_SELL'
             AND COALESCE(OLD.status,'Completed') != 'Cancelled'
             AND COALESCE(NULLIF(OLD.customer_phone,''), NULLIF(OLD.customer_name,'')) IS NOT NULL
             AND COALESCE(OLD.due_amount,0) != 0
            BEGIN
                UPDATE party_due_rollup SET
                    invoice_due = invoice_due - COALESCE(OLD.due_amount,0),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE party_key = COALESCE(NULLIF(TRIM(OLD.customer_phone),''), LOWER(TRIM(OLD.customer_name)));
            END;

DROP TRIGGER IF EXISTS trg_party_due_sales_upd;
CREATE TRIGGER trg_party_due_sales_upd AFTER UPDATE ON sales
            WHEN COALESCE(NEW.sale_mode,'STOCK_SELL')='STOCK_SELL'
             AND COALESCE(OLD.sale_mode,'STOCK_SELL')='STOCK_SELL'
             AND COALESCE(NULLIF(COALESCE(NEW.customer_phone,OLD.customer_phone),''), NULLIF(COALESCE(NEW.customer_name,OLD.customer_name),'')) IS NOT NULL
             AND (COALESCE(OLD.due_amount,0) != COALESCE(NEW.due_amount,0)
                  OR COALESCE(OLD.status,'Completed') != COALESCE(NEW.status,'Completed')
                  OR TRIM(COALESCE(OLD.customer_phone,'')) != TRIM(COALESCE(NEW.customer_phone,'')))
            BEGIN
                UPDATE party_due_rollup SET
                    invoice_due = invoice_due
                      + (CASE WHEN COALESCE(NEW.status,'Completed')!='Cancelled' THEN COALESCE(NEW.due_amount,0) ELSE 0 END)
                      - (CASE WHEN COALESCE(OLD.status,'Completed')!='Cancelled' THEN COALESCE(OLD.due_amount,0) ELSE 0 END),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE party_key = COALESCE(NULLIF(TRIM(COALESCE(NEW.customer_phone,OLD.customer_phone)),''), LOWER(TRIM(COALESCE(NEW.customer_name,OLD.customer_name,''))));
                UPDATE party_due_rollup SET
                    invoice_due = invoice_due + COALESCE((SELECT q.invoice_due FROM party_due_rollup q WHERE q.k_phone = '' AND q.k_name = LOWER(TRIM(COALESCE(NEW.customer_name,'')))), 0),
                    collected_amt = collected_amt + COALESCE((SELECT q.collected_amt FROM party_due_rollup q WHERE q.k_phone = '' AND q.k_name = LOWER(TRIM(COALESCE(NEW.customer_name,'')))), 0),
                    due_discount = due_discount + COALESCE((SELECT q.due_discount FROM party_due_rollup q WHERE q.k_phone = '' AND q.k_name = LOWER(TRIM(COALESCE(NEW.customer_name,'')))), 0),
                    return_due_adj = return_due_adj + COALESCE((SELECT q.return_due_adj FROM party_due_rollup q WHERE q.k_phone = '' AND q.k_name = LOWER(TRIM(COALESCE(NEW.customer_name,'')))), 0),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE k_phone = TRIM(COALESCE(NEW.customer_phone,'')) AND k_phone != ''
                  AND k_name = LOWER(TRIM(COALESCE(NEW.customer_name,'')));
                UPDATE party_due_rollup SET invoice_due = 0, collected_amt = 0, due_discount = 0, return_due_adj = 0
                WHERE k_phone = '' AND TRIM(COALESCE(NEW.customer_phone,'')) != ''
                  AND k_name = LOWER(TRIM(COALESCE(NEW.customer_name,'')));
            END;

DROP TRIGGER IF EXISTS trg_party_due_cdc_ins;
CREATE TRIGGER trg_party_due_cdc_ins AFTER INSERT ON customer_due_collections
            WHEN COALESCE(NULLIF(NEW.customer_phone,''), NULLIF(NEW.customer_name,'')) IS NOT NULL
            BEGIN
                INSERT INTO party_due_rollup (party_key, party_name, party_phone, k_phone, k_name, collected_amt, due_discount, updated_at)
                VALUES (COALESCE(NULLIF(TRIM(NEW.customer_phone),''), LOWER(TRIM(NEW.customer_name))), COALESCE(NEW.customer_name,''), COALESCE(NEW.customer_phone,''), TRIM(COALESCE(NEW.customer_phone,'')), LOWER(TRIM(COALESCE(NEW.customer_name,''))), COALESCE(NEW.amount_paid,0), COALESCE(NEW.due_discount,0), strftime('%Y-%m-%d %H:%M:%f','now','localtime'))
                ON CONFLICT(party_key) DO UPDATE SET
                    party_name = CASE WHEN excluded.party_name != '' THEN excluded.party_name ELSE party_due_rollup.party_name END,
                    party_phone = CASE WHEN excluded.party_phone != '' THEN excluded.party_phone ELSE party_due_rollup.party_phone END,
                    collected_amt = collected_amt + excluded.collected_amt,
                    due_discount = due_discount + excluded.due_discount,
                    updated_at = excluded.updated_at;
                UPDATE party_due_rollup SET
                    invoice_due = COALESCE((SELECT COALESCE(SUM(x.due_amount),0) FROM sales x
                        WHERE COALESCE(x.sale_mode,'STOCK_SELL')='STOCK_SELL' AND  COALESCE(x.status,'Completed')!='Cancelled'
                          AND COALESCE(NULLIF(TRIM(x.customer_phone),''), LOWER(TRIM(x.customer_name))) = COALESCE(NULLIF(TRIM(NEW.customer_phone),''), LOWER(TRIM(NEW.customer_name)))
                          AND TRIM(x.customer_phone) = TRIM(NEW.customer_phone) AND TRIM(x.customer_phone) != ''), 0),
                    collected_amt = collected_amt + COALESCE((SELECT COALESCE(SUM(x.amount_paid + COALESCE(x.due_discount,0)),0) FROM customer_due_collections x
                        WHERE COALESCE(NULLIF(TRIM(x.customer_phone),''), LOWER(TRIM(x.customer_name))) = COALESCE(NULLIF(TRIM(NEW.customer_phone),''), LOWER(TRIM(NEW.customer_name)))
                          AND TRIM(x.customer_phone) = TRIM(NEW.customer_phone) AND TRIM(x.customer_phone) != ''), 0),
                    return_due_adj = return_due_adj + COALESCE((SELECT COALESCE(SUM(x.adjust_due_amount),0) FROM sales_returns x
                        WHERE COALESCE(NULLIF(TRIM(x.customer_phone),''), LOWER(TRIM(x.customer_name))) = COALESCE(NULLIF(TRIM(NEW.customer_phone),''), LOWER(TRIM(NEW.customer_name)))
                          AND TRIM(x.customer_phone) = TRIM(NEW.customer_phone) AND TRIM(x.customer_phone) != ''), 0),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE k_phone = '' AND TRIM(COALESCE(NEW.customer_phone,'')) != ''
                  AND k_name = LOWER(TRIM(COALESCE(NEW.customer_name,'')));
                -- ফোন-কী সারিতে সব যোগ হয়েছে, তাই নাম-কী (কেবল-নাম) সারিটা শূন্য করে দিই — ডাবল গোনা নয়
                UPDATE party_due_rollup SET invoice_due = 0, collected_amt = 0, due_discount = 0, return_due_adj = 0
                WHERE k_phone = '' AND TRIM(COALESCE(NEW.customer_phone,'')) != ''
                  AND k_name = LOWER(TRIM(COALESCE(NEW.customer_name,'')));
            END;

DROP TRIGGER IF EXISTS trg_party_due_cdc_del;
CREATE TRIGGER trg_party_due_cdc_del AFTER DELETE ON customer_due_collections
            WHEN COALESCE(NULLIF(OLD.customer_phone,''), NULLIF(OLD.customer_name,'')) IS NOT NULL
            BEGIN
                UPDATE party_due_rollup SET
                    collected_amt = collected_amt - COALESCE(OLD.amount_paid,0),
                    due_discount = due_discount - COALESCE(OLD.due_discount,0),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE party_key = COALESCE(NULLIF(TRIM(OLD.customer_phone),''), LOWER(TRIM(OLD.customer_name)));
            END;

DROP TRIGGER IF EXISTS trg_party_due_cdc_upd;
CREATE TRIGGER trg_party_due_cdc_upd AFTER UPDATE ON customer_due_collections
            WHEN COALESCE(NULLIF(COALESCE(NEW.customer_phone,OLD.customer_phone),''), NULLIF(COALESCE(NEW.customer_name,OLD.customer_name),'')) IS NOT NULL
            BEGIN
                UPDATE party_due_rollup SET
                    collected_amt = collected_amt - COALESCE(OLD.amount_paid,0),
                    due_discount = due_discount - COALESCE(OLD.due_discount,0),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE party_key = COALESCE(NULLIF(TRIM(OLD.customer_phone),''), LOWER(TRIM(OLD.customer_name)));
                INSERT INTO party_due_rollup (party_key, party_name, party_phone, k_phone, k_name, collected_amt, due_discount, updated_at)
                SELECT COALESCE(NULLIF(TRIM(NEW.customer_phone),''), LOWER(TRIM(NEW.customer_name))), COALESCE(NEW.customer_name,''), COALESCE(NEW.customer_phone,''), TRIM(COALESCE(NEW.customer_phone,'')), LOWER(TRIM(COALESCE(NEW.customer_name,''))), COALESCE(NEW.amount_paid,0), COALESCE(NEW.due_discount,0), strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE COALESCE(NULLIF(NEW.customer_phone,''), NULLIF(NEW.customer_name,'')) IS NOT NULL
                ON CONFLICT(party_key) DO UPDATE SET
                    party_name = CASE WHEN excluded.party_name != '' THEN excluded.party_name ELSE party_due_rollup.party_name END,
                    party_phone = CASE WHEN excluded.party_phone != '' THEN excluded.party_phone ELSE party_due_rollup.party_phone END,
                    collected_amt = collected_amt + excluded.collected_amt,
                    due_discount = due_discount + excluded.due_discount,
                    updated_at = excluded.updated_at;
            END;

DROP TRIGGER IF EXISTS trg_party_due_ret_ins;
CREATE TRIGGER trg_party_due_ret_ins AFTER INSERT ON sales_returns
            WHEN COALESCE(NULLIF(NEW.customer_phone,''), NULLIF(NEW.customer_name,'')) IS NOT NULL
             AND COALESCE(NEW.adjust_due_amount,0) != 0
            BEGIN
                INSERT INTO party_due_rollup (party_key, party_name, party_phone, k_phone, k_name, return_due_adj, updated_at)
                VALUES (COALESCE(NULLIF(TRIM(NEW.customer_phone),''), LOWER(TRIM(NEW.customer_name))), COALESCE(NEW.customer_name,''), COALESCE(NEW.customer_phone,''), TRIM(COALESCE(NEW.customer_phone,'')), LOWER(TRIM(COALESCE(NEW.customer_name,''))), COALESCE(NEW.adjust_due_amount,0), strftime('%Y-%m-%d %H:%M:%f','now','localtime'))
                ON CONFLICT(party_key) DO UPDATE SET
                    party_name = CASE WHEN excluded.party_name != '' THEN excluded.party_name ELSE party_due_rollup.party_name END,
                    party_phone = CASE WHEN excluded.party_phone != '' THEN excluded.party_phone ELSE party_due_rollup.party_phone END,
                    return_due_adj = return_due_adj + excluded.return_due_adj,
                    updated_at = excluded.updated_at;
                UPDATE party_due_rollup SET
                    invoice_due = invoice_due + COALESCE((SELECT COALESCE(SUM(s.due_amount),0) FROM sales s WHERE COALESCE(s.sale_mode,'STOCK_SELL')='STOCK_SELL' AND  COALESCE(s.status,'Completed')!='Cancelled' AND COALESCE(NULLIF(TRIM(s.customer_phone),''), LOWER(TRIM(s.customer_name))) = COALESCE(NULLIF(TRIM(NEW.customer_phone),''), LOWER(TRIM(NEW.customer_name))) AND TRIM(s.customer_phone) = TRIM(NEW.customer_phone) AND TRIM(s.customer_phone) != ''), 0),
                    collected_amt = collected_amt + COALESCE((SELECT COALESCE(SUM(s.amount_paid + COALESCE(s.due_discount,0)),0) FROM customer_due_collections s WHERE TRIM(s.customer_phone) = TRIM(NEW.customer_phone) AND TRIM(s.customer_phone) != ''), 0),
                    return_due_adj = return_due_adj + COALESCE((SELECT COALESCE(SUM(s.adjust_due_amount),0) FROM sales_returns s WHERE COALESCE(NULLIF(TRIM(s.customer_phone),''), LOWER(TRIM(s.customer_name))) = COALESCE(NULLIF(TRIM(NEW.customer_phone),''), LOWER(TRIM(NEW.customer_name))) AND TRIM(s.customer_phone) = TRIM(NEW.customer_phone) AND TRIM(s.customer_phone) != ''), 0),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE k_phone = '' AND TRIM(COALESCE(NEW.customer_phone,'')) != ''
                  AND k_name = LOWER(TRIM(COALESCE(NEW.customer_name,'')));
                -- ফোন-কী সারিতে সব যোগ হয়েছে, তাই নাম-কী (কেবল-নাম) সারিটা শূন্য করে দিই — ডাবল গোনা নয়
                UPDATE party_due_rollup SET invoice_due = 0, collected_amt = 0, due_discount = 0, return_due_adj = 0
                WHERE k_phone = '' AND TRIM(COALESCE(NEW.customer_phone,'')) != ''
                  AND k_name = LOWER(TRIM(COALESCE(NEW.customer_name,'')));
            END;

DROP TRIGGER IF EXISTS trg_party_due_ret_del;
CREATE TRIGGER trg_party_due_ret_del AFTER DELETE ON sales_returns
            WHEN COALESCE(NULLIF(OLD.customer_phone,''), NULLIF(OLD.customer_name,'')) IS NOT NULL
             AND COALESCE(OLD.adjust_due_amount,0) != 0
            BEGIN
                UPDATE party_due_rollup SET
                    return_due_adj = return_due_adj - COALESCE(OLD.adjust_due_amount,0),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE party_key = COALESCE(NULLIF(TRIM(OLD.customer_phone),''), LOWER(TRIM(OLD.customer_name)));
            END;

DROP TRIGGER IF EXISTS trg_party_due_ret_upd;
CREATE TRIGGER trg_party_due_ret_upd AFTER UPDATE ON sales_returns
            WHEN COALESCE(NULLIF(COALESCE(NEW.customer_phone,OLD.customer_phone),''), NULLIF(COALESCE(NEW.customer_name,OLD.customer_name),'')) IS NOT NULL
            BEGIN
                UPDATE party_due_rollup SET
                    return_due_adj = return_due_adj - COALESCE(OLD.adjust_due_amount,0),
                    updated_at = strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE party_key = COALESCE(NULLIF(TRIM(OLD.customer_phone),''), LOWER(TRIM(OLD.customer_name)));
                INSERT INTO party_due_rollup (party_key, party_name, party_phone, k_phone, k_name, return_due_adj, updated_at)
                SELECT COALESCE(NULLIF(TRIM(NEW.customer_phone),''), LOWER(TRIM(NEW.customer_name))), COALESCE(NEW.customer_name,''), COALESCE(NEW.customer_phone,''), TRIM(COALESCE(NEW.customer_phone,'')), LOWER(TRIM(COALESCE(NEW.customer_name,''))), COALESCE(NEW.adjust_due_amount,0), strftime('%Y-%m-%d %H:%M:%f','now','localtime')
                WHERE COALESCE(NULLIF(NEW.customer_phone,''), NULLIF(NEW.customer_name,'')) IS NOT NULL
                  AND COALESCE(NEW.adjust_due_amount,0) != 0
                ON CONFLICT(party_key) DO UPDATE SET
                    party_name = CASE WHEN excluded.party_name != '' THEN excluded.party_name ELSE party_due_rollup.party_name END,
                    party_phone = CASE WHEN excluded.party_phone != '' THEN excluded.party_phone ELSE party_due_rollup.party_phone END,
                    return_due_adj = return_due_adj + excluded.return_due_adj,
                    updated_at = excluded.updated_at;
            END;


-- Additional desktop history, VAT, purchase and FTS triggers.

DROP TRIGGER IF EXISTS kme_aob_delete;

CREATE TRIGGER IF NOT EXISTS kme_aob_delete AFTER DELETE ON account_opening_balances BEGIN
          INSERT INTO kme_balance_events(kind,source_id,party_key,effective_date,delta,note)
          VALUES('ACCOUNT',OLD.id,OLD.channel,datetime('now','localtime'),-OLD.amount,'Account opening removed'); END;

DROP TRIGGER IF EXISTS kme_aob_insert;

CREATE TRIGGER IF NOT EXISTS kme_aob_insert AFTER INSERT ON account_opening_balances BEGIN
          INSERT INTO kme_balance_events(kind,source_id,party_key,effective_date,delta,note)
          VALUES('ACCOUNT',NEW.id,NEW.channel,COALESCE(NULLIF(NEW.as_on,''),date('now','localtime')),NEW.amount,'Account opening set'); END;

DROP TRIGGER IF EXISTS kme_aob_update;

CREATE TRIGGER IF NOT EXISTS kme_aob_update AFTER UPDATE OF amount ON account_opening_balances WHEN NEW.amount!=OLD.amount BEGIN
          INSERT INTO kme_balance_events(kind,source_id,party_key,effective_date,delta,note)
          VALUES('ACCOUNT',NEW.id,NEW.channel,datetime('now','localtime'),NEW.amount-OLD.amount,'Account opening adjustment'); END;

DROP TRIGGER IF EXISTS kme_iv_batch;

CREATE TRIGGER IF NOT EXISTS kme_iv_batch AFTER INSERT ON product_batches WHEN EXISTS(SELECT 1 FROM kme_doc_vat WHERE kind='GRN' AND doc_id=NEW.grn_id AND amount>0) BEGIN UPDATE product_batches SET effective_rate=ROUND(COALESCE(NEW.effective_rate,NEW.purchase_rate)*(SELECT (h.total-v.amount)/h.total FROM grn_header h JOIN kme_doc_vat v ON v.kind='GRN' AND v.doc_id=h.id WHERE h.id=NEW.grn_id),4) WHERE batch_id=NEW.batch_id; END;

DROP TRIGGER IF EXISTS kme_iv_exp_del;

CREATE TRIGGER IF NOT EXISTS kme_iv_exp_del AFTER DELETE ON expenses BEGIN DELETE FROM kme_doc_vat WHERE kind='EXP' AND doc_id=OLD.id; END;

DROP TRIGGER IF EXISTS kme_iv_exp_i;

CREATE TRIGGER IF NOT EXISTS kme_iv_exp_i AFTER INSERT ON expenses BEGIN DELETE FROM kme_doc_vat WHERE kind='EXP' AND doc_id=NEW.id; INSERT INTO kme_doc_vat(kind,doc_id,amount) SELECT 'EXP', NEW.id, NEW.tax_amount WHERE CAST(COALESCE((SELECT value FROM meta WHERE key='input_vat_rate'),'0') AS REAL)>0 AND TRIM(COALESCE(NEW.ref_no,''))<>'' AND COALESCE(NEW.tax_amount,0)>0; END;

DROP TRIGGER IF EXISTS kme_iv_exp_u;

CREATE TRIGGER IF NOT EXISTS kme_iv_exp_u AFTER UPDATE OF tax_amount, ref_no ON expenses BEGIN DELETE FROM kme_doc_vat WHERE kind='EXP' AND doc_id=NEW.id; INSERT INTO kme_doc_vat(kind,doc_id,amount) SELECT 'EXP', NEW.id, NEW.tax_amount WHERE CAST(COALESCE((SELECT value FROM meta WHERE key='input_vat_rate'),'0') AS REAL)>0 AND TRIM(COALESCE(NEW.ref_no,''))<>'' AND COALESCE(NEW.tax_amount,0)>0; END;

DROP TRIGGER IF EXISTS kme_iv_grn;

CREATE TRIGGER IF NOT EXISTS kme_iv_grn AFTER INSERT ON grn_header WHEN CAST(COALESCE((SELECT value FROM meta WHERE key='input_vat_rate'),'0') AS REAL)>0 AND COALESCE((SELECT value FROM meta WHERE key='grn_vat_choice'),'')<>'WITHOUT' AND (TRIM(COALESCE(NEW.invoice_no,''))<>'' OR TRIM(COALESCE(NEW.challan_no,''))<>'') AND COALESCE(NEW.source,'') NOT IN ('AUTO','MIGRATED') AND COALESCE(NEW.vendor_name,'') NOT IN ('Initial Stock','Direct Inventory Add') BEGIN INSERT OR REPLACE INTO kme_doc_vat(kind,doc_id,amount) VALUES ('GRN', NEW.id, ROUND(NEW.total - NEW.total/(1+CAST(COALESCE((SELECT value FROM meta WHERE key='input_vat_rate'),'0') AS REAL)/100.0),2)); END;

DROP TRIGGER IF EXISTS kme_iv_grn_del;

CREATE TRIGGER IF NOT EXISTS kme_iv_grn_del AFTER DELETE ON grn_header BEGIN DELETE FROM kme_doc_vat WHERE kind='GRN' AND doc_id=OLD.id; END;

DROP TRIGGER IF EXISTS kme_ob_delete;

CREATE TRIGGER IF NOT EXISTS kme_ob_delete AFTER DELETE ON party_opening_balances BEGIN
          INSERT INTO kme_balance_events(kind,source_id,party_key,effective_date,delta,note)
          VALUES(OLD.party_type,OLD.id,OLD.party_key,datetime('now','localtime'),-OLD.amount,'Opening removed'); END;

DROP TRIGGER IF EXISTS kme_ob_insert;

CREATE TRIGGER IF NOT EXISTS kme_ob_insert AFTER INSERT ON party_opening_balances BEGIN
          INSERT INTO kme_balance_events(kind,source_id,party_key,effective_date,delta,note)
          VALUES(NEW.party_type,NEW.id,NEW.party_key,COALESCE(NULLIF(NEW.as_on,''),date('now','localtime')),NEW.amount,'Opening set'); END;

DROP TRIGGER IF EXISTS kme_ob_update;

CREATE TRIGGER IF NOT EXISTS kme_ob_update AFTER UPDATE OF amount ON party_opening_balances WHEN NEW.amount!=OLD.amount BEGIN
          INSERT INTO kme_balance_events(kind,source_id,party_key,effective_date,delta,note)
          VALUES(NEW.party_type,NEW.id,NEW.party_key,datetime('now','localtime'),NEW.amount-OLD.amount,'Opening adjustment'); END;

DROP TRIGGER IF EXISTS kme_sc_delete;

CREATE TRIGGER IF NOT EXISTS kme_sc_delete AFTER DELETE ON store_credits BEGIN
          INSERT INTO kme_credit_events(credit_id,effective_date,delta,note)
          VALUES(OLD.id,datetime('now','localtime'),-OLD.balance,'Credit removed'); END;

DROP TRIGGER IF EXISTS kme_sc_insert;

CREATE TRIGGER IF NOT EXISTS kme_sc_insert AFTER INSERT ON store_credits BEGIN
          INSERT INTO kme_credit_events(credit_id,effective_date,delta,note)
          VALUES(NEW.id,COALESCE(NULLIF(NEW.created_at,''),NULLIF(NEW.date,''),datetime('now','localtime')),NEW.balance,'Credit issued'); END;

DROP TRIGGER IF EXISTS kme_sc_update;

CREATE TRIGGER IF NOT EXISTS kme_sc_update AFTER UPDATE OF balance ON store_credits WHEN NEW.balance!=OLD.balance BEGIN
          INSERT INTO kme_credit_events(credit_id,effective_date,delta,note)
          VALUES(NEW.id,CASE WHEN COALESCE(NEW.used_at,'')!=COALESCE(OLD.used_at,'') AND COALESCE(NEW.used_at,'')!='' THEN NEW.used_at ELSE datetime('now','localtime') END,NEW.balance-OLD.balance,'Credit balance changed'); END;

DROP TRIGGER IF EXISTS trg_fts_cli_del;

CREATE TRIGGER IF NOT EXISTS trg_fts_cli_del AFTER DELETE ON clients BEGIN
                    DELETE FROM fts_clients WHERE rowid = OLD.id;
                END;

DROP TRIGGER IF EXISTS trg_fts_cli_ins;

CREATE TRIGGER IF NOT EXISTS trg_fts_cli_ins AFTER INSERT ON clients BEGIN
                    INSERT INTO fts_clients(rowid, name, phone, company, address, notes)
                    VALUES (NEW.id, COALESCE(NEW.name,''), COALESCE(NEW.phone,''), COALESCE(NEW.company,''), COALESCE(NEW.address,''), COALESCE(NEW.notes,''));
                END;

DROP TRIGGER IF EXISTS trg_fts_cli_upd;

CREATE TRIGGER IF NOT EXISTS trg_fts_cli_upd AFTER UPDATE OF address, company, name, notes, phone ON clients BEGIN
                    DELETE FROM fts_clients WHERE rowid = OLD.id;
                    INSERT INTO fts_clients(rowid, name, phone, company, address, notes)
                    VALUES (NEW.id, COALESCE(NEW.name,''), COALESCE(NEW.phone,''), COALESCE(NEW.company,''), COALESCE(NEW.address,''), COALESCE(NEW.notes,''));
                END;

DROP TRIGGER IF EXISTS trg_fts_grn_del;

CREATE TRIGGER IF NOT EXISTS trg_fts_grn_del AFTER DELETE ON grn_header BEGIN
                        DELETE FROM fts_grn WHERE rowid = OLD.id;
                    END;

DROP TRIGGER IF EXISTS trg_fts_grn_ins;

CREATE TRIGGER IF NOT EXISTS trg_fts_grn_ins AFTER INSERT ON grn_header BEGIN
                        INSERT INTO fts_grn(rowid, grn_no, vendor_name, invoice_no, notes)
                        VALUES (NEW.id, COALESCE(NEW.grn_no,''), COALESCE(NEW.vendor_name,''), COALESCE(NEW.invoice_no,''), COALESCE(NEW.notes,''));
                    END;

DROP TRIGGER IF EXISTS trg_fts_grn_upd;

CREATE TRIGGER IF NOT EXISTS trg_fts_grn_upd AFTER UPDATE OF grn_no, invoice_no, notes, vendor_name ON grn_header BEGIN
                        DELETE FROM fts_grn WHERE rowid = OLD.id;
                        INSERT INTO fts_grn(rowid, grn_no, vendor_name, invoice_no, notes)
                        VALUES (NEW.id, COALESCE(NEW.grn_no,''), COALESCE(NEW.vendor_name,''), COALESCE(NEW.invoice_no,''), COALESCE(NEW.notes,''));
                    END;

DROP TRIGGER IF EXISTS trg_fts_prod_del;

CREATE TRIGGER IF NOT EXISTS trg_fts_prod_del AFTER DELETE ON products BEGIN
                    DELETE FROM fts_products WHERE rowid = OLD.rowid;
                END;

DROP TRIGGER IF EXISTS trg_fts_prod_ins;

CREATE TRIGGER IF NOT EXISTS trg_fts_prod_ins AFTER INSERT ON products BEGIN
                    INSERT INTO fts_products(rowid, code, name, uom, primary_barcode)
                    VALUES (NEW.rowid, COALESCE(NEW.code,''), COALESCE(NEW.name,''), COALESCE(NEW.uom,''), COALESCE(NEW.primary_barcode,''));
                END;

DROP TRIGGER IF EXISTS trg_fts_prod_upd;

CREATE TRIGGER IF NOT EXISTS trg_fts_prod_upd AFTER UPDATE OF code, name, primary_barcode, uom ON products BEGIN
                    DELETE FROM fts_products WHERE rowid = OLD.rowid;
                    INSERT INTO fts_products(rowid, code, name, uom, primary_barcode)
                    VALUES (NEW.rowid, COALESCE(NEW.code,''), COALESCE(NEW.name,''), COALESCE(NEW.uom,''), COALESCE(NEW.primary_barcode,''));
                END;

DROP TRIGGER IF EXISTS trg_fts_pur_del;

CREATE TRIGGER IF NOT EXISTS trg_fts_pur_del AFTER DELETE ON purchases BEGIN
                    DELETE FROM fts_purchases WHERE rowid = OLD.id;
                END;

DROP TRIGGER IF EXISTS trg_fts_pur_ins;

CREATE TRIGGER IF NOT EXISTS trg_fts_pur_ins AFTER INSERT ON purchases BEGIN
                    DELETE FROM fts_purchases WHERE rowid = NEW.id;
                    INSERT INTO fts_purchases(rowid, code, name, vendor_name, grn_no)
                    VALUES (NEW.id, COALESCE(NEW.code,''), COALESCE(NEW.name,''), COALESCE(NEW.vendor_name,''),
                            COALESCE(NULLIF(NEW.grn_no,''), (SELECT grn_no FROM purchases WHERE id = NEW.id), ''));
                END;

DROP TRIGGER IF EXISTS trg_fts_pur_upd;

CREATE TRIGGER IF NOT EXISTS trg_fts_pur_upd AFTER UPDATE OF code, grn_no, name, vendor_name ON purchases BEGIN
                    DELETE FROM fts_purchases WHERE rowid = OLD.id;
                    INSERT INTO fts_purchases(rowid, code, name, vendor_name, grn_no)
                    VALUES (NEW.id, COALESCE(NEW.code,''), COALESCE(NEW.name,''), COALESCE(NEW.vendor_name,''), COALESCE(NEW.grn_no,''));
                END;

DROP TRIGGER IF EXISTS trg_fts_sales_del;

CREATE TRIGGER IF NOT EXISTS trg_fts_sales_del AFTER DELETE ON sales BEGIN
                    DELETE FROM fts_sales WHERE rowid = OLD.id;
                END;

DROP TRIGGER IF EXISTS trg_fts_sales_ins;

CREATE TRIGGER IF NOT EXISTS trg_fts_sales_ins AFTER INSERT ON sales BEGIN
                    INSERT INTO fts_sales(rowid, bill_no, customer_name, customer_phone, payment_method, details)
                    VALUES (NEW.id, COALESCE(NEW.bill_no,''), COALESCE(NEW.customer_name,''), COALESCE(NEW.customer_phone,''), COALESCE(NEW.payment_method,''), COALESCE(NEW.details,''));
                END;

DROP TRIGGER IF EXISTS trg_fts_sales_upd;

CREATE TRIGGER IF NOT EXISTS trg_fts_sales_upd AFTER UPDATE OF bill_no, customer_name, customer_phone, details, payment_method ON sales BEGIN
                    DELETE FROM fts_sales WHERE rowid = OLD.id;
                    INSERT INTO fts_sales(rowid, bill_no, customer_name, customer_phone, payment_method, details)
                    VALUES (NEW.id, COALESCE(NEW.bill_no,''), COALESCE(NEW.customer_name,''), COALESCE(NEW.customer_phone,''), COALESCE(NEW.payment_method,''), COALESCE(NEW.details,''));
                END;

DROP TRIGGER IF EXISTS trg_fts_srv_del;

CREATE TRIGGER IF NOT EXISTS trg_fts_srv_del AFTER DELETE ON service_tickets BEGIN
                        DELETE FROM fts_service WHERE rowid = OLD.id;
                    END;

DROP TRIGGER IF EXISTS trg_fts_srv_ins;

CREATE TRIGGER IF NOT EXISTS trg_fts_srv_ins AFTER INSERT ON service_tickets BEGIN
                        INSERT INTO fts_service(rowid, ticket_no, client_name, client_phone, product_name, model, serial, fault_desc, technician)
                        VALUES (NEW.id, COALESCE(NEW.ticket_no,''), COALESCE(NEW.client_name,''), COALESCE(NEW.client_phone,''), COALESCE(NEW.product_name,''), COALESCE(NEW.model,''), COALESCE(NEW.serial,''), COALESCE(NEW.fault_desc,''), COALESCE(NEW.technician,''));
                    END;

DROP TRIGGER IF EXISTS trg_fts_srv_upd;

CREATE TRIGGER IF NOT EXISTS trg_fts_srv_upd AFTER UPDATE OF client_name, client_phone, fault_desc, model, product_name, serial, technician, ticket_no ON service_tickets BEGIN
                        DELETE FROM fts_service WHERE rowid = OLD.id;
                        INSERT INTO fts_service(rowid, ticket_no, client_name, client_phone, product_name, model, serial, fault_desc, technician)
                        VALUES (NEW.id, COALESCE(NEW.ticket_no,''), COALESCE(NEW.client_name,''), COALESCE(NEW.client_phone,''), COALESCE(NEW.product_name,''), COALESCE(NEW.model,''), COALESCE(NEW.serial,''), COALESCE(NEW.fault_desc,''), COALESCE(NEW.technician,''));
                    END;

DROP TRIGGER IF EXISTS trg_purchase_grn;

CREATE TRIGGER IF NOT EXISTS trg_purchase_grn AFTER INSERT ON purchases
                WHEN COALESCE(NEW.grn_no, '') = '' AND COALESCE(NEW.vendor_name, '') NOT IN ('Initial Stock', 'Direct Inventory Add')
                BEGIN
                    INSERT INTO grn_header (grn_no, date, vendor_name, invoice_no, subtotal, discount, total,
                                            paid_amount, due_amount, status, source, notes, created_at)
                    VALUES ('GRN-AUTO-' || printf('%06d', NEW.id), NEW.date, COALESCE(NEW.vendor_name, 'General Supplier'), '',
                            NEW.total, 0, NEW.total, 0, NEW.total, 'Unpaid', 'AUTO',
                            'Auto GRN (stock entry)', NEW.date);
                    INSERT INTO grn_items (grn_id, code, name, uom, qty, rate, total)
                    VALUES ((SELECT id FROM grn_header WHERE grn_no = 'GRN-AUTO-' || printf('%06d', NEW.id)),
                            NEW.code, NEW.name,
                            COALESCE((SELECT uom FROM products WHERE code = NEW.code), 'pcs'),
                            NEW.qty, NEW.purchase_price, NEW.total);
                    UPDATE purchases SET grn_no = 'GRN-AUTO-' || printf('%06d', NEW.id)
                     WHERE id = NEW.id;
                END;

-- ==== GUARD TRIGGERS (ported from kme.py's kme_install_amount_guards) ====
-- Last line of defence: whatever screen or code path writes, an impossible
-- amount (absurdly large, negative where it shouldn't be, or stored as text
-- garbage) never reaches the table. Column sets copied verbatim from
-- KME_AMOUNT_GUARDS (kme.py source ~line 39420); generated here as static SQL
-- (not kme.py's runtime PRAGMA introspection) since the mobile schema is fixed.
DROP TRIGGER IF EXISTS kme_guard_products_i;
CREATE TRIGGER IF NOT EXISTS kme_guard_products_i BEFORE INSERT ON products WHEN (typeof(NEW.price) IN ('real','integer') AND abs(NEW.price)>1e11) OR (typeof(NEW.purchase_price) IN ('real','integer') AND abs(NEW.purchase_price)>1e11) OR (typeof(NEW.stock) IN ('real','integer') AND abs(NEW.stock)>1e11) OR (typeof(NEW.price) IN ('real','integer') AND NEW.price<-0.005) OR (typeof(NEW.purchase_price) IN ('real','integer') AND NEW.purchase_price<-0.005) OR (typeof(NEW.price)='text' AND NEW.price<>'') OR (typeof(NEW.purchase_price)='text' AND NEW.purchase_price<>'') OR (typeof(NEW.stock)='text' AND NEW.stock<>'') BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (products)'); END;
DROP TRIGGER IF EXISTS kme_guard_products_u;
CREATE TRIGGER IF NOT EXISTS kme_guard_products_u BEFORE UPDATE ON products WHEN (NEW.price IS NOT OLD.price AND ((typeof(NEW.price) IN ('real','integer') AND abs(NEW.price)>1e11) OR (typeof(NEW.price) IN ('real','integer') AND NEW.price<-0.005) OR (typeof(NEW.price)='text' AND NEW.price<>''))) OR (NEW.purchase_price IS NOT OLD.purchase_price AND ((typeof(NEW.purchase_price) IN ('real','integer') AND abs(NEW.purchase_price)>1e11) OR (typeof(NEW.purchase_price) IN ('real','integer') AND NEW.purchase_price<-0.005) OR (typeof(NEW.purchase_price)='text' AND NEW.purchase_price<>''))) OR (NEW.stock IS NOT OLD.stock AND ((typeof(NEW.stock) IN ('real','integer') AND abs(NEW.stock)>1e11) OR (typeof(NEW.stock)='text' AND NEW.stock<>''))) BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (products)'); END;
DROP TRIGGER IF EXISTS kme_guard_product_batches_i;
CREATE TRIGGER IF NOT EXISTS kme_guard_product_batches_i BEFORE INSERT ON product_batches WHEN (typeof(NEW.purchase_rate) IN ('real','integer') AND abs(NEW.purchase_rate)>1e11) OR (typeof(NEW.effective_rate) IN ('real','integer') AND abs(NEW.effective_rate)>1e11) OR (typeof(NEW.qty_in) IN ('real','integer') AND abs(NEW.qty_in)>1e11) OR (typeof(NEW.qty_remaining) IN ('real','integer') AND abs(NEW.qty_remaining)>1e11) OR (typeof(NEW.purchase_rate) IN ('real','integer') AND NEW.purchase_rate<-0.005) OR (typeof(NEW.effective_rate) IN ('real','integer') AND NEW.effective_rate<-0.005) OR (typeof(NEW.qty_in) IN ('real','integer') AND NEW.qty_in<-0.005) OR (typeof(NEW.purchase_rate)='text' AND NEW.purchase_rate<>'') OR (typeof(NEW.effective_rate)='text' AND NEW.effective_rate<>'') OR (typeof(NEW.qty_in)='text' AND NEW.qty_in<>'') OR (typeof(NEW.qty_remaining)='text' AND NEW.qty_remaining<>'') BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (product_batches)'); END;
DROP TRIGGER IF EXISTS kme_guard_product_batches_u;
CREATE TRIGGER IF NOT EXISTS kme_guard_product_batches_u BEFORE UPDATE ON product_batches WHEN (NEW.purchase_rate IS NOT OLD.purchase_rate AND ((typeof(NEW.purchase_rate) IN ('real','integer') AND abs(NEW.purchase_rate)>1e11) OR (typeof(NEW.purchase_rate) IN ('real','integer') AND NEW.purchase_rate<-0.005) OR (typeof(NEW.purchase_rate)='text' AND NEW.purchase_rate<>''))) OR (NEW.effective_rate IS NOT OLD.effective_rate AND ((typeof(NEW.effective_rate) IN ('real','integer') AND abs(NEW.effective_rate)>1e11) OR (typeof(NEW.effective_rate) IN ('real','integer') AND NEW.effective_rate<-0.005) OR (typeof(NEW.effective_rate)='text' AND NEW.effective_rate<>''))) OR (NEW.qty_in IS NOT OLD.qty_in AND ((typeof(NEW.qty_in) IN ('real','integer') AND abs(NEW.qty_in)>1e11) OR (typeof(NEW.qty_in) IN ('real','integer') AND NEW.qty_in<-0.005) OR (typeof(NEW.qty_in)='text' AND NEW.qty_in<>''))) OR (NEW.qty_remaining IS NOT OLD.qty_remaining AND ((typeof(NEW.qty_remaining) IN ('real','integer') AND abs(NEW.qty_remaining)>1e11) OR (typeof(NEW.qty_remaining)='text' AND NEW.qty_remaining<>''))) BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (product_batches)'); END;
DROP TRIGGER IF EXISTS kme_guard_sales_i;
CREATE TRIGGER IF NOT EXISTS kme_guard_sales_i BEFORE INSERT ON sales WHEN (typeof(NEW.subtotal) IN ('real','integer') AND abs(NEW.subtotal)>1e11) OR (typeof(NEW.discount) IN ('real','integer') AND abs(NEW.discount)>1e11) OR (typeof(NEW.total) IN ('real','integer') AND abs(NEW.total)>1e11) OR (typeof(NEW.paid_amount) IN ('real','integer') AND abs(NEW.paid_amount)>1e11) OR (typeof(NEW.due_amount) IN ('real','integer') AND abs(NEW.due_amount)>1e11) OR (typeof(NEW.subtotal) IN ('real','integer') AND NEW.subtotal<-0.005) OR (typeof(NEW.discount) IN ('real','integer') AND NEW.discount<-0.005) OR (typeof(NEW.total) IN ('real','integer') AND NEW.total<-0.005) OR (typeof(NEW.paid_amount) IN ('real','integer') AND NEW.paid_amount<-0.005) OR (typeof(NEW.due_amount) IN ('real','integer') AND NEW.due_amount<-0.005) OR (typeof(NEW.subtotal)='text' AND NEW.subtotal<>'') OR (typeof(NEW.discount)='text' AND NEW.discount<>'') OR (typeof(NEW.total)='text' AND NEW.total<>'') OR (typeof(NEW.paid_amount)='text' AND NEW.paid_amount<>'') OR (typeof(NEW.due_amount)='text' AND NEW.due_amount<>'') BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (sales)'); END;
DROP TRIGGER IF EXISTS kme_guard_sales_u;
CREATE TRIGGER IF NOT EXISTS kme_guard_sales_u BEFORE UPDATE ON sales WHEN (NEW.subtotal IS NOT OLD.subtotal AND ((typeof(NEW.subtotal) IN ('real','integer') AND abs(NEW.subtotal)>1e11) OR (typeof(NEW.subtotal) IN ('real','integer') AND NEW.subtotal<-0.005) OR (typeof(NEW.subtotal)='text' AND NEW.subtotal<>''))) OR (NEW.discount IS NOT OLD.discount AND ((typeof(NEW.discount) IN ('real','integer') AND abs(NEW.discount)>1e11) OR (typeof(NEW.discount) IN ('real','integer') AND NEW.discount<-0.005) OR (typeof(NEW.discount)='text' AND NEW.discount<>''))) OR (NEW.total IS NOT OLD.total AND ((typeof(NEW.total) IN ('real','integer') AND abs(NEW.total)>1e11) OR (typeof(NEW.total) IN ('real','integer') AND NEW.total<-0.005) OR (typeof(NEW.total)='text' AND NEW.total<>''))) OR (NEW.paid_amount IS NOT OLD.paid_amount AND ((typeof(NEW.paid_amount) IN ('real','integer') AND abs(NEW.paid_amount)>1e11) OR (typeof(NEW.paid_amount) IN ('real','integer') AND NEW.paid_amount<-0.005) OR (typeof(NEW.paid_amount)='text' AND NEW.paid_amount<>''))) OR (NEW.due_amount IS NOT OLD.due_amount AND ((typeof(NEW.due_amount) IN ('real','integer') AND abs(NEW.due_amount)>1e11) OR (typeof(NEW.due_amount) IN ('real','integer') AND NEW.due_amount<-0.005) OR (typeof(NEW.due_amount)='text' AND NEW.due_amount<>''))) BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (sales)'); END;
DROP TRIGGER IF EXISTS kme_guard_sales_details_i;
CREATE TRIGGER IF NOT EXISTS kme_guard_sales_details_i BEFORE INSERT ON sales_details WHEN (typeof(NEW.qty) IN ('real','integer') AND abs(NEW.qty)>1e11) OR (typeof(NEW.unit_price) IN ('real','integer') AND abs(NEW.unit_price)>1e11) OR (typeof(NEW.line_total) IN ('real','integer') AND abs(NEW.line_total)>1e11) OR (typeof(NEW.qty) IN ('real','integer') AND NEW.qty<-0.005) OR (typeof(NEW.unit_price) IN ('real','integer') AND NEW.unit_price<-0.005) OR (typeof(NEW.qty)='text' AND NEW.qty<>'') OR (typeof(NEW.unit_price)='text' AND NEW.unit_price<>'') OR (typeof(NEW.line_total)='text' AND NEW.line_total<>'') BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (sales_details)'); END;
DROP TRIGGER IF EXISTS kme_guard_sales_details_u;
CREATE TRIGGER IF NOT EXISTS kme_guard_sales_details_u BEFORE UPDATE ON sales_details WHEN (NEW.qty IS NOT OLD.qty AND ((typeof(NEW.qty) IN ('real','integer') AND abs(NEW.qty)>1e11) OR (typeof(NEW.qty) IN ('real','integer') AND NEW.qty<-0.005) OR (typeof(NEW.qty)='text' AND NEW.qty<>''))) OR (NEW.unit_price IS NOT OLD.unit_price AND ((typeof(NEW.unit_price) IN ('real','integer') AND abs(NEW.unit_price)>1e11) OR (typeof(NEW.unit_price) IN ('real','integer') AND NEW.unit_price<-0.005) OR (typeof(NEW.unit_price)='text' AND NEW.unit_price<>''))) OR (NEW.line_total IS NOT OLD.line_total AND ((typeof(NEW.line_total) IN ('real','integer') AND abs(NEW.line_total)>1e11) OR (typeof(NEW.line_total)='text' AND NEW.line_total<>''))) BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (sales_details)'); END;
DROP TRIGGER IF EXISTS kme_guard_customer_due_collections_i;
CREATE TRIGGER IF NOT EXISTS kme_guard_customer_due_collections_i BEFORE INSERT ON customer_due_collections WHEN (typeof(NEW.amount_paid) IN ('real','integer') AND abs(NEW.amount_paid)>1e11) OR (typeof(NEW.due_discount) IN ('real','integer') AND abs(NEW.due_discount)>1e11) OR (typeof(NEW.amount_paid) IN ('real','integer') AND NEW.amount_paid<-0.005) OR (typeof(NEW.due_discount) IN ('real','integer') AND NEW.due_discount<-0.005) OR (typeof(NEW.amount_paid)='text' AND NEW.amount_paid<>'') OR (typeof(NEW.due_discount)='text' AND NEW.due_discount<>'') BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (customer_due_collections)'); END;
DROP TRIGGER IF EXISTS kme_guard_customer_due_collections_u;
CREATE TRIGGER IF NOT EXISTS kme_guard_customer_due_collections_u BEFORE UPDATE ON customer_due_collections WHEN (NEW.amount_paid IS NOT OLD.amount_paid AND ((typeof(NEW.amount_paid) IN ('real','integer') AND abs(NEW.amount_paid)>1e11) OR (typeof(NEW.amount_paid) IN ('real','integer') AND NEW.amount_paid<-0.005) OR (typeof(NEW.amount_paid)='text' AND NEW.amount_paid<>''))) OR (NEW.due_discount IS NOT OLD.due_discount AND ((typeof(NEW.due_discount) IN ('real','integer') AND abs(NEW.due_discount)>1e11) OR (typeof(NEW.due_discount) IN ('real','integer') AND NEW.due_discount<-0.005) OR (typeof(NEW.due_discount)='text' AND NEW.due_discount<>''))) BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (customer_due_collections)'); END;
-- EOD cash-over is a signed contra-expense (negative amount) by design.
-- Permit that sign only for the system-generated VAR_/EOD AUTO_RECONCILE
-- rows below; ordinary negative expenses and payments remain forbidden.
DROP TRIGGER IF EXISTS kme_guard_expenses_i;
CREATE TRIGGER IF NOT EXISTS kme_guard_expenses_i BEFORE INSERT ON expenses WHEN (typeof(NEW.amount) IN ('real','integer') AND abs(NEW.amount)>1e11) OR (typeof(NEW.amount) IN ('real','integer') AND NEW.amount<-0.005 AND NOT (COALESCE(NEW.source,'')='AUTO_RECONCILE' AND NEW.category='Cash Over (AUTO)' AND COALESCE(NEW.ref_no,'') LIKE 'VAR_%')) OR (typeof(NEW.amount)='text' AND NEW.amount<>'') BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (expenses)'); END;
DROP TRIGGER IF EXISTS kme_guard_expenses_u;
CREATE TRIGGER IF NOT EXISTS kme_guard_expenses_u BEFORE UPDATE ON expenses WHEN (NEW.amount IS NOT OLD.amount AND ((typeof(NEW.amount) IN ('real','integer') AND abs(NEW.amount)>1e11) OR (typeof(NEW.amount) IN ('real','integer') AND NEW.amount<-0.005 AND NOT (COALESCE(NEW.source,'')='AUTO_RECONCILE' AND NEW.category='Cash Over (AUTO)' AND COALESCE(NEW.ref_no,'') LIKE 'VAR_%')) OR (typeof(NEW.amount)='text' AND NEW.amount<>''))) BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (expenses)'); END;
DROP TRIGGER IF EXISTS kme_guard_expense_payments_i;
CREATE TRIGGER IF NOT EXISTS kme_guard_expense_payments_i BEFORE INSERT ON expense_payments WHEN (typeof(NEW.amount) IN ('real','integer') AND abs(NEW.amount)>1e11) OR (typeof(NEW.amount) IN ('real','integer') AND NEW.amount<-0.005 AND NOT (COALESCE(NEW.source,'')='AUTO_RECONCILE' AND EXISTS(SELECT 1 FROM expenses e WHERE e.id=NEW.expense_id AND e.source='AUTO_RECONCILE' AND e.category='Cash Over (AUTO)' AND e.ref_no LIKE 'VAR_%'))) OR (typeof(NEW.amount)='text' AND NEW.amount<>'') BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (expense_payments)'); END;
DROP TRIGGER IF EXISTS kme_guard_expense_payments_u;
CREATE TRIGGER IF NOT EXISTS kme_guard_expense_payments_u BEFORE UPDATE ON expense_payments WHEN (NEW.amount IS NOT OLD.amount AND ((typeof(NEW.amount) IN ('real','integer') AND abs(NEW.amount)>1e11) OR (typeof(NEW.amount) IN ('real','integer') AND NEW.amount<-0.005 AND NOT (COALESCE(NEW.source,'')='AUTO_RECONCILE' AND EXISTS(SELECT 1 FROM expenses e WHERE e.id=NEW.expense_id AND e.source='AUTO_RECONCILE' AND e.category='Cash Over (AUTO)' AND e.ref_no LIKE 'VAR_%'))) OR (typeof(NEW.amount)='text' AND NEW.amount<>''))) BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (expense_payments)'); END;
DROP TRIGGER IF EXISTS kme_guard_grn_header_i;
CREATE TRIGGER IF NOT EXISTS kme_guard_grn_header_i BEFORE INSERT ON grn_header WHEN (typeof(NEW.total) IN ('real','integer') AND abs(NEW.total)>1e11) OR (typeof(NEW.paid_amount) IN ('real','integer') AND abs(NEW.paid_amount)>1e11) OR (typeof(NEW.subtotal) IN ('real','integer') AND abs(NEW.subtotal)>1e11) OR (typeof(NEW.due_amount) IN ('real','integer') AND abs(NEW.due_amount)>1e11) OR (typeof(NEW.total) IN ('real','integer') AND NEW.total<-0.005) OR (typeof(NEW.paid_amount) IN ('real','integer') AND NEW.paid_amount<-0.005) OR (typeof(NEW.total)='text' AND NEW.total<>'') OR (typeof(NEW.paid_amount)='text' AND NEW.paid_amount<>'') OR (typeof(NEW.subtotal)='text' AND NEW.subtotal<>'') OR (typeof(NEW.due_amount)='text' AND NEW.due_amount<>'') BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (grn_header)'); END;
DROP TRIGGER IF EXISTS kme_guard_grn_header_u;
CREATE TRIGGER IF NOT EXISTS kme_guard_grn_header_u BEFORE UPDATE ON grn_header WHEN (NEW.total IS NOT OLD.total AND ((typeof(NEW.total) IN ('real','integer') AND abs(NEW.total)>1e11) OR (typeof(NEW.total) IN ('real','integer') AND NEW.total<-0.005) OR (typeof(NEW.total)='text' AND NEW.total<>''))) OR (NEW.paid_amount IS NOT OLD.paid_amount AND ((typeof(NEW.paid_amount) IN ('real','integer') AND abs(NEW.paid_amount)>1e11) OR (typeof(NEW.paid_amount) IN ('real','integer') AND NEW.paid_amount<-0.005) OR (typeof(NEW.paid_amount)='text' AND NEW.paid_amount<>''))) OR (NEW.subtotal IS NOT OLD.subtotal AND ((typeof(NEW.subtotal) IN ('real','integer') AND abs(NEW.subtotal)>1e11) OR (typeof(NEW.subtotal)='text' AND NEW.subtotal<>''))) OR (NEW.due_amount IS NOT OLD.due_amount AND ((typeof(NEW.due_amount) IN ('real','integer') AND abs(NEW.due_amount)>1e11) OR (typeof(NEW.due_amount)='text' AND NEW.due_amount<>''))) BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (grn_header)'); END;
DROP TRIGGER IF EXISTS kme_guard_grn_payments_i;
CREATE TRIGGER IF NOT EXISTS kme_guard_grn_payments_i BEFORE INSERT ON grn_payments WHEN (typeof(NEW.amount) IN ('real','integer') AND abs(NEW.amount)>1e11) OR (typeof(NEW.amount) IN ('real','integer') AND NEW.amount<-0.005) OR (typeof(NEW.amount)='text' AND NEW.amount<>'') BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (grn_payments)'); END;
DROP TRIGGER IF EXISTS kme_guard_grn_payments_u;
CREATE TRIGGER IF NOT EXISTS kme_guard_grn_payments_u BEFORE UPDATE ON grn_payments WHEN (NEW.amount IS NOT OLD.amount AND ((typeof(NEW.amount) IN ('real','integer') AND abs(NEW.amount)>1e11) OR (typeof(NEW.amount) IN ('real','integer') AND NEW.amount<-0.005) OR (typeof(NEW.amount)='text' AND NEW.amount<>''))) BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (grn_payments)'); END;
DROP TRIGGER IF EXISTS kme_guard_account_transfers_i;
CREATE TRIGGER IF NOT EXISTS kme_guard_account_transfers_i BEFORE INSERT ON account_transfers WHEN (typeof(NEW.amount) IN ('real','integer') AND abs(NEW.amount)>1e11) OR (typeof(NEW.amount) IN ('real','integer') AND NEW.amount<-0.005) OR (typeof(NEW.amount)='text' AND NEW.amount<>'') BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (account_transfers)'); END;
DROP TRIGGER IF EXISTS kme_guard_account_transfers_u;
CREATE TRIGGER IF NOT EXISTS kme_guard_account_transfers_u BEFORE UPDATE ON account_transfers WHEN (NEW.amount IS NOT OLD.amount AND ((typeof(NEW.amount) IN ('real','integer') AND abs(NEW.amount)>1e11) OR (typeof(NEW.amount) IN ('real','integer') AND NEW.amount<-0.005) OR (typeof(NEW.amount)='text' AND NEW.amount<>''))) BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (account_transfers)'); END;
DROP TRIGGER IF EXISTS kme_guard_direct_sell_advances_i;
CREATE TRIGGER IF NOT EXISTS kme_guard_direct_sell_advances_i BEFORE INSERT ON direct_sell_advances WHEN (typeof(NEW.amount) IN ('real','integer') AND abs(NEW.amount)>1e11) OR (typeof(NEW.amount) IN ('real','integer') AND NEW.amount<-0.005) OR (typeof(NEW.amount)='text' AND NEW.amount<>'') BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (direct_sell_advances)'); END;
DROP TRIGGER IF EXISTS kme_guard_direct_sell_advances_u;
CREATE TRIGGER IF NOT EXISTS kme_guard_direct_sell_advances_u BEFORE UPDATE ON direct_sell_advances WHEN (NEW.amount IS NOT OLD.amount AND ((typeof(NEW.amount) IN ('real','integer') AND abs(NEW.amount)>1e11) OR (typeof(NEW.amount) IN ('real','integer') AND NEW.amount<-0.005) OR (typeof(NEW.amount)='text' AND NEW.amount<>''))) BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (direct_sell_advances)'); END;
DROP TRIGGER IF EXISTS kme_guard_direct_sell_expenses_i;
CREATE TRIGGER IF NOT EXISTS kme_guard_direct_sell_expenses_i BEFORE INSERT ON direct_sell_expenses WHEN (typeof(NEW.amount) IN ('real','integer') AND abs(NEW.amount)>1e11) OR (typeof(NEW.amount) IN ('real','integer') AND NEW.amount<-0.005 AND NOT (COALESCE(NEW.source,'')='AUTO_RECONCILE' AND NEW.category='Cash Over (AUTO)' AND COALESCE(NEW.note,'') LIKE 'EOD auto adjustment%')) OR (typeof(NEW.amount)='text' AND NEW.amount<>'') BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (direct_sell_expenses)'); END;
DROP TRIGGER IF EXISTS kme_guard_direct_sell_expenses_u;
CREATE TRIGGER IF NOT EXISTS kme_guard_direct_sell_expenses_u BEFORE UPDATE ON direct_sell_expenses WHEN (NEW.amount IS NOT OLD.amount AND ((typeof(NEW.amount) IN ('real','integer') AND abs(NEW.amount)>1e11) OR (typeof(NEW.amount) IN ('real','integer') AND NEW.amount<-0.005 AND NOT (COALESCE(NEW.source,'')='AUTO_RECONCILE' AND NEW.category='Cash Over (AUTO)' AND COALESCE(NEW.note,'') LIKE 'EOD auto adjustment%')) OR (typeof(NEW.amount)='text' AND NEW.amount<>''))) BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (direct_sell_expenses)'); END;
DROP TRIGGER IF EXISTS kme_guard_direct_sell_collections_i;
CREATE TRIGGER IF NOT EXISTS kme_guard_direct_sell_collections_i BEFORE INSERT ON direct_sell_collections WHEN (typeof(NEW.amount) IN ('real','integer') AND abs(NEW.amount)>1e11) OR (typeof(NEW.amount)='text' AND NEW.amount<>'') BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (direct_sell_collections)'); END;
DROP TRIGGER IF EXISTS kme_guard_direct_sell_collections_u;
CREATE TRIGGER IF NOT EXISTS kme_guard_direct_sell_collections_u BEFORE UPDATE ON direct_sell_collections WHEN (NEW.amount IS NOT OLD.amount AND ((typeof(NEW.amount) IN ('real','integer') AND abs(NEW.amount)>1e11) OR (typeof(NEW.amount)='text' AND NEW.amount<>''))) BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (direct_sell_collections)'); END;
DROP TRIGGER IF EXISTS kme_guard_kme_vat_payments_i;
CREATE TRIGGER IF NOT EXISTS kme_guard_kme_vat_payments_i BEFORE INSERT ON kme_vat_payments WHEN (typeof(NEW.amount) IN ('real','integer') AND abs(NEW.amount)>1e11) OR (typeof(NEW.amount) IN ('real','integer') AND NEW.amount<-0.005) OR (typeof(NEW.amount)='text' AND NEW.amount<>'') BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (kme_vat_payments)'); END;
DROP TRIGGER IF EXISTS kme_guard_kme_vat_payments_u;
CREATE TRIGGER IF NOT EXISTS kme_guard_kme_vat_payments_u BEFORE UPDATE ON kme_vat_payments WHEN (NEW.amount IS NOT OLD.amount AND ((typeof(NEW.amount) IN ('real','integer') AND abs(NEW.amount)>1e11) OR (typeof(NEW.amount) IN ('real','integer') AND NEW.amount<-0.005) OR (typeof(NEW.amount)='text' AND NEW.amount<>''))) BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (kme_vat_payments)'); END;
DROP TRIGGER IF EXISTS kme_guard_kme_gl_line_i;
CREATE TRIGGER IF NOT EXISTS kme_guard_kme_gl_line_i BEFORE INSERT ON kme_gl_line WHEN (typeof(NEW.debit) IN ('real','integer') AND abs(NEW.debit)>1e11) OR (typeof(NEW.credit) IN ('real','integer') AND abs(NEW.credit)>1e11) OR (typeof(NEW.debit) IN ('real','integer') AND NEW.debit<-0.005) OR (typeof(NEW.credit) IN ('real','integer') AND NEW.credit<-0.005) OR (typeof(NEW.debit)='text' AND NEW.debit<>'') OR (typeof(NEW.credit)='text' AND NEW.credit<>'') BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (kme_gl_line)'); END;
DROP TRIGGER IF EXISTS kme_guard_kme_gl_line_u;
CREATE TRIGGER IF NOT EXISTS kme_guard_kme_gl_line_u BEFORE UPDATE ON kme_gl_line WHEN (NEW.debit IS NOT OLD.debit AND ((typeof(NEW.debit) IN ('real','integer') AND abs(NEW.debit)>1e11) OR (typeof(NEW.debit) IN ('real','integer') AND NEW.debit<-0.005) OR (typeof(NEW.debit)='text' AND NEW.debit<>''))) OR (NEW.credit IS NOT OLD.credit AND ((typeof(NEW.credit) IN ('real','integer') AND abs(NEW.credit)>1e11) OR (typeof(NEW.credit) IN ('real','integer') AND NEW.credit<-0.005) OR (typeof(NEW.credit)='text' AND NEW.credit<>''))) BEGIN SELECT RAISE(ABORT,'KME: invalid amount refused (kme_gl_line)'); END;

-- ==== DELETE GUARDS (ported from kme.py's kme_install_delete_guards) ====
-- History that money and stock figures are built on cannot be deleted from
-- any screen. Conditions copied verbatim from KME_DELETE_GUARDS
-- (kme.py source ~line 39442).
DROP TRIGGER IF EXISTS kme_guard_products_d;
CREATE TRIGGER IF NOT EXISTS kme_guard_products_d BEFORE DELETE ON products WHEN EXISTS(SELECT 1 FROM sales_details d WHERE d.product_id=OLD.code) OR EXISTS(SELECT 1 FROM service_parts sp WHERE sp.code=OLD.code) BEGIN SELECT RAISE(ABORT,'KME: এই পণ্যের বিক্রির ইতিহাস আছে — মুছা যাবে না / product has sales history'); END;
DROP TRIGGER IF EXISTS kme_guard_product_batches_d;
CREATE TRIGGER IF NOT EXISTS kme_guard_product_batches_d BEFORE DELETE ON product_batches WHEN EXISTS(SELECT 1 FROM sales_details d WHERE d.batch_id=OLD.batch_id AND OLD.batch_id>0) OR OLD.qty_remaining < OLD.qty_in - 0.0001 BEGIN SELECT RAISE(ABORT,'KME: এই ক্রয়ের মাল বিক্রি/ব্যবহার হয়ে গেছে — GRN মুছা যাবে না, রিটার্ন করুন / stock of this purchase was already used'); END;
DROP TRIGGER IF EXISTS kme_guard_grn_header_d;
CREATE TRIGGER IF NOT EXISTS kme_guard_grn_header_d BEFORE DELETE ON grn_header WHEN COALESCE(OLD.source,'')='DS_RECON' BEGIN SELECT RAISE(ABORT,'KME: Direct Sell reconciliation-এর GRN মুছা যাবে না / this GRN belongs to a posted reconciliation'); END;
DROP TRIGGER IF EXISTS kme_guard_clients_d;
CREATE TRIGGER IF NOT EXISTS kme_guard_clients_d BEFORE DELETE ON clients WHEN COALESCE(OLD.due_amount,0) > 0.009 BEGIN SELECT RAISE(ABORT,'KME: ক্লায়েন্টের বাকি আছে — মুছা যাবে না / client still has a due'); END;
DROP TRIGGER IF EXISTS kme_guard_vendors_d;
CREATE TRIGGER IF NOT EXISTS kme_guard_vendors_d BEFORE DELETE ON vendors WHEN COALESCE(OLD.due_payable,0) > 0.009 BEGIN SELECT RAISE(ABORT,'KME: ভেন্ডরের পাওনা আছে — মুছা যাবে না / vendor is still owed money'); END;

-- ==== LEDGER HISTORY (ported from kme.py's kme_install_ledger_history) ====
-- Editing or voiding an expense/GRN payment rewrites ledger rows; keep a copy
-- of every removed transaction_ledger row (kme.py source ~line 41637).
DROP TRIGGER IF EXISTS kme_ledger_keep;
CREATE TRIGGER IF NOT EXISTS kme_ledger_keep AFTER DELETE ON transaction_ledger BEGIN INSERT INTO kme_ledger_removed VALUES (datetime('now','localtime'), json_object('id', OLD.id,'ts', OLD.ts,'entry_type', OLD.entry_type,'ref_no', OLD.ref_no,'party_type', OLD.party_type,'party_name', OLD.party_name,'party_phone', OLD.party_phone,'debit', OLD.debit,'credit', OLD.credit,'due_delta', OLD.due_delta,'due_discount', OLD.due_discount,'balance_after', OLD.balance_after,'method', OLD.method,'note', OLD.note,'meta_json', OLD.meta_json,'created_by', OLD.created_by), OLD.ref_no, OLD.entry_type); END;
