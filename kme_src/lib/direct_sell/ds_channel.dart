import 'dart:convert';

import 'package:sqflite/sqflite.dart';

/// Return the collected amount for each Direct Sell bill.
///
/// This is the desktop `ds_collection_map` rule, including two legacy cases:
/// a collection without allocation JSON falls back to its `bill_no`, and a
/// return's `due_adjust` reduces the original bill's live due. Collections and
/// returns are intentionally read without a reconciliation-period filter:
/// posting stamps activity, it does not undo the money already settled.
Future<Map<String, double>> dsCollectedMap(DatabaseExecutor db) async {
  double round4(double value) => double.parse(value.toStringAsFixed(4));
  final out = <String, double>{};
  for (final r in await db.rawQuery(
      "SELECT COALESCE(bill_no,'') b, COALESCE(amount,0) a, COALESCE(allocated_json,'') j FROM direct_sell_collections")) {
    List<dynamic> allocations = [];
    try {
      final decoded = jsonDecode('${r['j']}'.isEmpty ? '[]' : '${r['j']}');
      if (decoded is List) allocations = decoded;
    } catch (_) {
      // A malformed legacy JSON row uses the same bill_no fallback as desktop.
    }
    if (allocations.isNotEmpty) {
      for (final entry in allocations) {
        if (entry is! Map) continue;
        final bill = '${entry['bill_no'] ?? ''}'.trim();
        if (bill.isEmpty) continue;
        final amount = (entry['amount'] as num?)?.toDouble() ?? 0;
        out[bill] = round4((out[bill] ?? 0) + amount);
      }
    } else {
      final bill = '${r['b']}'.trim();
      if (bill.isNotEmpty) {
        final amount = (r['a'] as num?)?.toDouble() ?? 0;
        out[bill] = round4((out[bill] ?? 0) + amount);
      }
    }
  }
  for (final r in await db.rawQuery(
      'SELECT original_bill_no, SUM(due_adjust) adj FROM direct_sell_returns GROUP BY 1')) {
    final bill = '${r['original_bill_no'] ?? ''}'.trim();
    if (bill.isEmpty) continue;
    final adjustment = (r['adj'] as num?)?.toDouble() ?? 0;
    if (adjustment != 0) out[bill] = round4((out[bill] ?? 0) + adjustment);
  }
  return out;
}

/// Port of kme.py `ds_norm_channel`, `ds_split_method` and `ds_channel_split`
/// (Direct Sell Channel Watch): money in/out per payment channel for the
/// isolated Direct Sell track -- bill-paid + collection cash + advance - refund
/// - expense.
String dsNormChannel(String v) {
  final p = v.trim().split(RegExp(r'\s+')).join(' ');
  final pl = p.toLowerCase();
  for (final e in const [
    ['bkash', 'bKash'], ['nagad', 'Nagad'], ['rocket', 'Rocket'], ['upay', 'Upay'],
    ['bank', 'Bank'], ['cheque', 'Cheque'], ['card', 'Card'], ['due', 'Due'],
    ['credit', 'Due'], ['cash', 'Cash'],
  ]) {
    if (pl.contains(e[0])) return e[1];
  }
  return p.isEmpty ? 'Cash' : p;
}

double _money(String s) => double.tryParse(s.replaceAll(',', '').replaceAll('৳', '').trim()) ?? 0;

/// 'Cash (5,000) + bKash (3,000)' -> {Cash: 5000, bKash: 3000}
Map<String, double> dsSplitMethod(String pm, double paid) {
  final txt = pm.trim();
  if (txt.isEmpty) return {'Cash': paid};
  final parts = txt.split(' + ').map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
  final out = <String, double>{};
  var tot = 0.0;
  for (final pt in parts) {
    final m = RegExp(r'\(([^)]*)\)').firstMatch(pt);
    final amt = m == null ? 0.0 : _money(m.group(1)!);
    final name = dsNormChannel(pt.replaceAll(RegExp(r'\([^)]*\)'), '').trim());
    out[name] = (out[name] ?? 0) + amt;
    tot += amt;
  }
  if (parts.length == 1 || tot <= 0.005) {
    return {dsNormChannel(txt.replaceAll(RegExp(r'\([^)]*\)'), '').trim()): paid};
  }
  if ((tot - paid).abs() > 0.02) {
    final k = out.keys.first;
    out[k] = out[k]! + (paid - tot);
  }
  return out;
}

class DsChannelRow {
  double billPaid = 0, collection = 0, advance = 0, refund = 0, expense = 0;
  int bills = 0;
  double get net => billPaid + collection + advance - refund - expense;
  bool get empty => billPaid == 0 && collection == 0 && advance == 0 && refund == 0 && expense == 0;
}

Future<Map<String, DsChannelRow>> dsChannelSplit(Database db, String from, String to, {bool onlyUnrecon = false}) async {
  final out = <String, DsChannelRow>{};
  DsChannelRow slot(String ch) => out.putIfAbsent(ch, DsChannelRow.new);
  final names = await db.rawQuery("SELECT name FROM direct_sell_channels WHERE COALESCE(is_active,1)=1 ORDER BY COALESCE(sort,0), id");
  for (final n in names) {
    final s = '${n['name'] ?? ''}'.trim();
    if (s.isNotEmpty) slot(s);
  }
  final un = onlyUnrecon ? " AND COALESCE(ds_recon_period,'')=''" : '';
  final a = [from, to];
  for (final r in await db.rawQuery(
      "SELECT COALESCE(payment_method,'') pm, COALESCE(paid_amount,0) paid FROM sales "
      "WHERE COALESCE(sale_mode,'STOCK_SELL')='DIRECT_SELL' AND COALESCE(status,'Completed')!='Cancelled' "
      "AND substr(date,1,10) BETWEEN ? AND ?$un",
      a)) {
    final amt = (r['paid'] as num).toDouble();
    if (amt <= 0) continue;
    dsSplitMethod('${r['pm']}', amt).forEach((ch, part) {
      if (ch == 'Due' || part.abs() < 0.005) return;
      final s = slot(ch);
      s.billPaid += part;
      s.bills += 1;
    });
  }
  for (final r in await db.rawQuery(
      "SELECT COALESCE(payment_method,'') pm, COALESCE(amount,0) amt, COALESCE(advance_part,0) adv "
      "FROM direct_sell_collections WHERE substr(date,1,10) BETWEEN ? AND ?$un",
      a)) {
    final cash = (r['amt'] as num).toDouble() - (r['adv'] as num).toDouble();
    if (cash.abs() < 0.005) continue;
    slot(dsNormChannel('${r['pm']}')).collection += cash;
  }
  for (final r in await db.rawQuery(
      "SELECT COALESCE(payment_method,'') pm, COALESCE(amount,0) amt FROM direct_sell_advances "
      "WHERE substr(date,1,10) BETWEEN ? AND ?$un",
      a)) {
    slot(dsNormChannel('${r['pm']}')).advance += (r['amt'] as num).toDouble();
  }
  for (final r in await db.rawQuery(
      "SELECT COALESCE(refund_mode,'') pm, COALESCE(refund_amount,0) amt FROM direct_sell_returns "
      "WHERE substr(date,1,10) BETWEEN ? AND ?$un",
      a)) {
    slot(dsNormChannel('${r['pm']}')).refund += (r['amt'] as num).toDouble();
  }
  for (final r in await db.rawQuery(
      "SELECT COALESCE(payment_method,'') pm, COALESCE(amount,0) amt FROM direct_sell_expenses "
      "WHERE substr(date,1,10) BETWEEN ? AND ?$un",
      a)) {
    slot(dsNormChannel('${r['pm']}')).expense += (r['amt'] as num).toDouble();
  }
  return out;
}
