import 'package:sqflite/sqflite.dart';

import '../accounts/accounts_repository.dart';
import '../db/database_helper.dart';

class GlAccount {
  final String code;
  final String name;
  final String aclass; // ASSET/LIABILITY/EQUITY/REVENUE/EXPENSE
  final String normal; // DR or CR

  const GlAccount({required this.code, required this.name, required this.aclass, required this.normal});

  factory GlAccount.fromRow(Map<String, Object?> row) => GlAccount(
        code: row['code'] as String,
        name: row['name'] as String,
        aclass: row['aclass'] as String,
        normal: (row['normal'] as String?) ?? 'DR',
      );
}

class GlLineInput {
  final String accountCode;
  final double debit;
  final double credit;
  final String memo;
  const GlLineInput({required this.accountCode, this.debit = 0, this.credit = 0, this.memo = ''});
}

class GlPostResult {
  final bool ok;
  final int journalId;
  final String message;
  const GlPostResult({required this.ok, required this.journalId, required this.message});
}

class TrialBalanceRow {
  final String code;
  final String name;
  final String aclass;
  final double debit;
  final double credit;
  const TrialBalanceRow({required this.code, required this.name, required this.aclass, required this.debit, required this.credit});
}

class JournalRow {
  final int id;
  final String jdate;
  final String srcType;
  final String srcNo;
  final String description;
  final double amount;
  final String status;

  const JournalRow({
    required this.id,
    required this.jdate,
    required this.srcType,
    required this.srcNo,
    required this.description,
    required this.amount,
    required this.status,
  });

  factory JournalRow.fromRow(Map<String, Object?> row) => JournalRow(
        id: row['id'] as int,
        jdate: (row['jdate'] as String?) ?? '',
        srcType: (row['src_type'] as String?) ?? '',
        srcNo: (row['src_no'] as String?) ?? '',
        description: (row['description'] as String?) ?? '',
        amount: ((row['amount'] as num?) ?? 0).toDouble(),
        status: (row['status'] as String?) ?? '',
      );
}

/// Ports kme.py's GL engine (`kme_gl_post`/`kme_gl_balance`/`kme_gl_trial`,
/// source ~line 10796) -- a thin, additive double-entry layer that reads
/// the existing money tables but is itself only written to by explicit
/// journal posts. kme.py's own comment on this part of the file says it
/// best: "Money-core rule unchanged: sales/expenses/due behaviour is
/// untouched; the GL below is an additive accounting layer."
///
/// SCOPE NOTE: this ports the posting engine and reporting (trial
/// balance, journal list) with the *exact* same balance/unknown-account
/// validation as kme_gl_post -- an unbalanced or empty journal is
/// refused, never half-booked, exactly like the desktop. Journal entries
/// can still be posted manually via this module's "New Journal Entry"
/// screen (unchanged), AND -- as of the "finish deferred work" pass --
/// Billing and GRN now auto-post their own journals too (see
/// SaleRepository.checkout / GrnRepository.save), mirroring kme.py's
/// `kme_post_sale_gl`/`kme_post_grn_gl` account mapping (COGS vs
/// Inventory vs AR vs VAT) exactly, gated the same way by the VAT
/// profile's `auto_post_gl` flag. Still NOT auto-posted: Expenses --
/// kme.py's `kme_post_expense_gl` has no mobile counterpart because
/// there is no Expenses module on mobile yet at all (a real, separate
/// gap noted in the Phase C2 handover, not something this pass papers
/// over).
class GlRepository {
  Future<Database> get _db async => DatabaseHelper.instance.database;

  Future<List<GlAccount>> accounts({bool activeOnly = true}) async {
    final db = await _db;
    final rows = await db.query(
      'kme_gl_accounts',
      where: activeOnly ? 'COALESCE(is_active,1) = 1' : null,
      orderBy: 'aclass, code',
    );
    return rows.map(GlAccount.fromRow).toList();
  }

  /// Exact port of kme_gl_post: rounds to 2dp, drops near-zero lines,
  /// refuses an empty posting, refuses an unbalanced posting (tolerance
  /// 0.009 same as source), refuses any unknown account code -- all
  /// inside one transaction, so a journal is never half-written.
  Future<GlPostResult> post({
    required String jdate,
    String period = '',
    required String srcType,
    String srcNo = '',
    required String description,
    required List<GlLineInput> lines,
    String createdBy = '',
    String note = '',
  }) async {
    final db = await _db;
    late GlPostResult result;
    await db.transaction((txn) async {
      result = await postWithExecutor(
        txn,
        jdate: jdate,
        period: period,
        srcType: srcType,
        srcNo: srcNo,
        description: description,
        lines: lines,
        createdBy: createdBy,
        note: note,
      );
    });
    return result;
  }

  /// Same validation and writes as [post], but against a caller-supplied
  /// [DatabaseExecutor] (typically another repository's own open
  /// `Transaction`) instead of opening a new top-level transaction --
  /// sqflite doesn't support nesting `db.transaction()` calls, and
  /// auto-posting needs to run from inside Sale/GRN's own transaction so
  /// a journal either commits together with its source document or not
  /// at all. [post] itself is just this called with a fresh transaction.
  Future<GlPostResult> postWithExecutor(
    DatabaseExecutor exec, {
    required String jdate,
    String period = '',
    required String srcType,
    String srcNo = '',
    required String description,
    required List<GlLineInput> lines,
    String createdBy = '',
    String note = '',
  }) async {
    final cleaned = lines
        .map((l) => GlLineInput(
              accountCode: l.accountCode,
              debit: double.parse((l.debit < 0 ? 0 : l.debit).toStringAsFixed(2)),
              credit: double.parse((l.credit < 0 ? 0 : l.credit).toStringAsFixed(2)),
              memo: l.memo,
            ))
        .where((l) => l.debit.abs() > 0.004 || l.credit.abs() > 0.004)
        .toList();

    if (cleaned.isEmpty) {
      return const GlPostResult(ok: false, journalId: 0, message: 'No journal lines to post.');
    }
    final totalDebit = double.parse(cleaned.fold<double>(0, (s, l) => s + l.debit).toStringAsFixed(2));
    final totalCredit = double.parse(cleaned.fold<double>(0, (s, l) => s + l.credit).toStringAsFixed(2));
    if ((totalDebit - totalCredit).abs() > 0.009) {
      return GlPostResult(
        ok: false,
        journalId: 0,
        message: 'Journal not balanced: debit ${totalDebit.toStringAsFixed(2)} != credit ${totalCredit.toStringAsFixed(2)}',
      );
    }

    final codes = cleaned.map((l) => l.accountCode).toSet();
    final known = await exec.query('kme_gl_accounts', where: 'code IN (${List.filled(codes.length, '?').join(',')})', whereArgs: codes.toList());
    final knownCodes = known.map((r) => r['code'] as String).toSet();
    final bad = codes.difference(knownCodes);
    if (bad.isNotEmpty) {
      return GlPostResult(ok: false, journalId: 0, message: 'Unknown GL account(s): ${(bad.toList()..sort()).join(', ')}');
    }

    final now = DateTime.now();
    final nowStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';

    final journalId = await exec.insert('kme_gl_journal', {
      'jdate': jdate,
      'period': period,
      'src_type': srcType,
      'src_no': srcNo,
      'description': description,
      'amount': totalDebit,
      'status': 'POSTED',
      'created_at': nowStr,
      'created_by': createdBy,
      'posted_at': nowStr,
      'posted_by': createdBy,
      'note': note,
      'locked': 1,
    });
    for (final l in cleaned) {
      await exec.insert('kme_gl_line', {
        'journal_id': journalId,
        'account_code': l.accountCode,
        'debit': l.debit,
        'credit': l.credit,
        'memo': l.memo,
      });
    }

    return GlPostResult(
      ok: true,
      journalId: journalId,
      message: 'Journal #$journalId posted: debit/credit ${totalDebit.toStringAsFixed(2)} across ${cleaned.length} line(s).',
    );
  }

  /// Maps a free-text payment method to its GL control account -- exact
  /// port of kme.py's `kme_pay_acct` (source ~line 11010): cash-like
  /// strings go to 1110 (Cash in Hand), everything else (bKash, Nagad,
  /// Rocket, Card, Bank, Cheque, ...) goes to 1120 (Bank / MFS Channels).
  static String payAcct(String method) {
    final raw = method.trim().toLowerCase();
    if (raw == 'cash' || raw == 'notes' || raw == 'counter' || raw.isEmpty ||
        raw == 'cod' || raw == 'cash on delivery') {
      return '1110';
    }
    // kme_pay_acct normalizes free-text cash labels before choosing the
    // control account; an unrecognized label follows the same Cash fallback.
    // The explicit bank guard preserves desktop's Bank/other-channel rule.
    return normalizeChannel(raw) == 'Cash' && !raw.contains('bank') ? '1110' : '1120';
  }

  /// Net DR-CR balance for one account over an optional date range --
  /// same query shape as kme_gl_balance (POSTED/REVERSED journals only).
  Future<double> balance(String accountCode, {String? from, String? to}) async {
    final db = await _db;
    final where = StringBuffer("l.account_code = ? AND j.status IN ('POSTED','REVERSED')");
    final args = <Object?>[accountCode];
    if (from != null && from.isNotEmpty) {
      where.write(' AND j.jdate >= ?');
      args.add(from);
    }
    if (to != null && to.isNotEmpty) {
      where.write(' AND j.jdate <= ?');
      args.add(to);
    }
    final rows = await db.rawQuery(
      'SELECT COALESCE(SUM(l.debit),0) d, COALESCE(SUM(l.credit),0) c '
      'FROM kme_gl_line l JOIN kme_gl_journal j ON j.id = l.journal_id WHERE $where',
      args,
    );
    final d = (rows.first['d'] as num?)?.toDouble() ?? 0;
    final c = (rows.first['c'] as num?)?.toDouble() ?? 0;
    return double.parse((d - c).toStringAsFixed(2));
  }

  /// Trial balance: every account with a non-zero net balance, split
  /// onto its debit or credit side by sign -- same shape as kme_gl_trial.
  Future<List<TrialBalanceRow>> trialBalance({String? from, String? to}) async {
    final accts = await accounts();
    final rows = <TrialBalanceRow>[];
    for (final a in accts) {
      final b = await balance(a.code, from: from, to: to);
      if (b.abs() > 0.004) {
        rows.add(TrialBalanceRow(
          code: a.code,
          name: a.name,
          aclass: a.aclass,
          debit: b > 0 ? b : 0,
          credit: b < 0 ? -b : 0,
        ));
      }
    }
    return rows;
  }

  Future<List<JournalRow>> recentJournals({int limit = 100}) async {
    final db = await _db;
    final rows = await db.query('kme_gl_journal', orderBy: 'id DESC', limit: limit);
    return rows.map(JournalRow.fromRow).toList();
  }

  Future<List<Map<String, Object?>>> linesFor(int journalId) async {
    final db = await _db;
    return db.query('kme_gl_line', where: 'journal_id = ?', whereArgs: [journalId]);
  }

  /// Reversal by contra-entry (never deletes history) -- port of kme_gl_unpost.
  /// Posts the same lines with debit and credit swapped, then marks the
  /// original REVERSED and locked. A journal already reversed is refused.
  Future<GlPostResult> unpost(int journalId, {String reason = '', String user = '', String onDate = ''}) async {
    final db = await _db;
    late GlPostResult result;
    await db.transaction((txn) async {
      final j = await txn.query('kme_gl_journal', where: 'id=?', whereArgs: [journalId]);
      if (j.isEmpty) {
        result = const GlPostResult(ok: false, journalId: 0, message: 'Journal not found.');
        return;
      }
      final row = j.first;
      if ('${row['status'] ?? 'POSTED'}' == 'REVERSED') {
        result = GlPostResult(ok: false, journalId: 0, message: 'Journal #$journalId is already reversed.');
        return;
      }
      final ls = await txn.query('kme_gl_line', where: 'journal_id=?', whereArgs: [journalId]);
      if (ls.isEmpty) {
        result = const GlPostResult(ok: false, journalId: 0, message: 'Journal has no lines.');
        return;
      }
      final rev = [
        for (final l in ls)
          GlLineInput(
            accountCode: '${l['account_code']}',
            debit: (l['credit'] as num).toDouble(),
            credit: (l['debit'] as num).toDouble(),
            memo: '${l['memo'] ?? ''} [reversal]',
          ),
      ];
      final today = DateTime.now().toIso8601String().substring(0, 10);
      final r = await postWithExecutor(
        txn,
        jdate: onDate.isNotEmpty ? onDate : ('${row['jdate'] ?? ''}'.isNotEmpty ? '${row['jdate']}' : today),
        period: '${row['period'] ?? ''}',
        srcType: 'REVERSAL',
        srcNo: '${row['src_no'] ?? ''}',
        description: 'Reversal of journal #$journalId - ${row['description'] ?? ''}',
        lines: rev,
        createdBy: user,
        note: reason.isEmpty ? 'manual reversal' : reason,
      );
      if (r.ok) {
        await txn.update('kme_gl_journal', {'status': 'REVERSED', 'locked': 1, 'reversed_from': r.journalId}, where: 'id=?', whereArgs: [journalId]);
        await txn.update('kme_gl_journal', {'reversal_of': journalId}, where: 'id=?', whereArgs: [r.journalId]);
      }
      result = r;
    });
    return result;
  }

  /// Chart of accounts with live balance (system accounts are fixed on desktop too).
  Future<List<({GlAccount account, double balance, bool active})>> chart() async {
    final db = await _db;
    final rows = await db.rawQuery(
      'SELECT a.code AS code, a.name AS name, a.aclass AS aclass, a.normal AS normal, COALESCE(a.is_active,1) AS act, '
      'COALESCE(SUM(l.debit),0) AS d, COALESCE(SUM(l.credit),0) AS c '
      'FROM kme_gl_accounts a '
      'LEFT JOIN kme_gl_line l ON l.account_code=a.code '
      "AND l.journal_id IN (SELECT id FROM kme_gl_journal WHERE status IN ('POSTED','REVERSED')) "
      'GROUP BY a.code, a.name, a.aclass, a.normal, a.is_active ORDER BY a.aclass, a.code',
    );
    return [
      for (final r in rows)
        (
          account: GlAccount(code: '${r['code']}', name: '${r['name']}', aclass: '${r['aclass']}', normal: '${r['normal'] ?? 'DR'}'),
          balance: double.parse((('${r['normal']}' == 'CR' ? -1 : 1) * ((r['d'] as num).toDouble() - (r['c'] as num).toDouble())).toStringAsFixed(2)),
          active: ((r['act'] as num?) ?? 1) != 0,
        ),
    ];
  }
}
