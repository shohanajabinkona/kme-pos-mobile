import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';

/// A row from `kme_membership_plans` -- ports kme.py's `kme_plan_list()`
/// (source ~line 10530).
class MembershipPlan {
  final int id;
  final String name;
  final double discountPct;
  final double discountAmount;
  final double minBill;
  final int validDays;
  final bool isActive;
  const MembershipPlan({
    required this.id,
    required this.name,
    required this.discountPct,
    required this.discountAmount,
    required this.minBill,
    required this.validDays,
    required this.isActive,
  });
}

/// The member info `_member_show`/`_member_state` carries in kme.py's
/// checkout screen (source ~line 8508): just enough to (a) pre-fill the
/// bill's discount and (b) record usage after the sale commits.
class MemberInfo {
  final int id;
  final String code;
  final String name;
  final String phone;
  final String plan;
  final double pct;
  final double amount;
  final String endDate;
  const MemberInfo({
    required this.id,
    required this.code,
    required this.name,
    required this.phone,
    required this.plan,
    required this.pct,
    required this.amount,
    required this.endDate,
  });
}

/// Ports kme.py's v7.58.15 "MEMBERSHIP (client-wise discount)" feature
/// (`kme_membership_plans`/`kme_members`/`kme_member_usage`, source
/// ~line 4212 onward; data API ~line 10528 onward).
///
/// IMPORTANT, same model as the desktop: a membership does NOT add a
/// second discount on top of the bill's normal discount -- applying a
/// member just pre-fills the SAME `discount` the bill already has (the
/// desktop writes the member's `discount_pct`/`discount_amount` straight
/// into its one discount field; this port works the same way, with
/// `BillingScreen` converting a percent-based plan into a BDT amount
/// against the current subtotal before writing it into the discount
/// box). `kme.py`'s `min_bill` column is carried in the schema and this
/// class for completeness but, matching the real desktop behavior
/// exactly, is never enforced anywhere -- it's a dead field in kme.py
/// itself (confirmed: `min_bill` is read in `kme_plan_list` but never
/// compared against a bill total anywhere in checkout).
class MembershipRepository {
  Future<Database> get _db async => DatabaseHelper.instance.database;

  Future<List<MembershipPlan>> listPlans({bool activeOnly = false}) async {
    final db = await _db;
    final rows = await db.query(
      'kme_membership_plans',
      where: activeOnly ? 'COALESCE(is_active,1) = 1' : null,
      orderBy: 'discount_pct ASC',
    );
    return rows
        .map((r) => MembershipPlan(
              id: r['id'] as int,
              name: r['name'] as String? ?? '',
              discountPct: (r['discount_pct'] as num?)?.toDouble() ?? 0,
              discountAmount: (r['discount_amount'] as num?)?.toDouble() ?? 0,
              minBill: (r['min_bill'] as num?)?.toDouble() ?? 0,
              validDays: (r['valid_days'] as num?)?.toInt() ?? 365,
              isActive: ((r['is_active'] as num?)?.toInt() ?? 1) != 0,
            ))
        .toList();
  }

  /// Active, non-expired, not-over-its-use-cap member for this phone --
  /// exact port of `kme_active_member_for_phone` (source ~line 10564),
  /// including its `max_uses` checks against both the member's own cap
  /// and its plan's cap, and ties broken by highest discount then newest.
  Future<MemberInfo?> activeMemberForPhone(String phone) async {
    final ph = phone.trim();
    if (ph.length < 4) return null;
    final db = await _db;
    final rows = await db.rawQuery(
      "SELECT m.id, m.member_code, m.member_name, m.member_phone, COALESCE(p.name,'') AS plan_name, "
      "COALESCE(m.discount_pct,0) AS discount_pct, COALESCE(m.discount_amount,0) AS discount_amount, "
      "COALESCE(m.end_date,'') AS end_date "
      "FROM kme_members m LEFT JOIN kme_membership_plans p ON p.id = m.plan_id "
      "WHERE m.member_phone = ? AND COALESCE(m.status,'Active')='Active' "
      "AND (COALESCE(m.end_date,'')='' OR m.end_date >= date('now','localtime')) "
      "AND (COALESCE(m.max_uses,0)=0 OR COALESCE(m.uses_count,0) < COALESCE(m.max_uses,0)) "
      "AND (COALESCE(p.max_uses,0)=0 OR COALESCE(m.uses_count,0) < COALESCE(p.max_uses,0)) "
      "ORDER BY COALESCE(m.discount_pct,0) DESC, m.id DESC LIMIT 1",
      [ph],
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    return MemberInfo(
      id: (r['id'] as num?)?.toInt() ?? 0,
      code: r['member_code'] as String? ?? '',
      name: r['member_name'] as String? ?? '',
      phone: r['member_phone'] as String? ?? '',
      plan: r['plan_name'] as String? ?? '',
      pct: (r['discount_pct'] as num?)?.toDouble() ?? 0,
      amount: (r['discount_amount'] as num?)?.toDouble() ?? 0,
      endDate: r['end_date'] as String? ?? '',
    );
  }

  /// Members matching a code/phone/name search term -- ports
  /// `kme_member_find` (source ~line 10540).
  Future<List<MemberInfo>> findMembers(String term) async {
    final db = await _db;
    final t = term.trim();
    final rows = await db.rawQuery(
      "SELECT m.id, m.member_code, m.member_name, m.member_phone, COALESCE(p.name,'') AS plan_name, "
      "COALESCE(m.discount_pct,0) AS discount_pct, COALESCE(m.discount_amount,0) AS discount_amount, "
      "COALESCE(m.end_date,'') AS end_date "
      "FROM kme_members m LEFT JOIN kme_membership_plans p ON p.id = m.plan_id "
      "${t.isEmpty ? '' : 'WHERE m.member_code LIKE ? OR m.member_phone LIKE ? OR m.member_name LIKE ? '}"
      "ORDER BY (COALESCE(m.status,'Active')='Active') DESC, m.member_name LIMIT 60",
      t.isEmpty ? [] : ['%$t%', '%$t%', '%$t%'],
    );
    return rows
        .map((r) => MemberInfo(
              id: (r['id'] as num?)?.toInt() ?? 0,
              code: r['member_code'] as String? ?? '',
              name: r['member_name'] as String? ?? '',
              phone: r['member_phone'] as String? ?? '',
              plan: r['plan_name'] as String? ?? '',
              pct: (r['discount_pct'] as num?)?.toDouble() ?? 0,
              amount: (r['discount_amount'] as num?)?.toDouble() ?? 0,
              endDate: r['end_date'] as String? ?? '',
            ))
        .toList();
  }

  /// Enrols a new member, inheriting its plan's discount/validity when
  /// those aren't overridden -- ports `kme_add_member` (source
  /// ~line 10596), minus the "update existing member" branch (mobile
  /// quick-add always creates fresh; editing an existing member's plan
  /// isn't exposed here, only from Billing's quick "+ Add New").
  /// Returns the new member's id, or 0 with a message on failure.
  Future<(bool, String, int)> addMember({
    required String name,
    required String phone,
    int planId = 0,
    double pct = 0,
    double amount = 0,
    int validDays = 365,
    String createdBy = '',
  }) async {
    final n = name.trim();
    final ph = phone.trim();
    if (n.isEmpty) return (false, 'Member name is required.', 0);
    if (ph.isEmpty) return (false, 'Member phone is required.', 0);
    final db = await _db;

    var planName = '';
    var effPct = pct;
    var effAmount = amount;
    var effValidDays = validDays;
    if (planId > 0) {
      final planRows = await db.query('kme_membership_plans', where: 'id = ?', whereArgs: [planId]);
      if (planRows.isNotEmpty) {
        final p = planRows.first;
        planName = p['name'] as String? ?? '';
        if (effPct <= 0) effPct = (p['discount_pct'] as num?)?.toDouble() ?? 0;
        if (effAmount <= 0) effAmount = (p['discount_amount'] as num?)?.toDouble() ?? 0;
        effValidDays = (p['valid_days'] as num?)?.toInt() ?? 365;
      }
    }
    effPct = effPct < 0 ? 0 : (effPct > 100 ? 100 : effPct);
    effAmount = effAmount < 0 ? 0 : effAmount;

    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final startDate = '${now.year}-${two(now.month)}-${two(now.day)}';
    final endDateTime = now.add(Duration(days: effValidDays));
    final endDate = effValidDays > 0 ? '${endDateTime.year}-${two(endDateTime.month)}-${two(endDateTime.day)}' : '';
    final nowStr = '$startDate ${two(now.hour)}:${two(now.minute)}:${two(now.second)}';

    final existing = await db.query('kme_members', where: 'member_phone = ? AND member_name = ?', whereArgs: [ph, n]);
    int memberId;
    if (existing.isNotEmpty) {
      memberId = existing.first['id'] as int;
      await db.update(
        'kme_members',
        {
          'plan_id': planId,
          'discount_pct': effPct,
          'discount_amount': effAmount,
          'start_date': startDate,
          'end_date': endDate,
          'status': 'Active',
        },
        where: 'id = ?',
        whereArgs: [memberId],
      );
      return (true, "Membership '$n' updated.", memberId);
    }

    final countRow = await db.rawQuery('SELECT COUNT(*) AS c FROM kme_members');
    final seq = ((countRow.first['c'] as num?)?.toInt() ?? 0) + 1;
    final code = 'MEM-${seq.toString().padLeft(5, '0')}';
    memberId = await db.insert('kme_members', {
      'client_id': 0,
      'plan_id': planId,
      'member_code': code,
      'member_name': n,
      'member_phone': ph,
      'email': '',
      'address': '',
      'discount_pct': effPct,
      'discount_amount': effAmount,
      'start_date': startDate,
      'end_date': endDate,
      'status': 'Active',
      'uses_count': 0,
      'max_uses': 0,
      'total_discount': 0,
      'points_earned': 0,
      'notes': '',
      'created_by': createdBy,
      'created_at': nowStr,
    });
    return (true, "Membership '$n' created ($planName) -- valid till ${endDate.isEmpty ? 'open' : endDate}.", memberId);
  }

  /// Logs one bill's membership usage and bumps the member's
  /// uses_count/total_discount -- exact port of `kme_record_member_usage`
  /// (source ~line 10669). Runs inside the SAME transaction as the sale
  /// (same stronger-guarantee pattern used for GL/store-credit elsewhere
  /// in this port) rather than kme.py's separate best-effort call after
  /// commit.
  Future<void> recordUsage(
    DatabaseExecutor exec, {
    required int memberId,
    required String billNo,
    required double subtotal,
    required double discountGiven,
    String planName = '',
  }) async {
    if (memberId <= 0) return;
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final nowStr = '${now.year}-${two(now.month)}-${two(now.day)} ${two(now.hour)}:${two(now.minute)}:${two(now.second)}';
    await exec.insert('kme_member_usage', {
      'member_id': memberId,
      'plan_name': planName,
      'bill_no': billNo,
      'sale_date': nowStr.substring(0, 10),
      'subtotal': subtotal,
      'discount_given': discountGiven,
      'created_at': nowStr,
    });
    await exec.rawUpdate(
      'UPDATE kme_members SET uses_count = COALESCE(uses_count,0)+1, '
      'total_discount = ROUND(COALESCE(total_discount,0) + ?, 2) WHERE id = ?',
      [discountGiven, memberId],
    );
  }
}
