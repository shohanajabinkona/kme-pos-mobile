import '../db/database_helper.dart';
import '../inventory/product_repository.dart';

/// What a scanned code turned out to be.
class ScanHit {
  final Product product;
  final String? serial; // set when the code was a serial number
  final int? batchId;
  const ScanHit(this.product, {this.serial, this.batchId});
}

/// Looks a scanned code up as: serial number (in stock) -> batch barcode ->
/// product primary barcode -> product code. Returns null if unknown.
class BarcodeResolver {
  Future<ScanHit?> resolve(String raw) async {
    final code = raw.trim();
    if (code.isEmpty) return null;
    final db = await DatabaseHelper.instance.database;
    Future<Product?> byCode(String c) async {
      final r = await db.query('products', where: 'code=?', whereArgs: [c], limit: 1);
      return r.isEmpty ? null : Product.fromRow(r.first);
    }

    final s = await db.query('product_serials', where: 'serial_no=? AND status=?', whereArgs: [code, 'IN_STOCK'], limit: 1);
    if (s.isNotEmpty) {
      final p = await byCode(s.first['product_id'] as String);
      if (p != null) return ScanHit(p, serial: code, batchId: s.first['batch_id'] as int?);
    }
    final b = await db.query('product_batches', where: 'batch_barcode=? AND qty_remaining>0', whereArgs: [code], limit: 1);
    if (b.isNotEmpty) {
      final p = await byCode(b.first['product_id'] as String);
      if (p != null) return ScanHit(p, batchId: b.first['batch_id'] as int?);
    }
    final pb = await db.query('products', where: 'primary_barcode=?', whereArgs: [code], limit: 1);
    if (pb.isNotEmpty) return ScanHit(Product.fromRow(pb.first));
    final p = await byCode(code);
    return p == null ? null : ScanHit(p);
  }
}
