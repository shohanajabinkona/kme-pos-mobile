// Immutable audit trail -- port of the desktop's kme_log_ledger. Callers pass
// the open transaction so the ledger row commits (or rolls back) together
// with the money it describes.
import 'dart:convert';

import 'package:sqflite/sqflite.dart';

Future<void> logLedger(
  DatabaseExecutor t, {
  required String entryType,
  String refNo = '',
  String partyType = '',
  String partyName = '',
  String partyPhone = '',
  double debit = 0,
  double credit = 0,
  double dueDelta = 0,
  double dueDiscount = 0,
  String method = '',
  String note = '',
  Map<String, Object?> meta = const {},
  String createdBy = 'mobile',
}) async {
  double bal = 0;
  if (partyPhone.isNotEmpty) {
    final r = await t.rawQuery(
        'SELECT (invoice_due - collected_amt - due_discount + return_due_adj) AS d FROM party_due_rollup WHERE party_phone=? LIMIT 1', [partyPhone]);
    if (r.isNotEmpty) bal = (r.first['d'] as num?)?.toDouble() ?? 0;
  }
  await t.insert('transaction_ledger', {
    'ts': DateTime.now().toIso8601String().substring(0, 19).replaceFirst('T', ' '),
    'entry_type': entryType,
    'ref_no': refNo,
    'party_type': partyType,
    'party_name': partyName,
    'party_phone': partyPhone,
    'debit': debit,
    'credit': credit,
    'due_delta': dueDelta,
    'due_discount': dueDiscount,
    'balance_after': double.parse(bal.toStringAsFixed(2)),
    'method': method,
    'note': note.length > 200 ? note.substring(0, 200) : note,
    'meta_json': jsonEncode(meta),
    'created_by': createdBy,
  });
}
