import '../db/database_helper.dart';

class BillRow {
  final String billNo, date, name, phone;
  final double total, due;
  const BillRow(this.billNo, this.date, this.name, this.phone, this.total, this.due);
}

/// Bills between two dates (YYYY-MM-DD, inclusive); [q] optionally narrows by
/// bill no, customer name or phone. Cancelled bills are left out.
Future<List<BillRow>> findBills(String from, String to, {String q = ''}) async {
  final db = await DatabaseHelper.instance.database;
  final args = <Object?>[from, to];
  var where = "substr(date,1,10) BETWEEN ? AND ? AND COALESCE(status,'Completed')!='Cancelled'";
  final w = q.trim();
  if (w.isNotEmpty) {
    where += ' AND (bill_no LIKE ? OR customer_name LIKE ? OR customer_phone LIKE ?)';
    args.addAll(['%$w%', '%$w%', '%$w%']);
  }
  final r = await db.rawQuery('SELECT bill_no,date,customer_name,customer_phone,total,due_amount FROM sales WHERE $where ORDER BY date DESC, id DESC LIMIT 500', args);
  return [
    for (final x in r)
      BillRow('${x['bill_no']}', '${x['date']}'.substring(0, 10), '${x['customer_name'] ?? ''}', '${x['customer_phone'] ?? ''}',
          (x['total'] as num).toDouble(), ((x['due_amount'] ?? 0) as num).toDouble())
  ];
}
