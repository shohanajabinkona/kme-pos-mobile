import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';
import 'demo_products.dart';

/// Demo / starter stock, same as the desktop's DEFAULT_PRODUCTS (101-195)
/// with its "Initial Stock" vendor entries, plus the Clear Demo / Clear All
/// actions. Products that already have sales history are never deleted.
class DemoStockRepository {
  static const vendor = 'Initial Stock';

  Future<Database> get _db async => DatabaseHelper.instance.database;

  Future<int> loadDemo() async {
    final db = await _db;
    return db.transaction((txn) => seedInto(txn));
  }

  /// Inserts missing demo items using an existing transaction/executor
  /// (also used by the first-run database creation).
  static Future<int> seedInto(DatabaseExecutor txn) async {
    final today = DateTime.now().toIso8601String().substring(0, 10);
    var added = 0;
    {
      for (final r in kDemoProducts) {
        final code = r[0] as String;
        final exists = await txn.query('products', columns: ['code'], where: 'code=?', whereArgs: [code]);
        if (exists.isNotEmpty) continue;
        final stock = (r[4] as num).toInt();
        final isService = stock >= 9999;
        await txn.insert('products', {
          'code': code,
          'name': r[1],
          'price': r[2],
          'purchase_price': r[3],
          'stock': stock,
          'uom': r[5],
          'item_type': isService ? 'Service' : 'Stocked',
        });
        if (!isService && stock > 0) {
          await txn.insert('product_batches', {
            'product_id': code,
            'grn_no': 'INITIAL',
            'purchase_date': today,
            'purchase_rate': r[3],
            'effective_rate': r[3],
            'sales_rate': r[2],
            'qty_in': stock,
            'qty_remaining': stock,
            'created_at': today,
          });
          await txn.insert('purchases', {
            'date': today,
            'code': code,
            'name': r[1],
            'vendor_name': vendor,
            'purchase_price': r[3],
            'qty': stock,
            'total': (r[3] as num) * stock,
            'grn_no': 'INITIAL',
          });
        }
        added++;
      }
    }
    return added;
  }

  Future<Set<String>> _withHistory(DatabaseExecutor db) async {
    final r = await db.rawQuery('SELECT DISTINCT product_id AS c FROM sales_details WHERE product_id IS NOT NULL');
    return r.map((e) => e['c'] as String).toSet();
  }

  /// Removes only the auto-loaded demo items. Returns (removed, kept).
  Future<(int, int)> clearDemo() async {
    final db = await _db;
    var removed = 0, kept = 0;
    await db.transaction((txn) async {
      final keep = await _withHistory(txn);
      for (final r in kDemoProducts) {
        final code = r[0] as String;
        if (keep.contains(code)) {
          kept++;
          continue;
        }
        removed += await txn.delete('products', where: 'code=?', whereArgs: [code]);
        await txn.delete('product_batches', where: 'product_id=?', whereArgs: [code]);
        await txn.delete('purchases', where: 'code=? AND vendor_name=?', whereArgs: [code, vendor]);
      }
    });
    return (removed, kept);
  }

  /// Removes every product and batch (except ones with sales history).
  Future<(int, int)> clearAll() async {
    final db = await _db;
    var removed = 0, kept = 0;
    await db.transaction((txn) async {
      final keep = (await _withHistory(txn)).toList();
      final qm = keep.isEmpty ? "''" : keep.map((_) => '?').join(',');
      await txn.rawDelete('DELETE FROM product_batches WHERE product_id NOT IN ($qm)', keep);
      removed = await txn.rawDelete('DELETE FROM products WHERE code NOT IN ($qm)', keep);
      await txn.delete('purchases', where: 'vendor_name=?', whereArgs: [vendor]);
      kept = keep.length;
    });
    return (removed, kept);
  }
}
