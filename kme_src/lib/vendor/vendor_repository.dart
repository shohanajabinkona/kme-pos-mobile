import '../common/date_range.dart';
import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';

/// Mirrors kme.py's `vendors` table. `due_payable` is a directly
/// maintained running balance (NOT trigger-backed like the customer-side
/// `party_due_rollup` -- confirmed by reading kme.py: every GRN save does
/// `UPDATE vendors SET due_payable = due_payable + ?` and every GRN
/// payment does `due_payable = MAX(0, due_payable - ?)`, both inside the
/// same transaction as the `vendor_ledger` insert). This repository
/// replicates that same pattern rather than inventing a trigger that
/// doesn't exist on the desktop side.
class Vendor {
  final int? id;
  final String name;
  final String phone;
  final String company;
  final String address;
  final double duePayable;
  final String notes;

  const Vendor({
    this.id,
    required this.name,
    this.phone = '',
    this.company = '',
    this.address = '',
    this.duePayable = 0,
    this.notes = '',
  });

  factory Vendor.fromRow(Map<String, Object?> row) => Vendor(
        id: row['id'] as int?,
        name: row['name'] as String,
        phone: (row['phone'] as String?) ?? '',
        company: (row['company'] as String?) ?? '',
        address: (row['address'] as String?) ?? '',
        duePayable: ((row['due_payable'] as num?) ?? 0).toDouble(),
        notes: (row['notes'] as String?) ?? '',
      );
}

class VendorLedgerRow {
  final int id;
  final String date;
  final String vendorName;
  final String billNo;
  final double totalBill;
  final double paidAmount;
  final double dueAmount;
  final String notes;

  const VendorLedgerRow({
    required this.id,
    required this.date,
    required this.vendorName,
    required this.billNo,
    required this.totalBill,
    required this.paidAmount,
    required this.dueAmount,
    required this.notes,
  });

  factory VendorLedgerRow.fromRow(Map<String, Object?> row) => VendorLedgerRow(
        id: row['id'] as int,
        date: (row['date'] as String?) ?? '',
        vendorName: (row['vendor_name'] as String?) ?? '',
        billNo: (row['bill_no'] as String?) ?? '',
        totalBill: ((row['total_bill'] as num?) ?? 0).toDouble(),
        paidAmount: ((row['paid_amount'] as num?) ?? 0).toDouble(),
        dueAmount: ((row['due_amount'] as num?) ?? 0).toDouble(),
        notes: (row['notes'] as String?) ?? '',
      );
}

class VendorRepository {
  Future<Database> get _db async => DatabaseHelper.instance.database;

  /// [from]/[to]: only vendors with a GRN in that date range.
  Future<List<Vendor>> list({String? query, String? from, String? to}) async {
    final db = await _db;
    final where = <String>[];
    final args = <Object?>[];
    if (query != null && query.trim().isNotEmpty) {
      where.add('(name LIKE ? OR phone LIKE ?)');
      args.addAll(['%${query.trim()}%', '%${query.trim()}%']);
    }
    if ((from ?? '').isNotEmpty || (to ?? '').isNotEmpty) {
      final gw = <String>[], ga = <Object?>[];
      addDateRange(gw, ga, 'date', from, to);
      where.add('name IN (SELECT vendor_name FROM grn_header WHERE ${gw.join(' AND ')})');
      args.addAll(ga);
    }
    final rows = await db.query('vendors', where: where.isEmpty ? null : where.join(' AND '), whereArgs: args.isEmpty ? null : args, orderBy: 'name COLLATE NOCASE');
    return rows.map(Vendor.fromRow).toList();
  }

  Future<int> upsert(Vendor v) async {
    final db = await _db;
    if (v.id != null) {
      await db.update(
        'vendors',
        {
          'name': v.name,
          'phone': v.phone,
          'company': v.company,
          'address': v.address,
          'notes': v.notes,
        },
        where: 'id = ?',
        whereArgs: [v.id],
      );
      return v.id!;
    }
    return db.insert('vendors', {
      'name': v.name,
      'phone': v.phone,
      'company': v.company,
      'address': v.address,
      'due_payable': v.duePayable,
      'notes': v.notes,
    });
  }

  /// Finds a vendor by exact (case-insensitive) name, or creates one.
  /// Mirrors kme.py's `kme_vendor_resolve()` used by the GRN save flow.
  Future<int> resolveByName(Transaction txn, String name) async {
    final rows = await txn.query('vendors', where: 'LOWER(name) = LOWER(?)', whereArgs: [name], limit: 1);
    if (rows.isNotEmpty) return rows.first['id'] as int;
    return txn.insert('vendors', {'name': name, 'due_payable': 0});
  }

  Future<List<VendorLedgerRow>> ledgerFor(String vendorName) async {
    final db = await _db;
    final rows = await db.query(
      'vendor_ledger',
      where: 'vendor_name = ?',
      whereArgs: [vendorName],
      orderBy: 'id DESC',
    );
    return rows.map(VendorLedgerRow.fromRow).toList();
  }

  /// Records a payment against a vendor's running due: writes a negative
  /// vendor_ledger entry (same convention kme.py uses -- a payment row has
  /// total_bill=0, due_amount = -amount) and decrements vendors.due_payable,
  /// clamped at 0, inside one transaction.
  Future<void> recordPayment({
    required int vendorId,
    required String vendorName,
    required double amount,
    required String method,
    String note = '',
  }) async {
    final db = await _db;
    final now = DateTime.now();
    final dateStr =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    await db.transaction((txn) async {
      await txn.insert('vendor_ledger', {
        'date': dateStr,
        'vendor_name': vendorName,
        'vendor_phone': '',
        'bill_no': '',
        'total_bill': 0.0,
        'paid_amount': amount,
        'due_amount': -amount,
        'notes': note.isEmpty ? 'Payment ($method)' : '$note ($method)',
      });
      await txn.rawUpdate(
        'UPDATE vendors SET due_payable = MAX(0.0, COALESCE(due_payable,0) - ?) WHERE id = ?',
        [amount, vendorId],
      );
    });
  }
}
