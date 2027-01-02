import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../db/database_helper.dart';
import '../purchase/grn_repository.dart';
import 'product_header_map.dart';

import 'xlsx_builder.dart';

/// Bulk product import/export via Excel -- a bounded port of desktop's
/// "All-in-One Product & Purchase" import (`download_product_template`
/// / the stock-import handler, source ~line 8150-8200+).
///
/// SCOPE LIMIT: desktop's "All-in-One" template does much more than
/// upsert a product row -- per row, it can ALSO create a vendor, a
/// GRN (purchase document), a GRN payment split across cash/bank, and
/// a product warranty, all from one spreadsheet. That's a genuinely
/// bigger feature (it has to decide when to group rows into one GRN
/// per vendor, post GL for each GRN/payment, etc) and is not built
/// here. This v1 covers the simple, very common case: a plain product
/// price/stock list -- Code, Name, Sell Price, Cost Price, Stock --
/// upserted straight into `products` (same `ProductRepository.upsert`
/// every other screen uses, so FIFO/batch costing for anything
/// ALREADY in stock is untouched; this only sets the base product
/// record, not a new purchase batch). Vendor/GRN/payment/warranty
/// bulk-creation from a spreadsheet is a separate, larger follow-on.
class ProductImportScreen extends StatefulWidget {
  const ProductImportScreen({super.key});

  @override
  State<ProductImportScreen> createState() => _ProductImportScreenState();
}

class _ProductImportScreenState extends State<ProductImportScreen> {
  bool _busy = false;
  String? _message;

  Future<void> _run(Future<String> Function() action) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final msg = await action();
      if (mounted) setState(() => _message = msg);
    } catch (e) {
      if (mounted) setState(() => _message = 'ব্যর্থ: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String> _downloadTemplate() async {
    final bytes = buildXlsxBytes(
      sheetName: 'Products',
      headers: const ['Product Code', 'Item Name', 'UOM', 'Sell Price', 'Cost Price', 'Stock Quantity', 'Vendor Name', 'Purchase Date', 'Paid Amount', 'Payment Method', 'Warranty Start Date', 'Warranty Months'],
      rows: const [
        ['201', 'Cat6 UTP Network Cable 305M Roll', 'roll', 8500.0, 7200.0, 15, 'ABC Traders', '2026-12-01', 50000, 'Cash', '2026-12-01', 12],
        ['202', 'Hikvision 2MP Dome IP Camera', 'pcs', 2600.0, 2150.0, 30, 'ABC Traders', '2026-12-01', 20000, 'Bank', '2026-12-01', 24],
      ],
    );
    await SharePlus.instance.share(
      ShareParams(files: [XFile.fromData(bytes, name: 'Product_Import_Template.xlsx', mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')]),
    );
    return 'টেমপ্লেট শেয়ার করা হয়েছে।';
  }

  Future<String> _pickAndImport() async {
    // file_picker v12 made pickFiles() a static method on FilePicker
    // (no more `.platform`) returning the file list directly -- an
    // empty list means the user cancelled, there is no nullable
    // FilePickerResult wrapper anymore. The in-memory `bytes`/`withData`
    // API also churned across recent versions, so rather than chase
    // that we read the picked file straight off disk via its `path`
    // (always available on Android, which is this app's only target
    // platform) using plain dart:io -- simpler and more stable.
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx'],
    );
    if (files.isEmpty || files.first.path == null) {
      return 'কোনো ফাইল বাছা হয়নি।';
    }
    final bytes = await File(files.first.path!).readAsBytes();
    final rows = readXlsxRows(bytes);
    if (rows.length < 2) return 'ফাইলে কোনো ডেটা পাওয়া যায়নি (শুধু হেডার বা খালি)।';

    final map = mapProductHeaders(rows.first);
    if (!map.containsKey('code') || !map.containsKey('name')) {
      return 'হেডিং মেলেনি: অন্তত Code আর Name কলাম লাগবে। পাওয়া গেছে: ${rows.first.join(', ')}';
    }
    String cell(List<String> r, String k) {
      final i = map[k];
      return (i == null || i >= r.length) ? '' : r[i].trim();
    }

    final db = await DatabaseHelper.instance.database;
    final today = DateTime.now().toIso8601String().substring(0, 10);
    var imported = 0, skipped = 0, withWarranty = 0;
    // (vendor|date) -> lines/paid, turned into real GRNs afterwards so
    // vendor ledger, payable, warranty records and GL all follow.
    final groups = <String, _Grp>{};
    await db.transaction((txn) async {
      for (final r in rows.skip(1)) {
        final code = cell(r, 'code'), name = cell(r, 'name');
        if (code.isEmpty || name.isEmpty) {
          skipped++;
          continue;
        }
        final price = double.tryParse(cell(r, 'sell_price')) ?? 0.0;
        final cost = double.tryParse(cell(r, 'buy_price')) ?? 0.0;
        final stock = (double.tryParse(cell(r, 'stock')) ?? 0.0).round();
        final uom = cell(r, 'uom').isEmpty ? 'pcs' : cell(r, 'uom');
        final vendor = cell(r, 'vendor');
        final pdate = _date(cell(r, 'purchase_date'), today);
        var wm = (double.tryParse(cell(r, 'warranty_months')) ?? 0).round();
        final wy = double.tryParse(cell(r, 'warranty_years')) ?? 0;
        if (wm == 0 && wy > 0) wm = (wy * 12).round();
        var ws = _date(cell(r, 'warranty_start'), '');
        var we = _date(cell(r, 'warranty_end'), '');
        if (ws.isEmpty && (wm > 0 || we.isNotEmpty)) ws = pdate;
        if (we.isEmpty && wm > 0) {
          final d = DateTime.tryParse(ws);
          if (d != null) we = DateTime(d.year, d.month + wm, d.day).toIso8601String().substring(0, 10);
        }
        if (wm > 0 || we.isNotEmpty) withWarranty++;
        final viaGrn = vendor.isNotEmpty && stock > 0;
        final old = await txn.query('products', columns: ['stock'], where: 'code=?', whereArgs: [code]);
        final row = {
          'name': name,
          'price': price,
          'purchase_price': cost,
          'uom': uom,
          'warranty_start': ws,
          'warranty_months': wm,
          'warranty_end': we,
        };
        var addQty = viaGrn ? 0 : stock;
        if (old.isEmpty) {
          await txn.insert('products', {'code': code, 'stock': addQty, ...row});
        } else {
          final cur = (old.first['stock'] as num).toInt();
          addQty = viaGrn ? 0 : (stock > cur ? stock - cur : 0);
          await txn.update('products', {'stock': cur + addQty, ...row}, where: 'code=?', whereArgs: [code]);
        }
        if (addQty > 0) {
          await txn.insert('product_batches', {
            'product_id': code,
            'grn_no': 'IMPORT',
            'purchase_date': pdate,
            'purchase_rate': cost,
            'effective_rate': cost,
            'sales_rate': price,
            'qty_in': addQty,
            'qty_remaining': addQty,
            'warranty_start': ws,
            'warranty_months': wm,
            'warranty_end': we,
            'created_at': today,
          });
        }
        if (viaGrn) {
          final g = groups.putIfAbsent('$vendor|$pdate', () => _Grp(vendor, pdate));
          g.lines.add(GrnCartLine(code: code, name: name, qty: stock.toDouble(), rate: cost, warrantyMonths: wm, warrantyStart: ws));
          g.paid += double.tryParse(cell(r, 'paid_amount')) ?? 0;
          final pm = cell(r, 'payment_method');
          if (pm.isNotEmpty) g.method = pm;
        }
        imported++;
      }
    });
    var grns = 0;
    for (final g in groups.values) {
      final total = g.lines.fold<double>(0, (t, l) => t + l.total);
      await GrnRepository().save(
        vendorName: g.vendor,
        vendorPhone: '',
        invoiceNo: '',
        challanNo: '',
        lines: g.lines,
        discount: 0,
        paidAmount: g.paid > total ? total : g.paid,
        date: g.date,
        payMethod: g.method,
        source: 'IMPORT',
      );
      grns++;
    }
    return '✅ $imported টি পণ্য ইমপোর্ট/আপডেট ($withWarranty টিতে ওয়ারেন্টি), $grns টি GRN তৈরি।' +
        (skipped > 0 ? ' ($skipped টি সারি বাদ)' : '');
  }

  /// Accepts yyyy-mm-dd(...), dd/mm/yyyy, or an Excel serial number.
  static String _date(String v, String fallback) {
    v = v.trim();
    if (v.isEmpty) return fallback;
    final iso = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(v);
    if (iso != null) return '${iso[1]}-${iso[2]!.padLeft(2, '0')}-${iso[3]!.padLeft(2, '0')}';
    final dmy = RegExp(r'^(\d{1,2})[/.-](\d{1,2})[/.-](\d{4})').firstMatch(v);
    if (dmy != null) return '${dmy[3]}-${dmy[2]!.padLeft(2, '0')}-${dmy[1]!.padLeft(2, '0')}';
    final n = double.tryParse(v);
    if (n != null && n > 20000) {
      return DateTime(1899, 12, 30).add(Duration(days: n.floor())).toIso8601String().substring(0, 10);
    }
    return fallback;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Product Import / Export (Excel)')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton.icon(
              onPressed: _busy ? null : () => _run(_downloadTemplate),
              icon: const Icon(Icons.download),
              label: const Text('Download Sample Template'),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _busy ? null : () => _run(_pickAndImport),
              icon: const Icon(Icons.upload_file),
              label: const Text('Pick .xlsx & Import Products'),
            ),
            if (_busy) ...[
              const SizedBox(height: 16),
              const Center(child: CircularProgressIndicator()),
            ],
            if (_message != null) ...[
              const SizedBox(height: 16),
              Text(_message!),
            ],
          ],
        ),
      ),
    );
  }
}

class _Grp {
  final String vendor;
  final String date;
  final List<GrnCartLine> lines = [];
  double paid = 0;
  String method = '';
  _Grp(this.vendor, this.date);
}
