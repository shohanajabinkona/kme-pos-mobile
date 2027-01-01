import 'dart:convert';

import 'package:sqflite/sqflite.dart';

/// Canonical phone form used by desktop kme_norm_phone. The rollup triggers
/// intentionally use the raw phone for display, while this key is used for
/// identity matching across 0/+880/dash/space variants.
String kmeNormalizePhone(String value) {
  var text = value.trim();
  var digits = text.replaceAll(RegExp(r'\D'), '');
  if (digits.startsWith('00880') && digits.length == 15) {
    digits = digits.substring(2);
    text = digits;
  }
  if (digits.isEmpty) return text;
  if (digits.length == 11 && digits.startsWith('00')) return digits.substring(1);
  if (digits.length == 11) return digits;
  if (digits.length == 13 && digits.startsWith('880')) return '0${digits.substring(3)}';
  if (digits.length == 12 && digits.startsWith('88')) return '0${digits.substring(2)}';
  if (digits.length == 10 && digits.startsWith('0')) return digits;
  if (digits.length == 10) return '0$digits';
  if (digits.length == 9) return '0$digits';
  return text;
}

String kmePartyKey(String phone, String name) {
  final normalized = kmeNormalizePhone(phone);
  if (normalized.isNotEmpty) return normalized;
  return name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
}

double _amount(Object? value) => value is num ? value.toDouble() : (double.tryParse('${value ?? ''}') ?? 0);
double _round2(double value) => double.parse(value.toStringAsFixed(2));

String _placeholders(int count) => List.filled(count, '?').join(',');

Future<double> _openingTotal(DatabaseExecutor db, String type, String key) async {
  if (key.isEmpty) return 0;
  final rows = await db.rawQuery(
    'SELECT COALESCE(SUM(amount),0) AS total FROM party_opening_balances WHERE party_type=? AND party_key=?',
    [type, key],
  );
  return _round2(_amount(rows.first['total']));
}

Future<double> _openingCollectedClient(DatabaseExecutor db, String key) async {
  if (key.isEmpty) return 0;
  final rows = await db.rawQuery(
    "SELECT allocated_json FROM customer_due_collections "
    "WHERE COALESCE(NULLIF(TRIM(customer_phone),''), LOWER(TRIM(customer_name)))=?",
    [key],
  );
  var total = 0.0;
  for (final row in rows) {
    final raw = '${row['allocated_json'] ?? ''}'.trim();
    if (raw.isEmpty) continue;
    try {
      final allocations = jsonDecode(raw) as List;
      for (final item in allocations) {
        if (item is Map && '${item['bill_no'] ?? ''}' == 'OPENING') {
          total += _amount(item['applied']);
        }
      }
    } catch (_) {
      // A malformed legacy allocation must not make the customer balance
      // unreadable; the desktop likewise skips that allocation.
    }
  }
  return _round2(total);
}

Future<double> _openingRemaining(DatabaseExecutor db, String type, String key) async {
  final total = await _openingTotal(db, type, key);
  if (type == 'CLIENT') {
    final collected = await _openingCollectedClient(db, key);
    return _round2((total - collected).clamp(0.0, double.infinity).toDouble());
  }
  final rows = await db.rawQuery(
    'SELECT COALESCE(SUM(p.amount),0) AS paid FROM vendor_opening_payments p '
    'JOIN party_opening_balances b ON b.id=p.vendor_id WHERE b.party_type=? AND b.party_key=?',
    [type, key],
  );
  return _round2((total - _amount(rows.first['paid'])).clamp(0.0, double.infinity).toDouble());
}

/// Port of kme_live_due_balance. The rollup is the fast path; the direct
/// table fallback also covers legacy rows whose trigger has not run yet.
Future<double> kmeLiveDueBalance(
  DatabaseExecutor db, {
  String phone = '',
  String name = '',
}) async {
  final rawPhone = phone.trim();
  final normalized = kmeNormalizePhone(rawPhone);
  final nameKey = name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
  if (normalized.isEmpty && nameKey.isEmpty) return 0;

  final keys = <String>{};
  if (normalized.isNotEmpty) keys.add(normalized);
  if (rawPhone.isNotEmpty && rawPhone != normalized) keys.add(rawPhone);
  if (nameKey.isNotEmpty) keys.add(nameKey);
  final identityKey = normalized.isNotEmpty ? normalized : nameKey;
  final openingCollected = (await _openingCollectedClient(db, identityKey))
      .clamp(0.0, await _openingTotal(db, 'CLIENT', identityKey))
      .toDouble();

  Future<List<Map<String, Object?>>> rollupRows() async {
    if (keys.isEmpty) return const [];
    return db.rawQuery(
      'SELECT invoice_due,collected_amt,due_discount,return_due_adj FROM party_due_rollup '
      'WHERE party_key IN (${_placeholders(keys.length)})',
      keys.toList(),
    );
  }

  var rows = await rollupRows();
  if (rows.isEmpty && nameKey.isNotEmpty) {
    final fallback = await db.rawQuery(
      'SELECT party_key FROM party_due_rollup WHERE k_name=? OR party_key=?',
      [nameKey, nameKey],
    );
    keys.addAll(fallback.map((r) => '${r['party_key'] ?? ''}'));
    rows = await rollupRows();
  }

  if (rows.isNotEmpty) {
    var invoice = 0.0, collected = 0.0, discount = 0.0, returned = 0.0;
    for (final row in rows) {
      invoice += _amount(row['invoice_due']);
      collected += _amount(row['collected_amt']);
      discount += _amount(row['due_discount']);
      returned += _amount(row['return_due_adj']);
    }
    return _round2((invoice - collected - discount - returned + openingCollected)
        .clamp(0.0, double.infinity)
        .toDouble());
  }

  // Avoid a full-table calculation for a genuinely new customer.
  if (normalized.isNotEmpty) {
    final hit = await db.rawQuery(
      "SELECT 1 FROM sales WHERE customer_phone IN (${_placeholders(keys.length)}) "
      "AND COALESCE(status,'Completed')!='Cancelled' LIMIT 1",
      keys.toList(),
    );
    if (hit.isEmpty) return 0;
  } else {
    final hit = await db.rawQuery(
      "SELECT 1 FROM sales WHERE LOWER(TRIM(customer_name))=? "
      "AND COALESCE(status,'Completed')!='Cancelled' LIMIT 1",
      [nameKey],
    );
    if (hit.isEmpty) return 0;
  }

  final partyExpression = "COALESCE(NULLIF(TRIM(customer_phone),''), LOWER(TRIM(customer_name)))";
  final args = keys.toList();
  final direct = await db.rawQuery(
    'SELECT '
    '(SELECT COALESCE(SUM(due_amount),0) FROM sales WHERE COALESCE(sale_mode,\'STOCK_SELL\')=\'STOCK_SELL\' '
    'AND $partyExpression IN (${_placeholders(keys.length)}) AND COALESCE(status,\'Completed\')!=\'Cancelled\') - '
    '(SELECT COALESCE(SUM(amount_paid+COALESCE(due_discount,0)),0) FROM customer_due_collections '
    'WHERE $partyExpression IN (${_placeholders(keys.length)})) - '
    '(SELECT COALESCE(SUM(adjust_due_amount),0) FROM sales_returns '
    'WHERE $partyExpression IN (${_placeholders(keys.length)})) AS due',
    [...args, ...args, ...args],
  );
  return _round2((_amount(direct.first['due']) + openingCollected).clamp(0.0, double.infinity).toDouble());
}

/// Port of kme_sync_client_due: clients.due_amount is a synchronized cache,
/// not an independent increment/decrement counter. Include remaining opening
/// due as desktop does, and update all raw/normalized phone variants.
Future<double> kmeSyncClientDue(
  DatabaseExecutor db, {
  String phone = '',
  String name = '',
}) async {
  final rawPhone = phone.trim();
  final customerName = name.trim();
  if (rawPhone.isEmpty && (customerName.isEmpty || customerName == 'Walking Customer')) return 0;
  var live = await kmeLiveDueBalance(db, phone: rawPhone, name: rawPhone.isEmpty ? customerName : '');
  final key = kmePartyKey(rawPhone, customerName);
  if (key.isNotEmpty) live = _round2(live + await _openingRemaining(db, 'CLIENT', key));
  if (rawPhone.isNotEmpty) {
    final normalized = kmeNormalizePhone(rawPhone);
    await db.rawUpdate(
      'UPDATE clients SET due_amount=? WHERE phone IN (?,?)',
      [live, rawPhone, normalized],
    );
  } else {
    await db.rawUpdate(
      "UPDATE clients SET due_amount=? WHERE LOWER(name)=LOWER(?) AND COALESCE(phone,'')=''",
      [live, customerName],
    );
  }
  return live;
}

/// Startup/migration reconciliation used by desktop to repair stale cached
/// client balances without changing the underlying transactions.
Future<int> kmeReconcileAllClientDues(DatabaseExecutor db) async {
  final clients = await db.query('clients', columns: ['name', 'phone']);
  var updated = 0;
  for (final client in clients) {
    final phone = '${client['phone'] ?? ''}';
    final name = '${client['name'] ?? ''}';
    if (phone.trim().isEmpty && name.trim().isEmpty) continue;
    final before = await db.rawQuery('SELECT due_amount FROM clients WHERE rowid=(SELECT rowid FROM clients WHERE COALESCE(phone,\'\')=? AND COALESCE(name,\'\')=? LIMIT 1)', [phone, name]);
    final old = before.isEmpty ? 0.0 : _amount(before.first['due_amount']);
    final live = await kmeSyncClientDue(db, phone: phone, name: name);
    if ((old - live).abs() > 0.001) updated++;
  }
  return updated;
}
