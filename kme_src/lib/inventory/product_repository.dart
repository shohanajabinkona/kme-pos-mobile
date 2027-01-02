import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';

/// Plain product record -- mirrors kme.py's `products` table at its core
/// (code, name, price, purchase_price, stock). The newer columns added
/// over kme.py's history (category, uom, tax_percent, track_serial,
/// track_expiry, warranty_*, reorder_level, is_active, item_type,
/// primary_barcode) already exist in the ported schema (Phase A merged
/// all 117 ALTER TABLE columns in), but Phase B's screens only read/
/// write the core 5 fields -- the rest default sensibly and are there
/// for later phases (barcode scanning, batches/serials, VAT-by-category)
/// to use without another migration.
class Product {
  final String code;
  final String name;
  final double price;
  final double purchasePrice;
  final double stock;

  const Product({
    required this.code,
    required this.name,
    required this.price,
    required this.purchasePrice,
    required this.stock,
  });

  factory Product.fromRow(Map<String, Object?> row) => Product(
        code: row['code'] as String,
        name: row['name'] as String,
        price: (row['price'] as num).toDouble(),
        purchasePrice: (row['purchase_price'] as num).toDouble(),
        stock: (row['stock'] as num).toDouble(),
      );

  Map<String, Object?> toRow() => {
        'code': code,
        'name': name,
        'price': price,
        'purchase_price': purchasePrice,
        'stock': stock,
      };
}

/// One FIFO-allocated slice of a product sale: `qty` units drawn from
/// `batchId`, at that batch's real purchase cost (`purchaseRate`) so
/// sales_details.cost_price reflects actual COGS instead of the
/// product's current (possibly stale) purchase_price.
class BatchAllocation {
  final int batchId;
  final double qty;
  final double purchaseRate;
  final String expiryDate;
  const BatchAllocation({
    required this.batchId,
    required this.qty,
    required this.purchaseRate,
    required this.expiryDate,
  });
}

/// Thrown when FIFO batch allocation can't fully cover a requested
/// quantity from available (non-expired) stock -- used by both Billing
/// (a sale line) and Repair (a part drawn onto a service ticket), since
/// both draw from the same `product_batches` pool via [ProductRepository
/// .fifoAllocate]. The caller's own transaction is rolled back rather
/// than invent stock or silently oversell/over-consume.
class InsufficientStockException implements Exception {
  final String productName;
  final double shortBy;
  InsufficientStockException(this.productName, this.shortBy);
  @override
  String toString() => 'Insufficient stock for $productName (short by ${shortBy.toStringAsFixed(2)})';
}

class ProductRepository {
  Future<Database> get _db async => DatabaseHelper.instance.database;

  Future<List<Product>> list({String? query}) async {
    final db = await _db;
    final rows = (query == null || query.trim().isEmpty)
        ? await db.query('products', orderBy: 'name COLLATE NOCASE')
        : await db.query(
            'products',
            where: 'name LIKE ? OR code LIKE ?',
            whereArgs: ['%$query%', '%$query%'],
            orderBy: 'name COLLATE NOCASE',
          );
    return rows.map(Product.fromRow).toList();
  }

  Future<Product?> byCode(String code) async {
    final db = await _db;
    final rows = await db.query('products', where: 'code = ?', whereArgs: [code], limit: 1);
    if (rows.isEmpty) return null;
    return Product.fromRow(rows.first);
  }

  /// Insert a new product or update the existing row without replacing it.
  /// `code` is the primary key, same as the desktop app. An UPDATE is
  /// important here: REPLACE deletes and reinserts the row, which can erase
  /// APK-only metadata and is refused when the product has sales history.
  Future<void> upsert(Product p) async {
    final db = await _db;
    await db.transaction<void>((txn) async {
      final existing = await txn.query('products', columns: ['code'], where: 'code = ?', whereArgs: [p.code], limit: 1);
      final values = p.toRow();
      if (existing.isEmpty) {
        await txn.insert('products', values);
      } else {
        values.remove('code');
        await txn.update('products', values, where: 'code = ?', whereArgs: [p.code]);
      }
    });
  }

  Future<void> delete(String code) async {
    final db = await _db;
    await db.delete('products', where: 'code = ?', whereArgs: [code]);
  }

  /// Decrements stock by [qty] inside an existing transaction (used by
  /// billing). Does NOT go negative past zero's "allow negative" rule
  /// kme.py enforces via its FIFO/batch allocator -- Phase B's simple
  /// stock model just clamps at 0 and reports if that happened, so a
  /// sale can't silently invent stock. (FIFO batch allocation itself is
  /// explicitly deferred -- see the Billing module notes.)
  Future<bool> decrementStock(Transaction txn, String code, double qty) async {
    final rows = await txn.query('products', where: 'code = ?', whereArgs: [code], limit: 1);
    if (rows.isEmpty) return false;
    final current = (rows.first['stock'] as num).toDouble();
    final newStock = current - qty;
    await txn.update(
      'products',
      {'stock': newStock < 0 ? 0 : newStock},
      where: 'code = ?',
      whereArgs: [code],
    );
    return newStock >= 0;
  }

  /// Increments stock by [qty] inside an existing transaction (used by
  /// GRN/Purchases -- goods received add to stock). If the product code
  /// doesn't exist yet, creates a bare-bones row (price/purchase_price 0)
  /// so a vendor's new item can be received before it's been fully set up
  /// in Inventory -- mirrors kme.py's GRN flow, which can receive items
  /// not yet in `products` and backfills them.
  Future<void> incrementStock(
    Transaction txn,
    String code, {
    required String name,
    required double qty,
    required double rate,
  }) async {
    final rows = await txn.query('products', where: 'code = ?', whereArgs: [code], limit: 1);
    if (rows.isEmpty) {
      await txn.insert('products', {
        'code': code,
        'name': name,
        'price': rate,
        'purchase_price': rate,
        'stock': qty,
      });
      return;
    }
    final current = (rows.first['stock'] as num).toDouble();
    await txn.update(
      'products',
      {'stock': current + qty, 'purchase_price': rate},
      where: 'code = ?',
      whereArgs: [code],
    );
  }

  /// Creates a bare-bones `products` row if `code` doesn't exist yet,
  /// without touching stock/purchase_price arithmetic (that's the
  /// caller's job). Same "receive before fully set up" allowance as
  /// [incrementStock]'s own insert-if-missing branch.
  Future<void> ensureExists(Transaction txn, String code, {required String name, required double rate}) async {
    final rows = await txn.query('products', where: 'code = ?', whereArgs: [code], limit: 1);
    if (rows.isEmpty) {
      await txn.insert('products', {
        'code': code,
        'name': name,
        'price': rate,
        'purchase_price': rate,
        'stock': 0,
      });
    }
  }

  /// Ports kme.py's `kme_ensure_legacy_batch`: a product that already has
  /// flat `stock` but zero rows in `product_batches` (e.g. it was added
  /// directly from Inventory, or it predates FIFO batching being wired
  /// up) gets ONE "LEGACY" batch created from its current stock/
  /// purchase_price/price, so FIFO allocation has something to draw from
  /// without silently losing that stock. No-op if the product already
  /// has batches, or has zero/negative stock.
  Future<void> ensureLegacyBatch(Transaction txn, String code) async {
    final cntRow = await txn.rawQuery(
      'SELECT COUNT(*) AS c FROM product_batches WHERE product_id = ?',
      [code],
    );
    if (((cntRow.first['c'] as int?) ?? 0) > 0) return;
    final rows = await txn.query('products', where: 'code = ?', whereArgs: [code], limit: 1);
    if (rows.isEmpty) return;
    final stock = (rows.first['stock'] as num?)?.toDouble() ?? 0;
    if (stock <= 0) return;
    final buy = (rows.first['purchase_price'] as num?)?.toDouble() ?? 0;
    final sell = (rows.first['price'] as num?)?.toDouble() ?? 0;
    final today = DateTime.now();
    final todayStr =
        '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
    await txn.insert('product_batches', {
      'product_id': code,
      'grn_id': null,
      'grn_no': 'LEGACY',
      'batch_barcode': '',
      'purchase_date': todayStr,
      'purchase_rate': buy,
      'effective_rate': buy,
      'sales_rate': sell,
      'qty_in': stock,
      'bonus_qty': 0,
      'qty_remaining': stock,
      'note': 'Auto-migrated legacy stock',
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  /// Ports kme.py's `kme_sync_product_stock`: whenever a product has any
  /// batch rows at all, `products.stock` is a derived cache --
  /// recomputed as `SUM(product_batches.qty_remaining)`, clamped at 0 --
  /// never incremented/decremented directly. Call this after any batch
  /// insert/update (GRN receive, sale allocation, return) that touches
  /// `code`'s batches.
  Future<void> syncStockFromBatches(Transaction txn, String code) async {
    final row = await txn.rawQuery(
      'SELECT COUNT(*) AS n, COALESCE(SUM(qty_remaining),0) AS s FROM product_batches WHERE product_id = ?',
      [code],
    );
    final n = (row.first['n'] as int?) ?? 0;
    if (n <= 0) return;
    final sum = (row.first['s'] as num?)?.toDouble() ?? 0;
    await txn.update(
      'products',
      {'stock': sum < 0 ? 0 : sum},
      where: 'code = ?',
      whereArgs: [code],
    );
  }

  /// Ports kme.py's `kme_fifo_allocate`: oldest `purchase_date` first (tie
  /// broken by lowest `batch_id`), skipping batches whose `expiry_date`
  /// has already passed (no `allow_expired` admin-override path on
  /// mobile yet -- same honesty-about-scope as the rest of this port).
  /// Returns the allocations drawn plus any shortfall (`> 0` means the
  /// available batches couldn't fully cover `qtyNeeded`).
  Future<(List<BatchAllocation>, double)> fifoAllocate(
    Transaction txn,
    String code,
    double qtyNeeded,
  ) async {
    final allocs = <BatchAllocation>[];
    var need = qtyNeeded;
    if (need <= 0) return (allocs, 0.0);
    final rows = await txn.query(
      'product_batches',
      where: 'product_id = ? AND qty_remaining > 0',
      whereArgs: [code],
      orderBy: 'date(purchase_date) ASC, batch_id ASC',
    );
    final todayStr = DateTime.now().toIso8601String().substring(0, 10);
    for (final b in rows) {
      if (need <= 0.0001) break;
      final expiry = (b['expiry_date'] as String?) ?? '';
      if (expiry.isNotEmpty && expiry.substring(0, expiry.length < 10 ? expiry.length : 10).compareTo(todayStr) < 0) {
        continue; // expired batch -- not offered to FIFO without an admin override
      }
      final rem = (b['qty_remaining'] as num?)?.toDouble() ?? 0;
      if (rem <= 0) continue;
      final take = rem < need ? rem : need;
      if (take <= 0) continue;
      final eff = (b['effective_rate'] as num?)?.toDouble() ?? 0;
      final buy = (b['purchase_rate'] as num?)?.toDouble() ?? 0;
      allocs.add(BatchAllocation(
        batchId: b['batch_id'] as int,
        qty: take,
        purchaseRate: eff != 0 ? eff : buy,
        expiryDate: expiry,
      ));
      need -= take;
    }
    return (allocs, need < 0 ? 0.0 : need);
  }

  /// Decrements one batch's `qty_remaining` by `qty` (clamped at 0) --
  /// used after [fifoAllocate] draws from it for a sale.
  Future<void> consumeBatch(Transaction txn, int batchId, double qty) async {
    await txn.rawUpdate(
      'UPDATE product_batches SET qty_remaining = MAX(0, qty_remaining - ?) WHERE batch_id = ?',
      [qty, batchId],
    );
  }
}
