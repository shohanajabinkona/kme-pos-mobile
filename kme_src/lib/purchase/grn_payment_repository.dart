import 'package:sqflite/sqflite.dart';

import '../accounting/gl_repository.dart';
import '../common/date_range.dart';
import '../common/ledger.dart';
import '../db/database_helper.dart';

class DueGrn {
  final int id;
  final String grnNo, date, vendor, phone;
  final double total, paid, due;
  const DueGrn(this.id, this.grnNo, this.date, this.vendor, this.phone, this.total, this.paid, this.due);
}

class GrnAlloc {
  final String grnNo;
  final double amount;
  const GrnAlloc(this.grnNo, this.amount);
}

/// Vendor payment is ALWAYS against GRNs (desktop `kme_grn_payment_window`):
/// the amount is spread oldest-GRN-first over the ticked GRNs, each gets a
/// `grn_payments` row, its header paid/due/status is recalculated, the vendor
/// ledger and payable move, the books get Dr 2210 / Cr cash-bank, and the
/// transaction ledger records GRN_PAYMENT.
class GrnPaymentRepository {
  Future<Database> get _db async => DatabaseHelper.instance.database;
  final GlRepository gl;
  GrnPaymentRepository({GlRepository? gl}) : gl = gl ?? GlRepository();

  Future<List<DueGrn>> dueGrns({String q = '', String? from, String? to, String? vendor}) async {
    final db = await _db;
    final where = <String>['due_amount > 0.001'];
    final args = <Object?>[];
    if (q.trim().isNotEmpty) {
      where.add('(grn_no LIKE ? OR vendor_name LIKE ? OR invoice_no LIKE ?)');
      args.addAll(List.filled(3, '%${q.trim()}%'));
    }
    if (vendor != null && vendor.isNotEmpty) {
      where.add('LOWER(vendor_name)=LOWER(?)');
      args.add(vendor);
    }
    addDateRange(where, args, 'date', from, to);
    final r = await db.rawQuery(
        "SELECT id,grn_no,substr(date,1,10) d,vendor_name,COALESCE(vendor_phone,'') ph,total,COALESCE(paid_amount,0) p,due_amount FROM grn_header WHERE ${where.join(' AND ')} ORDER BY date, id LIMIT 500",
        args);
    return [
      for (final x in r)
        DueGrn(x['id'] as int, '${x['grn_no']}', '${x['d']}', '${x['vendor_name']}', '${x['ph']}', (x['total'] as num).toDouble(), (x['p'] as num).toDouble(), (x['due_amount'] as num).toDouble())
    ];
  }

  Future<List<GrnAlloc>> payFifo({
    required List<String> grnNos,
    required double amount,
    String method = 'Cash',
    String? date,
    String reference = '',
    String createdBy = 'mobile',
  }) async {
    if (grnNos.isEmpty) throw 'কমপক্ষে একটি Due GRN সিলেক্ট করুন।';
    if (amount <= 0) throw 'সঠিক payment amount দিন।';
    final m = method.trim().isEmpty ? 'Cash' : method.trim();
    if (m.toLowerCase() == 'due') throw 'Due দিয়ে পেমেন্ট হয় না — একটি পেমেন্ট মাধ্যম দিন।';
    final today = ymd(DateTime.now());
    var d = today;
    if ((date ?? '').trim().isNotEmpty) {
      final raw = date!.trim();
      if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw) || DateTime.tryParse(raw) == null) throw 'Payment Date অবশ্যই YYYY-MM-DD ফরম্যাটে দিন — কিছুই সেভ হয়নি।';
      if (raw.compareTo(today) > 0) throw 'Payment Date ভবিষ্যতের তারিখ হতে পারবে না — কিছুই সেভ হয়নি।';
      d = raw;
    }
    final db = await _db;
    final out = <GrnAlloc>[];
    await db.transaction((txn) async {
      final ph = List.filled(grnNos.length, '?').join(',');
      final rows = await txn.rawQuery("SELECT id,grn_no,vendor_name,COALESCE(vendor_phone,'') ph,total,due_amount,date FROM grn_header WHERE grn_no IN ($ph) AND due_amount>0.001 ORDER BY date,id", grnNos);
      final totDue = rows.fold<double>(0, (a, r) => a + (r['due_amount'] as num).toDouble());
      if (rows.isEmpty) throw 'সিলেক্ট করা GRN-এ কোনো বাকি নেই।';
      if (amount > totDue + 0.01) throw 'Payment সিলেক্ট করা GRN-এর বাকি (${totDue.toStringAsFixed(2)}) এর বেশি হতে পারবে না।';
      var remaining = amount;
      for (final r in rows) {
        if (remaining <= 0.0001) break;
        final due = (r['due_amount'] as num).toDouble();
        final pay = remaining < due ? remaining : due;
        final gid = r['id'] as int, g = '${r['grn_no']}', vend = '${r['vendor_name']}';
        final payId = await txn.insert('grn_payments', {
          'grn_id': gid, 'grn_no': g, 'date': d, 'amount': pay, 'method': m, 'reference': reference, 'note': 'GRN-wise payment (FIFO alloc)', 'created_at': DateTime.now().toIso8601String(),
        });
        final paid = ((await txn.rawQuery('SELECT COALESCE(SUM(amount),0) s FROM grn_payments WHERE grn_id=?', [gid])).first['s'] as num).toDouble();
        final total = (r['total'] as num).toDouble();
        final due2 = (total - paid) < 0 ? 0.0 : total - paid;
        await txn.rawUpdate('UPDATE grn_header SET paid_amount=?, due_amount=?, status=? WHERE id=?', [paid, due2, due2 <= 0.001 ? 'Paid' : (paid > 0.001 ? 'Partial' : 'Unpaid'), gid]);
        await txn.insert('vendor_ledger', {'date': d, 'vendor_name': vend, 'vendor_phone': '${r['ph']}', 'bill_no': g, 'total_bill': 0.0, 'paid_amount': pay, 'due_amount': -pay, 'notes': 'GRN payment ($m)'});
        await txn.rawUpdate('UPDATE vendors SET due_payable = MAX(0.0, COALESCE(due_payable,0) - ?) WHERE LOWER(name)=LOWER(?)', [pay, vend]);
        await logLedger(txn, entryType: 'GRN_PAYMENT', refNo: 'PAY-$g', partyType: 'vendor', partyName: vend, dueDelta: -pay, method: m, note: 'GRN $g পেমেন্ট', createdBy: createdBy, meta: {'amount': pay, 'grn_no': g});
        final res = await gl.postWithExecutor(txn,
            jdate: d, period: d.substring(0, 7), srcType: 'GRNPAY', srcNo: '$payId', description: 'Vendor paid $g - $vend',
            lines: [GlLineInput(accountCode: '2210', debit: pay, memo: 'Vendor paid'), GlLineInput(accountCode: GlRepository.payAcct(m), credit: pay, memo: m)]);
        if (!res.ok) throw StateError('GL post failed: ${res.message}');
        remaining -= pay;
        out.add(GrnAlloc(g, pay));
      }
      await txn.insert('audit_log', {'date': DateTime.now().toIso8601String(), 'action': 'GRN_PAY_MULTI', 'detail': 'Allocated ${amount.toStringAsFixed(2)} across ${out.length} GRN(s): ${out.map((a) => '${a.grnNo}:${a.amount.toStringAsFixed(2)}').join(', ')}'});
    });
    return out;
  }
}
