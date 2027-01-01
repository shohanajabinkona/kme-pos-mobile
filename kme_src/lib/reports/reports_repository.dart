import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';

class DailySalesRow {
  final String day;
  final int billCount;
  final double subtotal;
  final double discount;
  final double total;
  final double paid;
  final double due;

  const DailySalesRow({
    required this.day,
    required this.billCount,
    required this.subtotal,
    required this.discount,
    required this.total,
    required this.paid,
    required this.due,
  });
}

class StockSummary {
  final int productCount;
  final double totalStockQty;
  final double totalStockValue; // at purchase price
  const StockSummary({required this.productCount, required this.totalStockQty, required this.totalStockValue});
}

class DueSummary {
  final double customerDueTotal;
  final double vendorDueTotal;
  const DueSummary({required this.customerDueTotal, required this.vendorDueTotal});
}

/// Read-only reporting over tables already ported in earlier phases --
/// no new schema, no new business logic, just the aggregation queries a
/// shop owner actually checks day to day. kme.py has its own much larger
/// reports module (`open_reports_module` and friends, with PDF/Excel
/// export, date-range pickers, per-staff breakdowns etc.); this ports
/// the three numbers that matter most for daily use, scoped the same
/// honest way as every other Phase C module:
///   - Daily Sales Summary: straight off `sales` (grouped by day,
///     matching Billing's own `substr(date,1,10)` day-key convention --
///     confirmed against kme.py's `idx_sales_day` index definition).
///   - Stock Summary: count/qty/value straight off `products`.
///   - Due Summary: customer due from `clients.due_amount` (kept in
///     sync by the Phase A `party_due_rollup` triggers via Billing/Due
///     Manager) and vendor due from `vendors.due_payable` (kept in sync
///     directly by GRN/Vendor Ledger, Phase C1) -- reusing the two
///     due-tracking mechanisms already built rather than recomputing
///     either one a different way.
class ReportsRepository {
  Future<Database> get _db async => DatabaseHelper.instance.database;

  Future<List<DailySalesRow>> dailySales({int days = 14}) async {
    final db = await _db;
    final rows = await db.rawQuery('''
      SELECT substr(date,1,10) AS day,
             COUNT(*) AS cnt,
             COALESCE(SUM(subtotal),0) AS subtotal,
             COALESCE(SUM(discount),0) AS discount,
             COALESCE(SUM(total),0) AS total,
             COALESCE(SUM(paid_amount),0) AS paid,
             COALESCE(SUM(due_amount),0) AS due
      FROM sales
      WHERE COALESCE(status,'Completed') != 'Cancelled'
      GROUP BY substr(date,1,10)
      ORDER BY day DESC
      LIMIT ?
    ''', [days]);
    return rows
        .map((r) => DailySalesRow(
              day: r['day'] as String,
              billCount: r['cnt'] as int,
              subtotal: (r['subtotal'] as num).toDouble(),
              discount: (r['discount'] as num).toDouble(),
              total: (r['total'] as num).toDouble(),
              paid: (r['paid'] as num).toDouble(),
              due: (r['due'] as num).toDouble(),
            ))
        .toList();
  }

  Future<StockSummary> stockSummary() async {
    final db = await _db;
    final rows = await db.rawQuery('''
      SELECT COUNT(*) AS cnt,
             COALESCE(SUM(stock),0) AS qty,
             COALESCE(SUM(stock * purchase_price),0) AS value
      FROM products
    ''');
    final r = rows.first;
    return StockSummary(
      productCount: r['cnt'] as int,
      totalStockQty: (r['qty'] as num).toDouble(),
      totalStockValue: (r['value'] as num).toDouble(),
    );
  }

  Future<List<Map<String, Object?>>> lowStock({double threshold = 5}) async {
    final db = await _db;
    return db.query('products', where: 'stock <= ?', whereArgs: [threshold], orderBy: 'stock ASC', limit: 50);
  }

  Future<DueSummary> dueSummary() async {
    final db = await _db;
    final custRows = await db.rawQuery("SELECT COALESCE(SUM(due_amount),0) t FROM clients WHERE due_amount > 0.001");
    final vendRows = await db.rawQuery("SELECT COALESCE(SUM(due_payable),0) t FROM vendors WHERE due_payable > 0.001");
    return DueSummary(
      customerDueTotal: (custRows.first['t'] as num).toDouble(),
      vendorDueTotal: (vendRows.first['t'] as num).toDouble(),
    );
  }
}
