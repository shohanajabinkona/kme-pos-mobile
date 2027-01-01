import 'package:sqflite/sqflite.dart';
import '../common/date_range.dart';

import '../db/database_helper.dart';

/// Mirrors kme.py's `kme_warranty` table. A row can represent either:
///   - a *vendor-side* record (grn_no/vendor/purchase_date/vendor_end set,
///     bill_no empty) written automatically by the GRN module when a
///     purchased line has warranty_months > 0, or
///   - a *customer-side* record (bill_no/customer/phone/start_date/
///     end_date set) which on the desktop app is written automatically at
///     the point of sale for warranted items.
///
/// This module ports the search/lookup screen and a manual-entry path
/// (kme.py itself has one too -- `manual=1` rows, e.g. for a warranty
/// honored on an item sold before the system tracked it). It deliberately
/// does NOT auto-create a customer-side row from Billing yet: Phase B's
/// simplified Product model has no per-product warranty-duration field,
/// so there is nothing yet to drive that automatically without guessing.
/// That wiring is a natural, well-scoped Phase C follow-up once a
/// warranty-months field is added to Inventory.
class WarrantyRow {
  final int id;
  final String billNo;
  final String code;
  final String product;
  final String serial;
  final String customer;
  final String phone;
  final int months;
  final String startDate;
  final String endDate;
  final String grnNo;
  final String vendor;
  final String vendorEnd;
  final bool manual;

  const WarrantyRow({
    required this.id,
    required this.billNo,
    required this.code,
    required this.product,
    required this.serial,
    required this.customer,
    required this.phone,
    required this.months,
    required this.startDate,
    required this.endDate,
    required this.grnNo,
    required this.vendor,
    required this.vendorEnd,
    required this.manual,
  });

  /// The warranty end-date that matters for this row: customer-side
  /// `end_date` if set, else the vendor-side `vendor_end`.
  String get effectiveEnd => endDate.isNotEmpty ? endDate : vendorEnd;

  bool get isExpired {
    final end = effectiveEnd;
    if (end.isEmpty) return false;
    final today = DateTime.now();
    final d = DateTime.tryParse(end);
    if (d == null) return false;
    return d.isBefore(DateTime(today.year, today.month, today.day));
  }

  factory WarrantyRow.fromRow(Map<String, Object?> row) => WarrantyRow(
        id: row['id'] as int,
        billNo: (row['bill_no'] as String?) ?? '',
        code: (row['code'] as String?) ?? '',
        product: (row['product'] as String?) ?? '',
        serial: (row['serial'] as String?) ?? '',
        customer: (row['customer'] as String?) ?? '',
        phone: (row['phone'] as String?) ?? '',
        months: (row['months'] as int?) ?? 0,
        startDate: (row['start_date'] as String?) ?? '',
        endDate: (row['end_date'] as String?) ?? '',
        grnNo: (row['grn_no'] as String?) ?? '',
        vendor: (row['vendor'] as String?) ?? '',
        vendorEnd: (row['vendor_end'] as String?) ?? '',
        manual: ((row['manual'] as int?) ?? 0) != 0,
      );
}

class WarrantyRepository {
  Future<Database> get _db async => DatabaseHelper.instance.database;

  /// Searches by phone, serial, code or product name -- matches the
  /// desktop's warranty lookup fields.
  Future<List<WarrantyRow>> search(String query, {String? from, String? to}) async {
    final db = await _db;
    final where = <String>[];
    final args = <Object?>[];
    if (query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      where.add('(phone LIKE ? OR serial LIKE ? OR code LIKE ? OR product LIKE ? OR bill_no LIKE ?)');
      args.addAll(List.filled(5, like));
    }
    addDateRange(where, args, 'sale_date', from, to);
    final rows = await db.query('kme_warranty',
        where: where.isEmpty ? null : where.join(' AND '), whereArgs: args.isEmpty ? null : args, orderBy: 'id DESC', limit: 200);
    return rows.map(WarrantyRow.fromRow).toList();
  }

  Future<void> addManual({
    required String code,
    required String product,
    String serial = '',
    String customer = '',
    String phone = '',
    required int months,
    required String startDate,
    String notes = '',
  }) async {
    final db = await _db;
    await db.insert('kme_warranty', {
      'bill_no': '',
      'code': code,
      'product': product,
      'serial': serial,
      'customer': customer,
      'phone': phone,
      'months': months,
      'start_date': startDate,
      'end_date': _addMonths(startDate, months),
      'manual': 1,
      'notes': notes.isEmpty ? 'Manual entry' : notes,
    });
  }

  static String _addMonths(String ymd, int months) {
    final parts = ymd.split('-').map(int.parse).toList();
    var y = parts[0];
    var m = parts[1] + months;
    final d = parts[2];
    y += (m - 1) ~/ 12;
    m = ((m - 1) % 12) + 1;
    final lastDay = DateTime(y, m + 1, 0).day;
    final day = d > lastDay ? lastDay : d;
    return '${y.toString().padLeft(4, '0')}-${m.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
  }
}
