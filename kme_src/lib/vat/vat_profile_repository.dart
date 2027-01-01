import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';

/// Shop-wide VAT/AIT election -- ported from kme.py's `kme_vat_profile()`
/// / `KME_VAT_PROFILE_DEFAULT` (source ~line 10918). This is a DIFFERENT
/// mechanism from the `kme_vat_rates` reference table already ported in
/// Phase C2's vat_repository.dart (that one is the BD 2026-27 category
/// rate sheet used for "Payments to NBR"; this one is the shop's own
/// standing election that determines how VAT/AIT get calculated on every
/// SALE bill in real time). Stored the SAME way the desktop does: one
/// JSON blob under `meta.key='kme_vat_profile_v1'` -- `meta` is
/// kme_get_setting/kme_set_setting's own backing table (`INSERT OR
/// REPLACE INTO meta (key,value)`), so a phone's VAT election setting
/// stays compatible with a desktop DB if the two are ever merged.
///
/// Only the fields Billing's VAT-on-bill calculation actually needs are
/// modeled (vat_election, output_rate_pct, ait_enabled, ait_pct,
/// auto_post_gl) -- the desktop profile has several more fields
/// (bin_no, tin_no, turnover_pct, s163_enabled, fx_reval_enabled,
/// cash_float, period_type) that feed OTHER desktop screens (turnover-tax
/// reporting, FX revaluation) not yet ported to mobile; this is an
/// explicit, documented scope limit, not an oversight.
class VatProfile {
  final String vatElection; // TRADER75 | STANDARD15 | NONE | TURNOVER4
  final double outputRatePct;
  final bool aitEnabled;
  final double aitPct;
  final bool autoPostGl;

  const VatProfile({
    this.vatElection = 'TRADER75',
    this.outputRatePct = 7.5,
    this.aitEnabled = true,
    this.aitPct = 0.20,
    this.autoPostGl = true,
  });

  factory VatProfile.fromJson(Map<String, dynamic> j) => VatProfile(
        vatElection: (j['vat_election'] as String?) ?? 'TRADER75',
        outputRatePct: ((j['output_rate_pct'] as num?) ?? 7.5).toDouble(),
        aitEnabled: (j['ait_enabled'] as bool?) ?? true,
        aitPct: ((j['ait_pct'] as num?) ?? 0.20).toDouble(),
        autoPostGl: (j['auto_post_gl'] as bool?) ?? true,
      );

  Map<String, dynamic> toJson() => {
        'vat_election': vatElection,
        'output_rate_pct': outputRatePct,
        'ait_enabled': aitEnabled,
        'ait_pct': aitPct,
        'auto_post_gl': autoPostGl,
      };

  VatProfile copyWith({
    String? vatElection,
    double? outputRatePct,
    bool? aitEnabled,
    double? aitPct,
    bool? autoPostGl,
  }) =>
      VatProfile(
        vatElection: vatElection ?? this.vatElection,
        outputRatePct: outputRatePct ?? this.outputRatePct,
        aitEnabled: aitEnabled ?? this.aitEnabled,
        aitPct: aitPct ?? this.aitPct,
        autoPostGl: autoPostGl ?? this.autoPostGl,
      );
}

/// Bill-time VAT mode constants -- mirrors kme.py's `vat_mode` column
/// values written by finalize_sale (source ~line 9354-9367).
class VatMode {
  static const none = 'NONE';
  static const vat = 'VAT';
  static const exempt = 'EXEMPT'; // checkout chose "VAT/TAX ছাড়া" for this one bill
}

class VatProfileRepository {
  static const _key = 'kme_vat_profile_v1';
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

  Future<void> save(VatProfile p) async {
    final db = await _db;
    await db.insert(
      'meta',
      {'key': _key, 'value': jsonEncode(p.toJson())},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Decides this bill's (vat_mode, rate_pct) from the shop's standing
  /// election plus the checkout-time "no VAT on this bill" override --
  /// exact mirror of finalize_sale's `_el`/`_vr`/`_vm` logic (kme.py
  /// source ~line 9352-9359).
  static (String mode, double ratePct) resolveBillMode(VatProfile p, {required bool applyVat}) {
    String mode;
    double rate = p.outputRatePct;
    if (p.vatElection == 'NONE' || p.vatElection == 'TURNOVER4') {
      mode = VatMode.none;
      rate = 0.0;
    } else {
      mode = VatMode.vat;
    }
    if (!applyVat) {
      mode = VatMode.exempt;
      rate = 0.0;
    }
    return (mode, rate);
  }

  /// Ports kme.py's `kme_bill_tax_split` verbatim (source ~line 10975):
  /// NBR Rule 40(1)(g) treats the bill total as VAT-INCLUSIVE, so the
  /// pre-tax base is `gross / (1 + r/100)` and VAT is the remainder --
  /// never `gross * r/100`, which would double-count the tax already
  /// folded into the shown price.
  static (double base, double vat) billTaxSplit(double gross, double ratePct, String mode) {
    final g = gross < 0 ? 0.0 : gross;
    final r = ratePct < 0 ? 0.0 : ratePct;
    if (mode == VatMode.none || r <= 0 || g <= 0) {
      return (_round2(g), 0.0);
    }
    final base = _round2(g / (1.0 + r / 100.0));
    return (base, _round2(g - base));
  }

  /// Ports kme.py's `kme_ait_amount` (source ~line 10987): Advance Income
  /// Tax on the pre-tax base, only when the profile has it enabled --
  /// never charged on an EXEMPT bill (caller passes ait=0 in that case,
  /// same as finalize_sale's `_ait = 0.0 if _vm == "EXEMPT" else ...`).
  static double aitAmount(double baseNet, VatProfile p) {
    if (!p.aitEnabled) return 0.0;
    final b = baseNet < 0 ? 0.0 : baseNet;
    return _round2(b * p.aitPct / 100.0);
  }

  static double _round2(double v) => (v * 100).round() / 100;
}
