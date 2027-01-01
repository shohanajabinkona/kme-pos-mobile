import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';

const accountChannels = ['Cash', 'Bank', 'bKash', 'Nagad', 'Rocket', 'Card', 'Cheque'];

/// Desktop's payment-label aliases.  The order of the substring rules is
/// significant: for example, "নগদ (মোবাইল)" is Nagad while plain "নগদ" is
/// Cash.  Keeping one canonicalizer also makes split-payment GL posting use
/// the same channel as the account ledger.
const _paymentAliases = <String, String>{
  'cash': 'Cash', 'নগদ': 'Cash', 'নগদে': 'Cash', 'ক্যাশ': 'Cash', 'ক্যাশ টাকা': 'Cash', 'নগদ টাকা': 'Cash',
  'bank': 'Bank', 'ব্যাংক': 'Bank', 'ব্যাঙ্ক': 'Bank', 'bank transfer': 'Bank', 'bank/transfer': 'Bank',
  'ব্যাংক ট্রান্সফার': 'Bank', 'transfer': 'Bank', 'online transfer': 'Bank', 'online': 'Bank', 'অনলাইন': 'Bank',
  'eft': 'Bank', 'npsb': 'Bank', 'rtgs': 'Bank', 'beftn': 'Bank', 'deposit': 'Bank', 'ব্যাংক জমা': 'Bank',
  'bkash': 'bKash', 'বিকাশ': 'bKash', 'বিকাশ (bkash)': 'bKash',
  'nagad': 'Nagad', 'নগদ (মোবাইল)': 'Nagad', 'নগদ মোবাইল': 'Nagad', 'নগদ-মোবাইল': 'Nagad',
  'নগদ(মোবাইল)': 'Nagad', 'নগদ মোবাইল ব্যাংকিং': 'Nagad', 'mob. nagad': 'Nagad',
  'rocket': 'Rocket', 'রকেট': 'Rocket',
  'card': 'Card', 'pos': 'Card', 'কার্ড': 'Card', 'card / pos': 'Card', 'card/pos': 'Card', 'কার্ড / পিওএস': 'Card',
  'cheque': 'Cheque', 'check': 'Cheque', 'চেক': 'Cheque',
  'due': 'Due', 'credit': 'Due', 'unpaid': 'Due', 'baki': 'Due', 'bakí': 'Due', 'বাকি': 'Due', 'বাকী': 'Due',
};

String _canonicalPaymentLabel(String value) {
  final lower = value.toLowerCase();
  final compact = lower.replaceAll(RegExp(r'\s+'), ' ');
  final exact = _paymentAliases[lower] ?? _paymentAliases[compact];
  if (exact != null) return exact;
  const rules = <(String, String)>[
    ('মোবাইল', 'Nagad'), ('ব্যাংক', 'Bank'), ('বিকাশ', 'bKash'), ('রকেট', 'Rocket'),
    ('নগদ', 'Cash'), ('ক্যাশ', 'Cash'), ('চেক', 'Cheque'), ('কার্ড', 'Card'),
    ('bkash', 'bKash'), ('nagad', 'Nagad'), ('rocket', 'Rocket'),
    ('cheq', 'Cheque'), ('check', 'Cheque'), ('card', 'Card'), ('pos', 'Card'),
    ('eft', 'Bank'), ('npsb', 'Bank'), ('rtgs', 'Bank'), ('beftn', 'Bank'),
    ('transfer', 'Bank'), ('bank', 'Bank'), ('cash', 'Cash'),
    ('due', 'Due'), ('credit', 'Due'), ('unpaid', 'Due'), ('বাকি', 'Due'),
  ];
  for (final rule in rules) {
    if (lower.contains(rule.$1)) return rule.$2;
  }
  return value;
}

/// Any payment-method text -> exactly one channel (desktop
/// kme_canon_payment_label + kme_normalize_channel). Unknown labels retain
/// the desktop fallback of Cash for account-ledger purposes.
String normalizeChannel(Object? raw) {
  final value = '${raw ?? ''}'.trim();
  if (value.isEmpty) return 'Cash';
  final canonical = _canonicalPaymentLabel(value);
  return accountChannels.contains(canonical) ? canonical : 'Cash';
}

/// 'Cash (1,000) + bKash (500)' -> {Cash: 1000, bKash: 500}; plain method -> whole amount.
Map<String, double> parseSplit(Object? method, double paid) {
  final s = '${method ?? ''}'.trim();
  if (paid <= 0.0001) return {};
  final low = s.toLowerCase();
  if (s.contains('+')) {
    final out = <String, double>{};
    final re = RegExp(r'^(.+?)\s*(?:\(|:|\s)\s*([\d,]+(?:\.\d+)?)\s*\)?$');
    for (final part in s.split('+')) {
      final p = part.trim();
      if (p.toLowerCase().contains('storecredit') || p.toLowerCase().contains('store credit')) continue;
      final m = re.firstMatch(p);
      if (m != null) {
        final amt = double.tryParse(m.group(2)!.replaceAll(',', '')) ?? 0;
        if (amt > 0) out.update(normalizeChannel(m.group(1)), (v) => v + amt, ifAbsent: () => amt);
      }
    }
    if (out.isNotEmpty || low.contains('storecredit') || low.contains('store credit')) return out;
  }
  if (low.contains('storecredit') || low.contains('store credit')) return {};
  return {normalizeChannel(s): paid};
}

class AccountRow {
  final String date;
  final String channel;
  final String type;
  final String ref;
  final String party;
  final double inflow;
  final double outflow;
  final String note;
  const AccountRow(this.date, this.channel, this.type, this.ref, this.party, this.inflow, this.outflow, this.note);
}

class AccountSummary {
  final Map<String, double> opening;
  final Map<String, double> inflow;
  final Map<String, double> outflow;
  const AccountSummary(this.opening, this.inflow, this.outflow);
  double balance(String ch) => (opening[ch] ?? 0) + (inflow[ch] ?? 0) - (outflow[ch] ?? 0);
  double get total => accountChannels.fold(0.0, (a, c) => a + balance(c));
}

class AccountsRepository {
  Future<Database> get _db async => DatabaseHelper.instance.database;

  static double _d(Object? v) => v is num ? v.toDouble() : (double.tryParse('${v ?? ''}') ?? 0);
  static String _day(Object? v) {
    final s = '${v ?? ''}';
    return s.length >= 10 ? s.substring(0, 10) : s;
  }

  /// Every cash / bank / MFS movement in [from]..[to] (yyyy-MM-dd, inclusive).
  Future<List<AccountRow>> movements(String from, String to) async {
    final db = await _db;
    final out = <AccountRow>[];
    final a = [from, to];

    for (final r in await db.rawQuery(
        "SELECT date, bill_no, customer_name, payment_method, paid_amount FROM sales "
        "WHERE COALESCE(sale_mode,'STOCK_SELL')='STOCK_SELL' AND COALESCE(status,'Completed')!='Cancelled' AND paid_amount>0 "
        "AND substr(date,1,10) BETWEEN ? AND ?",
        a)) {
      parseSplit(r['payment_method'], _d(r['paid_amount'])).forEach((ch, v) {
        out.add(AccountRow(_day(r['date']), ch, 'Sale', '${r['bill_no']}', '${r['customer_name'] ?? ''}', v, 0, ''));
      });
    }
    for (final r in await db.rawQuery(
        "SELECT date, receipt_no, customer_name, payment_method, amount_paid FROM customer_due_collections "
        "WHERE amount_paid>0 AND substr(date,1,10) BETWEEN ? AND ?",
        a)) {
      parseSplit(r['payment_method'], _d(r['amount_paid'])).forEach((ch, v) {
        out.add(AccountRow(_day(r['date']), ch, 'Due collection', '${r['receipt_no']}', '${r['customer_name'] ?? ''}', v, 0, ''));
      });
    }
    for (final r in await db.rawQuery(
        "SELECT COALESCE(NULLIF(delivery_date,''),date) AS d, ticket_no, client_name, COALESCE(NULLIF(payment_method,''),'Cash') AS pm, paid_amount "
        "FROM service_tickets WHERE status='Delivered' AND paid_amount>0 AND substr(COALESCE(NULLIF(delivery_date,''),date),1,10) BETWEEN ? AND ?",
        a)) {
      out.add(AccountRow(_day(r['d']), normalizeChannel(r['pm']), 'Service', '${r['ticket_no']}', '${r['client_name'] ?? ''}', _d(r['paid_amount']), 0, ''));
    }
    for (final r in await db.rawQuery(
        "SELECT p.date, COALESCE(e.voucher_no,'') AS v, COALESCE(e.payee,'') AS payee, COALESCE(NULLIF(p.method,''),'Cash') AS m, p.amount "
        "FROM expense_payments p LEFT JOIN expenses e ON e.id=p.expense_id WHERE p.amount>0 AND substr(p.date,1,10) BETWEEN ? AND ?",
        a)) {
      out.add(AccountRow(_day(r['date']), normalizeChannel(r['m']), 'Expense', '${r['v']}', '${r['payee']}', 0, _d(r['amount']), ''));
    }
    for (final r in await db.rawQuery(
        "SELECT p.date, p.grn_no, COALESCE(h.vendor_name,'') AS vendor, p.method, p.amount FROM grn_payments p "
        "LEFT JOIN grn_header h ON h.id=p.grn_id WHERE p.amount>0 AND LOWER(COALESCE(p.method,'Cash'))!='due' "
        "AND substr(p.date,1,10) BETWEEN ? AND ?",
        a)) {
      out.add(AccountRow(_day(r['date']), normalizeChannel(r['method']), 'Vendor payment', '${r['grn_no']}', '${r['vendor']}', 0, _d(r['amount']), ''));
    }
    for (final r in await db.rawQuery(
        "SELECT date, return_no, customer_name, refund_mode, refund_amount FROM sales_returns "
        "WHERE refund_amount>0 AND substr(date,1,10) BETWEEN ? AND ?",
        a)) {
      final mode = '${r['refund_mode'] ?? ''}'.toLowerCase();
      if (mode.contains('store') || mode.contains('credit') || mode.contains('wallet')) continue;
      out.add(AccountRow(_day(r['date']), 'Cash', 'Sales return', '${r['return_no']}', '${r['customer_name'] ?? ''}', 0, _d(r['refund_amount']), ''));
    }
    for (final r in await db.rawQuery(
        "SELECT date, from_acc, to_acc, amount, ref_no, note FROM account_transfers WHERE substr(date,1,10) BETWEEN ? AND ?", a)) {
      final f = normalizeChannel(r['from_acc']), t = normalizeChannel(r['to_acc']);
      out.add(AccountRow(_day(r['date']), f, 'Transfer out', '${r['ref_no'] ?? ''}', '→ $t', 0, _d(r['amount']), '${r['note'] ?? ''}'));
      out.add(AccountRow(_day(r['date']), t, 'Transfer in', '${r['ref_no'] ?? ''}', '← $f', _d(r['amount']), 0, '${r['note'] ?? ''}'));
    }
    // Money outside sales/due/expense/GRN tables -- desktop kme_other_money_rows
    void other(Object? d, Object? ref, Object? party, Object? ch, double v, String kind) {
      v = double.parse(v.toStringAsFixed(2));
      if (v == 0) return;
      out.add(AccountRow(_day(d), normalizeChannel(ch), kind, '${ref ?? ''}', '${party ?? ''}', v > 0 ? v : 0, v < 0 ? -v : 0, ''));
    }

    for (final r in await db.rawQuery(
        "SELECT ts, ref_no, method, debit-credit AS v FROM transaction_ledger WHERE entry_type='DIRECT_SELL_RECON' AND substr(ts,1,10) BETWEEN ? AND ?", a)) {
      other(r['ts'], r['ref_no'], 'Direct Sell', r['method'], _d(r['v']), 'Direct Sell Recon');
    }
    for (final r in await db.rawQuery(
        "SELECT ts, ref_no, party_name, method, credit FROM transaction_ledger WHERE entry_type='CUSTOMER_ADVANCE_CASH' AND substr(ts,1,10) BETWEEN ? AND ?", a)) {
      other(r['ts'], r['ref_no'], r['party_name'], r['method'], _d(r['credit']), 'Customer Advance');
    }
    for (final r in await db.rawQuery(
        "SELECT date, 'VOP-'||id AS ref, vendor_name, payment_method, amount FROM vendor_opening_payments WHERE amount>0 AND substr(date,1,10) BETWEEN ? AND ?", a)) {
      other(r['date'], r['ref'], r['vendor_name'], r['payment_method'], -_d(r['amount']), 'Vendor Opening Pay');
    }
    for (final r in await db.rawQuery(
        "SELECT date, 'VAT-'||id||' '||COALESCE(challan_no,'') AS ref, method, amount FROM kme_vat_payments WHERE COALESCE(voided,0)=0 AND substr(date,1,10) BETWEEN ? AND ?", a)) {
      other(r['date'], r['ref'], 'NBR (VAT)', r['method'], -_d(r['amount']), 'VAT Payment');
    }
    for (final r in await db.rawQuery(
        "SELECT date, ref, party, method, amount, kind FROM kme_income WHERE substr(date,1,10) BETWEEN ? AND ?", a)) {
      other(r['date'], r['ref'], r['party'], r['method'], _d(r['amount']), r['kind'] == 'AMC' ? 'AMC Receipt' : 'Service Due Collection');
    }
    for (final r in await db.rawQuery(
        "SELECT received_date, 'VCR-'||id AS ref, vendor_name, method, amount FROM kme_vendor_credits WHERE COALESCE(received_date,'')<>'' AND substr(received_date,1,10) BETWEEN ? AND ?", a)) {
      other(r['received_date'], r['ref'], r['vendor_name'], r['method'], _d(r['amount']), 'Vendor Refund');
    }
    for (final r in await db.rawQuery(
        "SELECT j.jdate, j.src_no, l.debit-l.credit AS v FROM kme_gl_line l JOIN kme_gl_journal j ON j.id=l.journal_id "
        "LEFT JOIN kme_gl_journal o ON o.id=j.reversal_of WHERE l.account_code='1110' "
        "AND COALESCE(o.src_type,j.src_type)='TAX_PERIOD' AND substr(j.jdate,1,10) BETWEEN ? AND ?", a)) {
      other(r['jdate'], r['src_no'], 'Cash count', 'Cash', _d(r['v']), 'Cash Over/Short');
    }

    out.sort((x, y) => y.date.compareTo(x.date));
    return out;
  }

  Future<Map<String, double>> opening(String asOf) async {
    final db = await _db;
    final m = {for (final c in accountChannels) c: 0.0};
    for (final r in await db.rawQuery(
        "SELECT party_key, COALESCE(SUM(delta),0) AS s FROM kme_balance_events WHERE kind='ACCOUNT' AND substr(effective_date,1,10)<=? GROUP BY party_key",
        [asOf])) {
      final ch = normalizeChannel(r['party_key']);
      m[ch] = (m[ch] ?? 0) + _d(r['s']);
    }
    return m;
  }

  Future<AccountSummary> summary(String from, String to) async {
    final rows = await movements(from, to);
    final inn = {for (final c in accountChannels) c: 0.0};
    final out = {for (final c in accountChannels) c: 0.0};
    for (final r in rows) {
      inn[r.channel] = (inn[r.channel] ?? 0) + r.inflow;
      out[r.channel] = (out[r.channel] ?? 0) + r.outflow;
    }
    return AccountSummary(await opening(to), inn, out);
  }

  /// Contra transfer between two channels. Returns an error text or null.
  Future<String?> transfer({
    required String from,
    required String to,
    required double amount,
    required String date,
    String ref = '',
    String note = '',
    String user = 'mobile',
  }) async {
    if (from == to) return 'From আর To এক হতে পারবে না';
    if (amount <= 0) return 'Amount শূন্যের বেশি হতে হবে';
    if (DateTime.tryParse(date) == null) return 'তারিখ ঠিক নয় (yyyy-MM-dd)';
    final db = await _db;
    await db.insert('account_transfers', {
      'date': date,
      'from_acc': from,
      'to_acc': to,
      'amount': double.parse(amount.toStringAsFixed(2)),
      'ref_no': ref,
      'note': note,
      'created_by': user,
      'created_at': DateTime.now().toIso8601String(),
    });
    await db.insert('audit_log', {
      'date': DateTime.now().toIso8601String(),
      'action': 'ACCOUNT_TRANSFER',
      'detail': '$from -> $to ${amount.toStringAsFixed(2)} on $date $ref',
    });
    return null;
  }

  Future<List<Map<String, Object?>>> recentTransfers({int limit = 100}) async {
    final db = await _db;
    return db.query('account_transfers', orderBy: 'id DESC', limit: limit);
  }

  /// Sets the opening balance of one channel (replaces the earlier opening entry).
  Future<String?> setOpening(String channel, double amount, String asOn, {String note = ''}) async {
    if (DateTime.tryParse(asOn) == null) return 'তারিখ ঠিক নয় (yyyy-MM-dd)';
    final db = await _db;
    await db.transaction((txn) async {
      // The desktop triggers (kme_aob_insert/kme_aob_delete) maintain the
      // balance-event history. Writing another event here would count the
      // opening balance twice as soon as those triggers are installed.
      await txn.delete('account_opening_balances', where: 'channel=?', whereArgs: [channel]);
      await txn.insert('account_opening_balances', {
        'channel': channel,
        'amount': amount,
        'as_on': asOn,
        'note': note,
        'updated_at': DateTime.now().toIso8601String(),
      });
    });
    return null;
  }

  Future<Map<String, Map<String, Object?>>> openingRows() async {
    final db = await _db;
    final rows = await db.query('account_opening_balances');
    return {for (final r in rows) '${r['channel']}': r};
  }

  // ------------------------ Cash count (over / short) ------------------------

  static const cashDenoms = [1000, 500, 100, 50, 20, 10, 5, 2, 1];

  /// Cash that should be in the drawer for [day]: that day's cash in - out, plus the configured cash float.
  Future<double> cashExpected(String day) async {
    final rows = await movements(day, day);
    var net = 0.0;
    for (final r in rows) {
      if (r.channel == 'Cash') net += r.inflow - r.outflow;
    }
    var floatAmt = 0.0;
    try {
      final db = await _db;
      final m = await db.query('meta', where: 'key=?', whereArgs: ['kme_vat_profile_v1'], limit: 1);
      if (m.isNotEmpty) floatAmt = _d((jsonDecode('${m.first['value']}') as Map)['cash_float']);
    } catch (_) {}
    return double.parse((net + floatAmt).toStringAsFixed(2));
  }

  /// Opens a cash count. Returns the new id.
  Future<int> cashCountOpen({String user = 'mobile', required String day, String shift = 'Day', double opening = 0}) async {
    final db = await _db;
    final exp = await cashExpected(day);
    return db.insert('kme_cash_counts', {
      'cdate': day,
      'shift': shift,
      'username': user,
      'opening': double.parse(opening.toStringAsFixed(2)),
      'expected': exp,
      'over_short': 0,
      'status': 'OPEN',
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  /// [denoms] = {value: qty}. Returns a message; ok=false on error.
  Future<({bool ok, String msg})> cashCountClose(int id, Map<int, int> denoms, {String notes = ''}) async {
    final db = await _db;
    final rows = await db.query('kme_cash_counts', where: 'id=?', whereArgs: [id]);
    if (rows.isEmpty) return (ok: false, msg: 'Cash count not found.');
    if ('${rows.first['status']}' != 'OPEN') return (ok: false, msg: 'This cash count is already closed/posted.');
    var total = 0.0;
    final lines = <List<num>>[];
    denoms.forEach((v, q) {
      if (q <= 0 || v <= 0) return;
      final val = double.parse((v * q).toStringAsFixed(2));
      total = double.parse((total + val).toStringAsFixed(2));
      lines.add([v, q, val]);
    });
    final exp = double.parse(_d(rows.first['expected']).toStringAsFixed(2));
    final os = double.parse((total - exp).toStringAsFixed(2));
    await db.transaction((txn) async {
      await txn.update(
          'kme_cash_counts',
          {'counted': total, 'over_short': os, 'status': 'CLOSED', 'closed_at': DateTime.now().toIso8601String(), 'notes': notes},
          where: 'id=?',
          whereArgs: [id]);
      await txn.delete('kme_cash_denoms', where: 'count_id=?', whereArgs: [id]);
      for (final l in lines) {
        await txn.insert('kme_cash_denoms', {'count_id': id, 'denom': l[0], 'qty': l[1], 'value': l[2]});
      }
      await txn.insert('audit_log', {
        'date': DateTime.now().toIso8601String(),
        'action': 'CASH_COUNT',
        'detail': '#$id ${rows.first['cdate']} counted ${total.toStringAsFixed(2)} vs expected ${exp.toStringAsFixed(2)} -> ${os.toStringAsFixed(2)}',
      });
    });
    final lbl = os > 0.004 ? 'OVER' : (os < -0.004 ? 'SHORT' : 'TICKET');
    return (ok: true, msg: 'Counted ${total.toStringAsFixed(2)} vs expected ${exp.toStringAsFixed(2)} -> $lbl ${os.abs().toStringAsFixed(2)} BDT. Settles with the period POST.');
  }

  Future<List<Map<String, Object?>>> cashCounts({int limit = 100}) async {
    final db = await _db;
    return db.query('kme_cash_counts', orderBy: 'id DESC', limit: limit);
  }
}
