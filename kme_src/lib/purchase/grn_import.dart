import 'dart:convert';
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

import '../db/database_helper.dart';
import '../excel_io/xlsx_builder.dart';
import 'grn_repository.dart';

/// One line read from a purchase file (Excel / CSV / PDF) before it becomes a GRN.
class ImportLine {
  String code, name;
  double qty, rate;
  int warrantyMonths;
  List<String> serials;
  bool known; // code matched an existing product
  String warning;
  ImportLine({this.code = '', required this.name, this.qty = 0, this.rate = 0, this.warrantyMonths = 0, this.serials = const [], this.known = false, this.warning = ''});
  double get total => double.parse((qty * rate).toStringAsFixed(2));
  bool get ok => warning.isEmpty && name.trim().isNotEmpty && qty > 0 && rate >= 0;
}

/// Reads a vendor bill. Excel/CSV go by column headings; PDF goes by text
/// lines ("Code  Item name  Qty  Rate  [Total]", with optional
/// "Serial: A1, A2" lines under an item and "12 months" warranty on the line).
class GrnImportParser {
  static const _h = {
    'code': ['code', 'product code', 'item code', 'sku', 'barcode'],
    'name': ['name', 'item', 'item name', 'product', 'product name', 'description', 'particulars'],
    'qty': ['qty', 'quantity', 'stock quantity', 'pcs', 'unit qty'],
    'rate': ['rate', 'price', 'cost', 'cost price', 'purchase price', 'buy price', 'unit price', 'purchase rate'],
    'wm': ['warranty', 'warranty months', 'warranty (months)', 'warranty month', 'warranty in months'],
    'wy': ['warranty years', 'warranty (years)'],
    'serial': ['serial', 'serials', 'serial no', 'serial no.', 'serial number', 'serial numbers', 'sn', 's/n', 'imei'],
  };

  static double _num(String s) => double.tryParse(s.replaceAll(',', '').replaceAll('৳', '').replaceAll('Tk', '').trim()) ?? 0;

  static List<String> splitSerials(String s) {
    var parts = s.split(RegExp(r'[,;\n\r|]+')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (parts.length == 1 && parts.first.contains(' ')) parts = parts.first.split(RegExp(r'\s+'));
    final seen = <String>{};
    return [for (final p in parts) if (seen.add(p)) p];
  }

  /// Table (first row = headings).
  static List<ImportLine> fromRows(List<List<String>> rows) {
    if (rows.length < 2) return [];
    final head = [for (final c in rows.first) c.trim().toLowerCase()];
    final idx = <String, int>{};
    _h.forEach((k, names) {
      for (var i = 0; i < head.length; i++) {
        if (names.contains(head[i]) && !idx.containsKey(k)) idx[k] = i;
      }
    });
    if (!idx.containsKey('name') && !idx.containsKey('code')) return [];
    String cell(List<String> r, String k) {
      final i = idx[k];
      return (i == null || i >= r.length) ? '' : r[i].trim();
    }

    final out = <ImportLine>[];
    for (final r in rows.skip(1)) {
      if (r.every((c) => c.trim().isEmpty)) continue;
      final code = cell(r, 'code');
      var name = cell(r, 'name');
      if (name.isEmpty) name = code;
      var wm = _num(cell(r, 'wm')).round();
      final wy = _num(cell(r, 'wy'));
      if (wm == 0 && wy > 0) wm = (wy * 12).round();
      final serials = splitSerials(cell(r, 'serial'));
      var qty = _num(cell(r, 'qty'));
      if (qty <= 0 && serials.isNotEmpty) qty = serials.length.toDouble();
      out.add(ImportLine(code: code, name: name, qty: qty, rate: _num(cell(r, 'rate')), warrantyMonths: wm, serials: serials));
    }
    return out;
  }

  static List<List<String>> csvRows(String text) {
    final rows = <List<String>>[];
    for (final line in const LineSplitter().convert(text)) {
      if (line.trim().isEmpty) continue;
      final cells = <String>[];
      final b = StringBuffer();
      var q = false;
      for (var i = 0; i < line.length; i++) {
        final ch = line[i];
        if (ch == '"') {
          if (q && i + 1 < line.length && line[i + 1] == '"') {
            b.write('"');
            i++;
          } else {
            q = !q;
          }
        } else if (ch == ',' && !q) {
          cells.add(b.toString());
          b.clear();
        } else {
          b.write(ch);
        }
      }
      cells.add(b.toString());
      rows.add(cells);
    }
    return rows;
  }

  static final _num3 = RegExp(r'^(.*?)\s+(-?\d[\d,]*(?:\.\d+)?)\s+(-?\d[\d,]*(?:\.\d+)?)(?:\s+(-?\d[\d,]*(?:\.\d+)?))?\s*$');
  static final _serialLine = RegExp(r'^(?:s\s*/?\s*n|serials?|serial\s*(?:no|number)s?\.?|imei)\s*[:\-]\s*(.+)$', caseSensitive: false);
  static final _warr = RegExp(r'\b(?:warranty\s*[:\-]?\s*)?(\d{1,3})\s*(months?|mos?|years?|yrs?)\b', caseSensitive: false);
  static const _skip = ['total', 'subtotal', 'sub total', 'grand total', 'discount', 'vat', 'tax', 'paid', 'due', 'balance', 'invoice', 'date', 'phone', 'address'];

  /// Free text (PDF).
  static List<ImportLine> fromText(String text) {
    final out = <ImportLine>[];
    for (var raw in const LineSplitter().convert(text)) {
      final line = raw.replaceAll('\t', '  ').trim();
      if (line.isEmpty) continue;
      final sm = _serialLine.firstMatch(line);
      if (sm != null) {
        if (out.isNotEmpty) {
          final more = splitSerials(sm.group(1)!);
          out.last.serials = [...{...out.last.serials, ...more}];
        }
        continue;
      }
      final low = line.toLowerCase();
      if (_skip.any((s) => low.startsWith(s))) continue;
      final m = _num3.firstMatch(line);
      if (m == null) continue;
      var left = m.group(1)!.trim();
      if (left.isEmpty || !RegExp(r'[A-Za-z\u0980-\u09FF]').hasMatch(left)) continue;
      final a = _num(m.group(2)!), b = _num(m.group(3)!);
      final c = m.group(4) == null ? null : _num(m.group(4)!);
      double qty = a, rate = b;
      if (c != null && (a * b - c).abs() > 1 && (a * c - b).abs() < 1) {
        // columns were qty, total, rate
        rate = c;
        qty = a;
      }
      var wm = 0;
      final wmatch = _warr.firstMatch(left);
      if (wmatch != null) {
        final n = int.parse(wmatch.group(1)!);
        wm = wmatch.group(2)!.toLowerCase().startsWith('y') ? n * 12 : n;
        left = left.replaceFirst(wmatch.group(0)!, '').replaceAll(RegExp(r'\s{2,}'), ' ').trim();
      }
      var code = '';
      final toks = left.split(RegExp(r'\s+'));
      if (toks.length >= 2 && RegExp(r'^[A-Za-z0-9][A-Za-z0-9\-_/.]*$').hasMatch(toks.first) && RegExp(r'\d').hasMatch(toks.first)) {
        code = toks.first;
        left = toks.skip(1).join(' ');
      }
      if (qty <= 0) continue;
      out.add(ImportLine(code: code, name: left, qty: qty, rate: rate, warrantyMonths: wm));
    }
    // a plain "1,2,3..." first column is a row number, not a product code
    if (out.length > 1 && [for (var i = 0; i < out.length; i++) out[i].code == '${i + 1}'].every((e) => e)) {
      for (final l in out) {
        l.code = '';
      }
    }
    return out;
  }

  /// Text of every page of a PDF (selectable text only -- a scanned image has none).
  static String pdfText(Uint8List bytes) {
    final doc = PdfDocument(inputBytes: bytes);
    try {
      final ex = PdfTextExtractor(doc);
      final lines = ex.extractTextLines();
      if (lines.isNotEmpty) {
        return lines.map((l) => l.wordCollection.map((w) => w.text).join(' ')).join('\n');
      }
      return ex.extractText(layoutText: true);
    } finally {
      doc.dispose();
    }
  }

  static List<ImportLine> fromFile(String fileName, Uint8List bytes) {
    final n = fileName.toLowerCase();
    if (n.endsWith('.pdf')) return fromText(pdfText(bytes));
    if (n.endsWith('.csv')) return fromRows(csvRows(utf8.decode(bytes, allowMalformed: true)));
    return fromRows(readXlsxRows(bytes));
  }
}

class GrnImportService {
  /// Matches codes against products, names for lines without a code, makes
  /// new codes (IMP-0001...) for unknown items, and flags problems per line.
  Future<void> resolve(List<ImportLine> lines) async {
    final db = await DatabaseHelper.instance.database;
    final byName = <String, String>{
      for (final r in await db.rawQuery('SELECT code, LOWER(TRIM(name)) n FROM products')) '${r['n']}': '${r['code']}'
    };
    final codes = {for (final r in await db.rawQuery('SELECT code FROM products')) '${r['code']}'};
    var next = (Sqflite.firstIntValue(await db.rawQuery("SELECT COUNT(*) FROM products WHERE code LIKE 'IMP-%'")) ?? 0) + 1;
    final batchCodes = <String>{};
    for (final l in lines) {
      l.warning = '';
      if (l.code.isEmpty) {
        final c = byName[l.name.trim().toLowerCase()];
        if (c != null) l.code = c;
      }
      if (l.code.isEmpty) {
        String c;
        do {
          c = 'IMP-${(next++).toString().padLeft(4, '0')}';
        } while (codes.contains(c) || batchCodes.contains(c));
        l.code = c;
      }
      l.known = codes.contains(l.code);
      batchCodes.add(l.code);
      if (l.qty <= 0) l.warning = 'পরিমাণ নেই';
      if (l.rate <= 0 && l.warning.isEmpty) l.warning = 'ক্রয় রেট নেই';
      if (l.serials.isNotEmpty && l.serials.length != l.qty.round() && l.warning.isEmpty) {
        l.warning = 'সিরিয়াল ${l.serials.length} টি কিন্তু পরিমাণ ${l.qty.toStringAsFixed(0)}';
      }
    }
    final seen = <String, int>{};
    for (var i = 0; i < lines.length; i++) {
      for (final s in lines[i].serials) {
        if (seen.containsKey(s) && lines[i].warning.isEmpty) lines[i].warning = 'সিরিয়াল $s ফাইলে দুবার';
        seen[s] = i;
      }
    }
    final all = seen.keys.toList();
    for (var i = 0; i < all.length; i += 500) {
      final part = all.sublist(i, i + 500 > all.length ? all.length : i + 500);
      final rows = await db.rawQuery('SELECT serial_no FROM product_serials WHERE serial_no IN (${List.filled(part.length, '?').join(',')})', part);
      for (final r in rows) {
        final li = seen['${r['serial_no']}']!;
        if (lines[li].warning.isEmpty) lines[li].warning = 'সিরিয়াল ${r['serial_no']} আগে থেকেই আছে';
      }
    }
  }

  /// Saves the GRN. Lines with a warning are NOT silently skipped: the
  /// caller must remove or fix them first.
  Future<GrnResult> save({
    required List<ImportLine> lines,
    required String vendor,
    String phone = '',
    String invoiceNo = '',
    double paid = 0,
    String method = 'Cash',
  }) async {
    if (vendor.trim().isEmpty) throw 'ভেন্ডরের নাম দিন।';
    if (lines.isEmpty) throw 'কোনো আইটেম নেই।';
    await resolve(lines);
    final bad = lines.where((l) => !l.ok).toList();
    if (bad.isNotEmpty) throw '${bad.first.name}: ${bad.first.warning.isEmpty ? 'তথ্য ঠিক নেই' : bad.first.warning} — ঠিক করুন বা সারিটি বাদ দিন।';
    final total = lines.fold<double>(0, (a, l) => a + l.total);
    if (paid < 0 || paid > total + 0.01) throw 'পরিশোধ ${paid.toStringAsFixed(2)} বিলের (${total.toStringAsFixed(2)}) বেশি হতে পারে না।';
    return GrnRepository().save(
      vendorName: vendor.trim(),
      vendorPhone: phone.trim(),
      invoiceNo: invoiceNo.trim(),
      challanNo: '',
      lines: [
        for (final l in lines)
          GrnCartLine(code: l.code, name: l.name, qty: l.qty, rate: l.rate, warrantyMonths: l.warrantyMonths, serials: l.serials),
      ],
      discount: 0,
      paidAmount: paid,
      payMethod: paid > 0 ? method : 'Due',
      source: 'IMPORT',
    );
  }
}
