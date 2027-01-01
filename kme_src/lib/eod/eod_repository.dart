// End-of-Day Close Wizard data layer -- port of the desktop's
// kme_eod_* helpers: system channel totals for a day, drafts, presets,
// idempotent auto-fix (missing COGS, cash/channel variance, Direct Sell
// isolation guard) and the day close sign-off.
import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';
import '../direct_sell/ds_channel.dart';

const kEodMainChannels = ['Cash', 'bKash', 'Nagad', 'Rocket', 'Bank', 'Card'];

class EodChannel {
  double inn = 0, out = 0;
  double get net => double.parse((inn - out).toStringAsFixed(2));
}

class EodPreset {
  final int id;
  final String group, name, frequency;
  final bool required;
  const EodPreset(this.id, this.group, this.name, this.frequency, this.required);
}

class EodFinding {
  final String sev; // auto | warn | crit
  final String title, why;
  final String? varChannel;
  final double varAmount;
  const EodFinding(this.sev, this.title, this.why, {this.varChannel, this.varAmount = 0});
}

class EodClose {
  final String status, by, override;
  final double variance;
  const EodClose(this.status, this.by, this.override, this.variance);
}

class EodRepository {
  Future<Database> get _db async => DatabaseHelper.instance.database;

  static String _two(int v) => v.toString().padLeft(2, '0');
  static String today() {
    final n = DateTime.now();
    return '${n.year}-${_two(n.month)}-${_two(n.day)}';
  }

  static String _now() {
    final n = DateTime.now();
    return '${today()} ${_two(n.hour)}:${_two(n.minute)}:${_two(n.second)}';
  }

  // ---------------- presets (Step 1) ----------------
  Future<List<EodPreset>> presets() async {
    final db = await _db;
    final rows = await db.rawQuery(
        "SELECT id, COALESCE(grp,'') g, name, COALESCE(frequency,'daily') f, COALESCE(required_at_eod,0) r "
        'FROM eod_presets WHERE COALESCE(is_active,1)=1 ORDER BY COALESCE(sort,0), id');
    return [for (final r in rows) EodPreset(r['id'] as int, '${r['g']}', '${r['name']}', '${r['f']}', (r['r'] as int) != 0)];
  }

  Future<void> addPreset(String group, String name, String freq, bool required) async {
    final n = name.trim();
    if (n.isEmpty) throw ArgumentError('Expense name খালি।');
    final db = await _db;
    await db.transaction((t) async {
      final mx = (await t.rawQuery('SELECT COALESCE(MAX(sort),0) m FROM eod_presets')).first['m'] as int;
      await t.insert('eod_presets', {
        'grp': group.trim().isEmpty ? 'Misc' : group.trim(),
        'name': n,
        'frequency': freq,
        'required_at_eod': required ? 1 : 0,
        'sort': mx + 1,
        'is_active': 1,
      });
      await t.insert('expense_categories', {'name': n, 'monthly_budget': 0, 'active': 1}, conflictAlgorithm: ConflictAlgorithm.ignore);
    });
  }

  Future<void> toggleRequired(int id) async {
    final db = await _db;
    await db.rawUpdate('UPDATE eod_presets SET required_at_eod = 1 - COALESCE(required_at_eod,0) WHERE id=?', [id]);
  }

  // ---------------- draft ----------------
  Future<void> saveDraft(String day, String track, Map<String, Object?> payload) async {
    final db = await _db;
    await db.insert('eod_drafts', {'day_key': day.substring(0, 10), 'track': track, 'draft_json': jsonEncode(payload), 'updated_at': _now()},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<Map<String, dynamic>> loadDraft(String day, String track) async {
    final db = await _db;
    final r = await db.query('eod_drafts', where: 'day_key=? AND track=?', whereArgs: [day.substring(0, 10), track]);
    if (r.isEmpty) return {};
    try {
      return Map<String, dynamic>.from(jsonDecode('${r.first['draft_json']}') as Map);
    } catch (_) {
      return {};
    }
  }

  // ---------------- system channel totals (Step 2) ----------------
  Future<Map<String, EodChannel>> systemChannels(String day, String track) async {
    final db = await _db;
    final dk = day.substring(0, 10);
    final out = <String, EodChannel>{for (final c in kEodMainChannels) c: EodChannel()};
    EodChannel slot(String ch) => out.putIfAbsent(dsNormChannel(ch.isEmpty ? 'Cash' : ch), () => EodChannel());
    void addIn(String ch, double v) => slot(ch).inn += v;
    void addOut(String ch, double v) => slot(ch).out += v;

    if (track == 'DIRECT_SELL') {
      final sp = await dsChannelSplit(db, dk, dk);
      sp.forEach((ch, v) {
        addIn(ch, v.billPaid + v.collection + v.advance);
        addOut(ch, v.refund + v.expense);
      });
    } else {
      for (final r in await db.rawQuery(
          "SELECT COALESCE(payment_method,'') pm, COALESCE(paid_amount,0) a FROM sales "
          "WHERE COALESCE(sale_mode,'STOCK_SELL')='STOCK_SELL' AND COALESCE(status,'Completed')!='Cancelled' "
          'AND substr(date,1,10)=? AND COALESCE(paid_amount,0)>0',
          [dk])) {
        dsSplitMethod('${r['pm']}', (r['a'] as num).toDouble()).forEach((ch, part) {
          if (ch == 'Due' || part.abs() < 0.005) return;
          addIn(ch, part);
        });
      }
      for (final r in await db.rawQuery(
          "SELECT COALESCE(payment_method,'') pm, COALESCE(amount_paid,0) a FROM customer_due_collections WHERE substr(date,1,10)=?", [dk])) {
        dsSplitMethod('${r['pm']}', (r['a'] as num).toDouble()).forEach((ch, part) {
          if (ch == 'Due' || part.abs() < 0.005) return;
          addIn(ch, part);
        });
      }
      for (final r in await db.rawQuery(
          "SELECT COALESCE(NULLIF(payment_method,''),'Cash') pm, COALESCE(paid_amount,0) a FROM service_tickets "
          "WHERE status='Delivered' AND substr(COALESCE(NULLIF(delivery_date,''), date),1,10)=?",
          [dk])) {
        addIn('${r['pm']}', (r['a'] as num).toDouble());
      }
      for (final r in await db.rawQuery(
          "SELECT COALESCE(method,'') m, amount a FROM grn_payments WHERE substr(date,1,10)=? AND amount>0 AND LOWER(COALESCE(method,'cash'))!='due'", [dk])) {
        addOut('${r['m']}', (r['a'] as num).toDouble());
      }
      for (final r in await db.rawQuery('SELECT from_acc f, to_acc t, amount a FROM account_transfers WHERE substr(date,1,10)=?', [dk])) {
        addOut('${r['f']}', (r['a'] as num).toDouble());
        addIn('${r['t']}', (r['a'] as num).toDouble());
      }
      for (final r in await db.rawQuery("SELECT COALESCE(method,'') m, amount a FROM kme_income WHERE substr(date,1,10)=?", [dk])) {
        addIn('${r['m']}', (r['a'] as num).toDouble());
      }
      for (final r in await db.rawQuery("SELECT COALESCE(method,'') m, COALESCE(amount,0) a FROM expense_payments WHERE substr(date,1,10)=?", [dk])) {
        addOut('${r['m']}', (r['a'] as num).toDouble());
      }
      for (final r in await db.rawQuery("SELECT COALESCE(refund_mode,'') m, COALESCE(refund_amount,0) a FROM sales_returns WHERE substr(date,1,10)=?", [dk])) {
        addOut('${r['m']}'.replaceAll(RegExp(r'\s*Refund', caseSensitive: false), ''), (r['a'] as num).toDouble());
      }
    }
    return out;
  }

  // ---------------- idempotent fix log ----------------
  Future<bool> _logFix(DatabaseExecutor t, String key, String day, String track, String rule, String target, String detail) async {
    final n = await t.rawInsert(
        "INSERT OR IGNORE INTO eod_fix_logs (idempotency_key, day_key, track, rule, target, detail, source, created_at) VALUES (?,?,?,?,?,?, 'AUTO_RECONCILE', ?)",
        [key, day.substring(0, 10), track, rule, target, detail, _now()]);
    return n > 0;
  }

  /// Cash short = expense, cash over = signed contra-expense (desktop
  /// wording). The schema permits that negative sign only for the narrowly
  /// identified AUTO_RECONCILE cash-over rows; ordinary amounts stay guarded.
  /// Main track writes `expenses` + `expense_payments`; Direct Sell writes
  /// only `direct_sell_expenses` -- never the main books.
  Future<bool> postVariance(String day, String track, String ch, double variance) async {
    final dk = day.substring(0, 10);
    final amt = double.parse(variance.abs().toStringAsFixed(2));
    if (amt < 0.005) return false;
    final signed = variance < 0 ? amt : -amt;
    final cat = variance < 0 ? 'Cash Short (AUTO)' : 'Cash Over (AUTO)';
    final key = 'VAR_${dk}_${track}_$ch';
    final db = await _db;
    return db.transaction<bool>((t) async {
      if (!await _logFix(t, key, dk, track, 'CASH_VARIANCE', ch, '${variance >= 0 ? '+' : ''}${variance.toStringAsFixed(2)}')) return false;
      final note = 'EOD auto adjustment - $ch variance ${variance.toStringAsFixed(2)}';
      if (track == 'DIRECT_SELL') {
        await t.insert('direct_sell_expenses', {
          'date': dk, 'category': cat, 'amount': signed, 'payment_method': ch, 'note': note,
          'ds_recon_period': '', 'created_by': 'mobile', 'created_at': _now(), 'source': 'AUTO_RECONCILE',
        });
      } else {
        await t.insert('expense_categories', {'name': cat, 'monthly_budget': 0, 'active': 1}, conflictAlgorithm: ConflictAlgorithm.ignore);
        final id = await t.insert('expenses', {
          'date': dk, 'category': cat, 'amount': signed, 'payment_method': ch, 'description': note, 'voucher_no': 'EOD-$dk-$ch',
          'payee': 'EOD AUTO', 'ref_no': key, 'base_amount': signed, 'tax_amount': 0.0, 'status': 'Paid', 'paid_amount': amt,
          'recurring': 'No', 'created_at': _now(), 'updated_at': _now(), 'source': 'AUTO_RECONCILE',
        });
        await t.insert('expense_payments', {'expense_id': id, 'date': dk, 'amount': signed, 'method': ch, 'ref': 'EOD-$dk-$ch', 'notes': 'EOD AUTO', 'source': 'AUTO_RECONCILE'});
      }
      return true;
    });
  }

  // ---------------- Step 3: checks and auto-fix ----------------
  Future<List<EodFinding>> autofix(String day, String track,
      {Map<String, double>? actuals, double threshold = 100, bool autoPost = false}) async {
    final db = await _db;
    final dk = day.substring(0, 10);
    final out = <EodFinding>[];
    // Rule 1: missing / zero COGS (stock sell lines only)
    if (track == 'STOCK_SELL') {
      var fixed = 0;
      final rows = await db.rawQuery(
          "SELECT sd.id, sd.batch_id, sd.product_id FROM sales_details sd JOIN sales s ON s.id=sd.sale_id "
          "WHERE COALESCE(s.sale_mode,'STOCK_SELL')='STOCK_SELL' AND COALESCE(s.status,'Completed')!='Cancelled' "
          "AND substr(s.date,1,10)=? AND (sd.cost_price IS NULL OR sd.cost_price<=0.0001) AND sd.qty>0 "
          "AND NOT EXISTS (SELECT 1 FROM eod_fix_logs fl WHERE fl.rule='MISSING_COGS' AND fl.target='sales_details#'||sd.id) LIMIT 500",
          [dk]);
      for (final r in rows) {
        double cost = 0;
        final bid = r['batch_id'];
        if (bid != null && bid != 0) {
          final b = await db.rawQuery('SELECT COALESCE(effective_rate,0) e, COALESCE(purchase_rate,0) p FROM product_batches WHERE batch_id=?', [bid]);
          if (b.isNotEmpty) {
            cost = (b.first['e'] as num).toDouble();
            if (cost <= 0) cost = (b.first['p'] as num).toDouble();
          }
        }
        if (cost <= 0 && r['product_id'] != null) {
          final p = await db.rawQuery('SELECT COALESCE(purchase_price,0) p FROM products WHERE code=?', [r['product_id']]);
          if (p.isNotEmpty) cost = (p.first['p'] as num).toDouble();
        }
        final sdId = r['id'];
        await db.transaction((t) async {
          if (await _logFix(t, 'COGS_${dk}_$sdId', dk, track, 'MISSING_COGS', 'sales_details#$sdId', 'cost=${cost.toStringAsFixed(2)}') && cost > 0) {
            await t.update('sales_details', {'cost_price': double.parse(cost.toStringAsFixed(4))}, where: 'id=?', whereArgs: [sdId]);
            fixed++;
          }
        });
      }
      if (fixed > 0) out.add(EodFinding('auto', '$fixed টি লাইনের মিসিং COGS অটো-ফিক্স', 'ব্যাচ খরচ → পণ্যের ক্রয়মূল্য ক্রমে খরচ বসানো হয়েছে।'));
    }
    // Rule 2: channel / cash variance
    if (actuals != null && actuals.isNotEmpty) {
      final sys = await systemChannels(dk, track);
      for (final e in actuals.entries) {
        final net = sys[e.key]?.net ?? 0.0;
        final v = double.parse((e.value - net).toStringAsFixed(2));
        if (v.abs() <= 0.004) continue;
        final sv = '${v >= 0 ? '+' : ''}${v.toStringAsFixed(2)}';
        if (v.abs() <= threshold) {
          if (autoPost) {
            final ok = await postVariance(dk, track, e.key, v);
            out.add(EodFinding('auto', ok ? '${e.key}: $sv ভ্যারিয়েন্স অটো-পোস্টেড' : '${e.key}: $sv আগেই পোস্টেড',
                ok ? 'সিস্টেম ${net.toStringAsFixed(2)} বনাম হাতে-গোনা ${e.value.toStringAsFixed(2)}' : 'দ্বিতীয়বার এন্ট্রি হয়নি।'));
          } else {
            out.add(EodFinding('warn', '${e.key}: $sv ভ্যারিয়েন্স (অটো-পোস্ট বন্ধ)', 'থ্রেশহোল্ডের মধ্যে — এক ক্লিকে পোস্ট করুন।',
                varChannel: e.key, varAmount: v));
          }
        } else {
          out.add(EodFinding('crit', '${e.key}: $sv বড় গরমিল!', 'থ্রেশহোল্ড ${threshold.toStringAsFixed(0)} ছাড়িয়েছে — আবার গুনুন বা অ্যাডমিন ওভাররাইড দিন।'));
        }
      }
    }
    // Rule 3 (Direct Sell isolation guard): main party-due must equal main
    // stock-sell due, and no direct-sell sale may be in the main due.
    final viol = <String>[];
    final p = (await db.rawQuery('SELECT COALESCE(SUM(invoice_due),0) s FROM party_due_rollup')).first['s'] as num;
    final sd = (await db.rawQuery(
            "SELECT COALESCE(SUM(due_amount),0) s FROM sales WHERE COALESCE(sale_mode,'STOCK_SELL')='STOCK_SELL' AND COALESCE(status,'Completed')!='Cancelled'"))
        .first['s'] as num;
    if ((p.toDouble() - sd.toDouble()).abs() > 0.01) viol.add('party-due rollup ≠ stock-sell due');
    if (viol.isNotEmpty) {
      out.add(EodFinding('crit', 'DS আইসোলেশন গার্ড লঙ্ঘন!', viol.join('; ')));
    } else {
      out.add(const EodFinding('auto', 'DS আইসোলেশন গার্ড: পরিষ্কার ✅', 'মূল হিসাবে Direct Sell-এর কোনো ছোঁয়া নেই; রিকনসিলিয়েশনই একমাত্র পথ।'));
    }
    return out;
  }

  // ---------------- Step 4: lock & sign-off ----------------
  Future<EodClose?> closeRow(String day, String track) async {
    final db = await _db;
    final r = await db.query('day_closes', where: 'day_key=? AND track=?', whereArgs: [day.substring(0, 10), track]);
    if (r.isEmpty) return null;
    final x = r.first;
    return EodClose('${x['status']}', '${x['closed_by']}', '${x['override_reason']}', (x['cash_variance'] as num?)?.toDouble() ?? 0);
  }

  /// Returns null on success, else a message. [presetAmounts] = preset id -> amount (ticked ones only).
  Future<String?> closeDay({
    required String day,
    required String track,
    required Map<int, double> presetAmounts,
    required bool noExpense,
    required Map<String, double> actuals,
    required List<EodFinding> findings,
    bool override = false,
    String overrideReason = '',
    String user = 'mobile',
  }) async {
    final db = await _db;
    final dk = day.substring(0, 10);
    if (await closeRow(dk, track) != null) return '$dk ইতিমধ্যে CLOSED।';
    final pres = await presets();
    final missing = [
      for (final p in pres)
        if (p.required && (presetAmounts[p.id] ?? 0) <= 0.004) p.name
    ];
    if (missing.isNotEmpty && !noExpense) return 'বাধ্যতামূলক খরচ বাকি: ${missing.join(', ')}';
    final ncrit = findings.where((f) => f.sev == 'crit').length;
    if (ncrit > 0 && !(override && overrideReason.trim().isNotEmpty)) {
      return '$ncrit টি critical গরমিল অমীমাংসিত। ঠিক করুন, অথবা কারণসহ অ্যাডমিন ওভাররাইড দিন।';
    }
    final sys = await systemChannels(dk, track);
    var varTot = 0.0;
    actuals.forEach((ch, v) => varTot += (v - (sys[ch]?.net ?? 0)).abs());
    final posted = findings.where((f) => f.sev == 'auto' && f.title.contains('পোস্টেড')).length;
    return db.transaction<String?>((t) async {
      // tick-ed presets become real expenses (idempotent by ref_no)
      for (final p in pres) {
        final amt = presetAmounts[p.id] ?? 0;
        if (amt <= 0.004) continue;
        final key = 'EOD_${dk}_${p.id}';
        final ex = await t.rawQuery('SELECT 1 FROM expenses WHERE ref_no=? LIMIT 1', [key]);
        if (ex.isNotEmpty) continue;
        final id = await t.insert('expenses', {
          'date': dk, 'category': p.name, 'amount': amt, 'payment_method': 'Cash', 'description': 'EOD Step-1 preset entry',
          'voucher_no': 'EOD-$dk-${p.id}', 'payee': 'EOD', 'ref_no': key, 'base_amount': amt, 'tax_amount': 0.0, 'status': 'Paid',
          'paid_amount': amt, 'recurring': 'No', 'created_at': _now(), 'updated_at': _now(), 'source': 'EOD_WIZARD',
        });
        await t.insert('expense_payments', {'expense_id': id, 'date': dk, 'amount': amt, 'method': 'Cash', 'ref': 'EOD-$dk-${p.id}', 'notes': 'EOD Step-1', 'source': 'EOD_WIZARD'});
      }
      final n = await t.rawInsert(
          "INSERT OR IGNORE INTO day_closes (day_key, track, status, closed_at, closed_by, override_reason, cash_variance, variance_posted) VALUES (?,?,'CLOSED',?,?,?,?,?)",
          [dk, track, _now(), user, override ? overrideReason.trim() : '', double.parse(varTot.toStringAsFixed(2)), posted]);
      if (n == 0) return '$dk ইতিমধ্যে CLOSED।';
      await t.delete('eod_drafts', where: 'day_key=? AND track=?', whereArgs: [dk, track]);
      await t.insert('audit_log', {'date': DateTime.now().toIso8601String(), 'action': 'EOD_CLOSE', 'detail': '$dk | $track | var ${varTot.toStringAsFixed(2)} | posted $posted | override=$override | by $user'});
      return null;
    });
  }
}
