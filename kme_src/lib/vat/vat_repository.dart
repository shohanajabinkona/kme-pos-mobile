import 'package:sqflite/sqflite.dart';

import '../accounting/gl_repository.dart';
import '../db/database_helper.dart';

class VatRateRow {
  final String category;
  final String kind; // VAT or TAX
  final double ratePct;
  final String sroRef;
  final String notes;

  const VatRateRow({required this.category, required this.kind, required this.ratePct, required this.sroRef, required this.notes});

  factory VatRateRow.fromRow(Map<String, Object?> row) => VatRateRow(
        category: row['category'] as String,
        kind: (row['kind'] as String?) ?? 'VAT',
        ratePct: ((row['rate_pct'] as num?) ?? 0).toDouble(),
        sroRef: (row['sro_ref'] as String?) ?? '',
        notes: (row['notes'] as String?) ?? '',
      );
}

class VatPaymentRow {
  final int id;
  final String date;
  final String period;
  final double amount;
  final String method;
  final String challanNo;
  final bool voided;

  const VatPaymentRow({
    required this.id,
    required this.date,
    required this.period,
    required this.amount,
    required this.method,
    required this.challanNo,
    required this.voided,
  });

  factory VatPaymentRow.fromRow(Map<String, Object?> row) => VatPaymentRow(
        id: row['id'] as int,
        date: (row['date'] as String?) ?? '',
        period: (row['period'] as String?) ?? '',
        amount: ((row['amount'] as num?) ?? 0).toDouble(),
        method: (row['method'] as String?) ?? '',
        challanNo: (row['challan_no'] as String?) ?? '',
        voided: ((row['voided'] as int?) ?? 0) != 0,
      );
}

/// Ports the reference/record-keeping half of kme.py's VAT module
/// (`kme_vat_rate`/`kme_vat_pay`/`kme_vat_void`, source ~line 10779 and
/// ~39120). The BD 2026-27 rate table (`KME_BD_RATES_2026`) is seeded
/// verbatim into `kme_vat_rates` at DB creation (see
/// `DatabaseHelper._seedGlAndVat`) -- this repository is read-only on
/// that table (Settings-level editing, same as desktop, is out of scope
/// here) plus the payment-to-NBR ledger (`kme_vat_payments`).
///
/// SCOPE NOTE: this does NOT port `kme_vat_capture`/`kme_output_vat` --
/// the engine that calculates how much output VAT a sale actually owes
/// and auto-links it via `kme_doc_vat`. That depends on Billing
/// capturing a VAT category/rate per bill, which Phase B's simplified
/// checkout doesn't do yet (documented there as deferred). So "VAT
/// collected so far" isn't computed here; what IS real and useful now
/// is: (a) the rate reference table staff can look up at the counter,
/// and (b) recording what's actually been paid to NBR, with the exact
/// same validation kme_vat_pay applies (valid amount/method, no future
/// dates, no duplicate challan numbers) and -- going further than the
/// desktop's deferred "GL sync" event -- posting the Dr VAT Payable /
/// Cr Cash-or-Bank journal immediately via the Phase C2 GL engine, so
/// the books stay consistent without needing to replicate the pending-
/// sync queue (`kme_vat_gl_post_pending`) separately.
class VatRepository {
  final GlRepository gl;
  VatRepository({GlRepository? gl}) : gl = gl ?? GlRepository();

  Future<Database> get _db async => DatabaseHelper.instance.database;

  Future<List<VatRateRow>> rates() async {
    final db = await _db;
    final rows = await db.query('kme_vat_rates', where: 'COALESCE(is_active,1) = 1', orderBy: 'kind, rate_pct DESC');
    return rows.map(VatRateRow.fromRow).toList();
  }

  Future<List<VatPaymentRow>> payments({int limit = 100}) async {
    final db = await _db;
    final rows = await db.query('kme_vat_payments', orderBy: 'id DESC', limit: limit);
    return rows.map(VatPaymentRow.fromRow).toList();
  }

  Future<double> totalPaid() async {
    final db = await _db;
    final rows = await db.rawQuery("SELECT COALESCE(SUM(amount),0) t FROM kme_vat_payments WHERE COALESCE(voided,0)=0");
    return ((rows.first['t'] as num?) ?? 0).toDouble();
  }

  /// Returns an error message, or null on success.
  Future<String?> pay({
    required double amount,
    required String method,
    required String whenYmd,
    String period = '',
    String challanNo = '',
    String note = '',
  }) async {
    final db = await _db;
    if (amount <= 0) return 'বৈধ amount দিন।';
    final today = DateTime.now();
    final todayStr = '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
    if (whenYmd.compareTo(todayStr) > 0) return 'Payment তারিখ ভবিষ্যতের হতে পারবে না।';
    if (challanNo.isNotEmpty) {
      final clash = await db.query('kme_vat_payments', where: 'challan_no = ? AND COALESCE(voided,0) = 0', whereArgs: [challanNo]);
      if (clash.isNotEmpty) return 'এই challan number আগেই রেকর্ড করা আছে।';
    }
    final now = DateTime.now().toIso8601String();
    await db.insert('kme_vat_payments', {
      'date': whenYmd,
      'period': period,
      'amount': amount,
      'method': method,
      'challan_no': challanNo,
      'note': note,
      'created_by': 'mobile',
      'created_at': now,
    });

    // Dr VAT Payable (2110) / Cr Cash (1110) or Bank-MFS (1120) -- money
    // leaves the channel and the liability drops; this is NOT an expense,
    // matching kme.py's own comment on kme_vat_pay.
    final cashAccount = method.toLowerCase() == 'cash' ? '1110' : '1120';
    await gl.post(
      jdate: whenYmd,
      srcType: 'VAT_PAYMENT',
      srcNo: period,
      description: 'VAT payment to NBR${challanNo.isNotEmpty ? ' (challan $challanNo)' : ''}',
      lines: [
        GlLineInput(accountCode: '2110', debit: amount, memo: 'VAT settlement'),
        GlLineInput(accountCode: cashAccount, credit: amount, memo: method),
      ],
      createdBy: 'mobile',
    );
    return null;
  }

  Future<void> voidPayment(int id) async {
    final db = await _db;
    await db.update('kme_vat_payments', {'voided': 1}, where: 'id = ?', whereArgs: [id]);
  }
}
