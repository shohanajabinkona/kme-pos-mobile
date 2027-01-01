import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';

/// The shop-wide VAT/AIT election stored by desktop kme.py under
/// `meta.key='kme_vat_profile_v1'`. This is deliberately separate from the
/// effective-dated `kme_vat_rates` reference table used by VatRepository.
///
/// All fields in KME_VAT_PROFILE_DEFAULT are retained, including fields used
/// by other desktop modules. That matters when a database is moved between
/// desktop and mobile: saving an unrelated setting must not silently discard
/// the shop's input-credit, turnover-tax, FX, or section-163 elections.
class VatProfile {
  final String binNo;
  final String tinNo;
  final String vatElection; // TRADER75 | STANDARD15 | NONE | TURNOVER4
  final double outputRatePct;
  final bool claimInputCredit;
  final bool aitEnabled;
  final double aitPct;
  final bool turnoverTaxEnabled;
  final double turnoverPct;
  final bool s163Enabled;
  final bool fxRevalEnabled;
  final double cashFloat;
  final String periodType;
  final bool autoPostGl;

  const VatProfile({
    this.binNo = '',
    this.tinNo = '',
    this.vatElection = 'TRADER75',
    this.outputRatePct = 7.5,
    this.claimInputCredit = false,
    this.aitEnabled = true,
    this.aitPct = 0.20,
    this.turnoverTaxEnabled = false,
    this.turnoverPct = 4.0,
    this.s163Enabled = true,
    this.fxRevalEnabled = true,
    this.cashFloat = 0.0,
    this.periodType = 'MONTH',
    this.autoPostGl = true,
  });

  static bool _bool(Object? value, bool fallback) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) return value.toLowerCase() == 'true' || value == '1';
    return fallback;
  }

  static double _double(Object? value, double fallback) =>
      value is num ? value.toDouble() : (double.tryParse('${value ?? ''}') ?? fallback);

  factory VatProfile.fromJson(Map<String, dynamic> j) => VatProfile(
        binNo: (j['bin_no'] as String?) ?? '',
        tinNo: (j['tin_no'] as String?) ?? '',
        vatElection: (j['vat_election'] as String?) ?? 'TRADER75',
        outputRatePct: _double(j['output_rate_pct'], 7.5),
        claimInputCredit: _bool(j['claim_input_credit'], false),
        aitEnabled: _bool(j['ait_enabled'], true),
        aitPct: _double(j['ait_pct'], 0.20),
        turnoverTaxEnabled: _bool(j['turnover_tax_enabled'], false),
        turnoverPct: _double(j['turnover_pct'], 4.0),
        s163Enabled: _bool(j['s163_enabled'], true),
        fxRevalEnabled: _bool(j['fx_reval_enabled'], true),
        cashFloat: _double(j['cash_float'], 0),
        periodType: (j['period_type'] as String?) ?? 'MONTH',
        autoPostGl: _bool(j['auto_post_gl'], true),
      );

  Map<String, dynamic> toJson() => {
        'bin_no': binNo,
        'tin_no': tinNo,
        'vat_election': vatElection,
        'output_rate_pct': outputRatePct,
        'claim_input_credit': claimInputCredit,
        'ait_enabled': aitEnabled,
        'ait_pct': aitPct,
        'turnover_tax_enabled': turnoverTaxEnabled,
        'turnover_pct': turnoverPct,
        's163_enabled': s163Enabled,
        'fx_reval_enabled': fxRevalEnabled,
        'cash_float': cashFloat,
        'period_type': periodType,
        'auto_post_gl': autoPostGl,
      };

  VatProfile copyWith({
    String? binNo,
    String? tinNo,
    String? vatElection,
    double? outputRatePct,
    bool? claimInputCredit,
    bool? aitEnabled,
    double? aitPct,
    bool? turnoverTaxEnabled,
    double? turnoverPct,
    bool? s163Enabled,
    bool? fxRevalEnabled,
    double? cashFloat,
    String? periodType,
    bool? autoPostGl,
  }) =>
      VatProfile(
        binNo: binNo ?? this.binNo,
        tinNo: tinNo ?? this.tinNo,
        vatElection: vatElection ?? this.vatElection,
        outputRatePct: outputRatePct ?? this.outputRatePct,
        claimInputCredit: claimInputCredit ?? this.claimInputCredit,
        aitEnabled: aitEnabled ?? this.aitEnabled,
        aitPct: aitPct ?? this.aitPct,
        turnoverTaxEnabled: turnoverTaxEnabled ?? this.turnoverTaxEnabled,
        turnoverPct: turnoverPct ?? this.turnoverPct,
        s163Enabled: s163Enabled ?? this.s163Enabled,
        fxRevalEnabled: fxRevalEnabled ?? this.fxRevalEnabled,
        cashFloat: cashFloat ?? this.cashFloat,
        periodType: periodType ?? this.periodType,
        autoPostGl: autoPostGl ?? this.autoPostGl,
      );
}

/// Bill-time VAT mode constants -- mirrors the values written by desktop
/// finalize_sale (NONE, VAT, and the per-bill EXEMPT override).
class VatMode {
  static const none = 'NONE';
  static const vat = 'VAT';
  static const exempt = 'EXEMPT';
}

class VatProfileRepository {
  static const _key = 'kme_vat_profile_v1';
  static const _inputRateKey = 'input_vat_rate';
  Future<Database> get _db async => DatabaseHelper.instance.database;

  Future<VatProfile> load() async {
    final db = await _db;
    final rows = await db.query('meta', where: 'key = ?', whereArgs: [_key], limit: 1);
    if (rows.isEmpty) return const VatProfile();
    try {
      final j = jsonDecode(rows.first['value'] as String) as Map<String, dynamic>;
      return VatProfile.fromJson(j);
    } catch (_) {
      return const VatProfile();
    }
  }

  /// Saves the complete profile and the derived input-VAT rate in one
  /// transaction. kme_iv_grn/kme_iv_exp_* read input_vat_rate from meta, so
  /// changing the election takes effect for subsequently entered documents.
  Future<void> save(VatProfile p) async {
    final db = await _db;
    final rate = await _inputRate(p);
    await db.transaction((txn) async {
      await txn.insert(
        'meta',
        {'key': _key, 'value': jsonEncode(p.toJson())},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.insert(
        'meta',
        {'key': _inputRateKey, 'value': rate.toString()},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  Future<double> _inputRate(VatProfile p) async {
    if (!p.claimInputCredit || p.vatElection == 'NONE' || p.vatElection == 'TURNOVER4') {
      return 0;
    }
    final db = await _db;
    final today = DateTime.now();
    final day = '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
    final rows = await db.rawQuery(
      "SELECT rate_pct FROM kme_vat_rates "
      "WHERE category='Imports (CIF stage)' AND COALESCE(kind,'VAT')='VAT' AND COALESCE(is_active,1)=1 "
      'AND COALESCE(effective_from,\'\')<=? AND (COALESCE(effective_to,\'\')=\'\' OR COALESCE(effective_to,\'\')>=?) '
      'ORDER BY effective_from DESC LIMIT 1',
      [day, day],
    );
    var rate = rows.isNotEmpty ? (rows.first['rate_pct'] as num?)?.toDouble() ?? 0.0 : 0.0;
    if (rows.isEmpty) {
      // kme_vat_rate falls back to the latest active row even when it is
      // effective in the future; kme_input_rate then uses 15 for a zero rate.
      final fallback = await db.rawQuery(
        "SELECT rate_pct FROM kme_vat_rates "
        "WHERE category='Imports (CIF stage)' AND COALESCE(kind,'VAT')='VAT' AND COALESCE(is_active,1)=1 "
        'ORDER BY effective_from DESC LIMIT 1',
      );
      if (fallback.isNotEmpty) rate = (fallback.first['rate_pct'] as num?)?.toDouble() ?? 0.0;
    }
    return rate == 0 ? 15.0 : rate;
  }

  /// Decides this bill's (vat_mode, rate_pct) from the shop's standing
  /// election plus the checkout-time "no VAT on this bill" override.
  static (String mode, double ratePct) resolveBillMode(VatProfile p, {required bool applyVat}) {
    String mode;
    double rate = p.outputRatePct;
    if (p.vatElection == 'NONE' || p.vatElection == 'TURNOVER4') {
      mode = VatMode.none;
      rate = 0;
    } else {
      mode = VatMode.vat;
    }
    if (!applyVat) {
      mode = VatMode.exempt;
      rate = 0;
    }
    return (mode, rate);
  }

  /// NBR Rule 40(1)(g): the displayed bill total is VAT-inclusive.
  static (double base, double vat) billTaxSplit(double gross, double ratePct, String mode) {
    final g = gross < 0 ? 0.0 : gross;
    final r = ratePct < 0 ? 0.0 : ratePct;
    if (mode == VatMode.none || r <= 0 || g <= 0) {
      return (_round2(g), 0);
    }
    final base = _round2(g / (1 + r / 100));
    return (base, _round2(g - base));
  }

  /// Advance Income Tax on the pre-tax base, never on an exempt bill.
  static double aitAmount(double baseNet, VatProfile p) {
    if (!p.aitEnabled) return 0;
    final b = baseNet < 0 ? 0.0 : baseNet;
    return _round2(b * p.aitPct / 100);
  }

  static double _round2(double v) => (v * 100).round() / 100;
}
