import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Report PDFs in the desktop's two looks.
///  * A4  = desktop `create_table_pdf`: navy (#004080) banner with company,
///    title and "Generated" line, navy header row with white bold centered
///    headings, grid lines, numbers right-aligned, landscape when the
///    headings do not fit portrait, summary under the table, page numbers.
///  * Thermal = desktop `_thermal_pdf`: receipt blocks, one block per row
///    ("code name" then "a | b | c"), company in capitals, dashes, summary.
///    80 mm = 226 pt wide, 58 mm = 164 pt wide.
final _navy = PdfColor.fromInt(0xFF004080);
final _grid = PdfColor.fromInt(0xFF336BA6);
final _zebra = PdfColor.fromInt(0xFFF7F9FC);
final _metaBlue = PdfColor.fromInt(0xFFE0EDFC);

class ReportPdfInput {
  final String company;
  final String hotline;
  final String title;
  final String period;
  final List<String> headers;
  final List<bool> right;
  final List<List<String>> rows;
  final String summary;
  final String generated;
  const ReportPdfInput({
    required this.company,
    required this.hotline,
    required this.title,
    required this.headers,
    required this.right,
    required this.rows,
    required this.summary,
    required this.generated,
    this.period = '',
  });
}

/// Portrait is kept unless the headings alone need more than the page
/// width (desktop: `nat_total > portrait_usable`, or 7+ columns past 90%).
bool reportNeedsLandscape(List<String> headers, {double fontSize = 8.5}) {
  const usable = 595.0 - 2 * 32.0;
  var nat = 0.0;
  for (final h in headers) {
    final w = h.length * fontSize * 0.58 + 10;
    nat += w < 40 ? 40 : w;
  }
  return nat > usable || (headers.length >= 7 && nat > usable * 0.90);
}

Future<Uint8List> buildReportPdfA4(ReportPdfInput r) async {
  final landscape = reportNeedsLandscape(r.headers);
  final fmt = landscape ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;
  final fs = r.headers.length > 9 ? 6.5 : (r.headers.length > 6 ? 7.5 : 8.5);
  final doc = pw.Document();
  final meta = [if (r.hotline.isNotEmpty) 'Hotline: ${r.hotline}', 'Generated: ${r.generated}'].join('  |  ');
  pw.Widget banner() => pw.Container(
        width: double.infinity,
        height: 46,
        color: _navy,
        padding: const pw.EdgeInsets.symmetric(vertical: 5),
        child: pw.Column(mainAxisAlignment: pw.MainAxisAlignment.center, children: [
          pw.Text(r.company.toUpperCase(), style: pw.TextStyle(color: PdfColors.white, fontSize: 14, fontWeight: pw.FontWeight.bold)),
          pw.Text(r.period.isEmpty ? r.title : '${r.title}   (${r.period})',
              style: pw.TextStyle(color: PdfColors.white, fontSize: 10, fontWeight: pw.FontWeight.bold)),
          pw.Text(meta, style: pw.TextStyle(color: _metaBlue, fontSize: 7.8)),
        ]),
      );
  doc.addPage(pw.MultiPage(
    pageFormat: fmt,
    margin: const pw.EdgeInsets.all(32),
    header: (_) => pw.Column(children: [banner(), pw.SizedBox(height: 8)]),
    footer: (c) => pw.Align(
      alignment: pw.Alignment.centerRight,
      child: pw.Text('Page ${c.pageNumber} / ${c.pagesCount}', style: const pw.TextStyle(fontSize: 7.5)),
    ),
    build: (_) => [
      pw.TableHelper.fromTextArray(
        headers: r.headers,
        data: r.rows,
        border: pw.TableBorder.all(color: _grid, width: 0.4),
        headerStyle: pw.TextStyle(fontSize: fs, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
        headerDecoration: pw.BoxDecoration(color: _navy),
        headerAlignments: {for (var i = 0; i < r.headers.length; i++) i: pw.Alignment.center},
        cellStyle: pw.TextStyle(fontSize: fs),
        cellAlignments: {
          for (var i = 0; i < r.headers.length; i++) i: r.right[i] ? pw.Alignment.centerRight : pw.Alignment.centerLeft,
        },
        oddRowDecoration: pw.BoxDecoration(color: _zebra),
        cellPadding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 2.5),
      ),
      if (r.summary.isNotEmpty) ...[
        pw.SizedBox(height: 8),
        pw.Text(r.summary, style: pw.TextStyle(fontSize: fs + 0.5, fontWeight: pw.FontWeight.bold)),
      ],
    ],
  ));
  return doc.save();
}

/// The receipt-block text, kept separate so it can be tested.
List<String> reportThermalLines(ReportPdfInput r, {required int maxChars}) {
  List<String> wrap(String s, int n) {
    final out = <String>[];
    var t = s;
    while (t.length > n) {
      var cut = t.lastIndexOf(' ', n);
      if (cut < n ~/ 2) cut = n;
      out.add(t.substring(0, cut).trimRight());
      t = t.substring(cut).trimLeft();
    }
    out.add(t);
    return out;
  }

  final dash = '-' * (maxChars < 44 ? maxChars : 44);
  final L = <String>[r.company.toUpperCase(), '', r.title, if (r.period.isNotEmpty) r.period, dash];
  for (final row in r.rows) {
    final code = row.isNotEmpty ? row[0] : '';
    final name = row.length > 1 ? row[1] : '';
    final rest = row.length > 2 ? row.sublist(2).where((x) => x.isNotEmpty).toList() : <String>[];
    L.addAll(wrap('$code $name'.trim(), maxChars));
    if (rest.isNotEmpty) L.addAll(wrap('   ${rest.join(' | ')}', maxChars));
    L.add('');
  }
  if (r.summary.isNotEmpty) {
    L.add(dash);
    L.addAll(wrap(r.summary, maxChars));
  }
  return L;
}

Future<Uint8List> buildReportPdfThermal(ReportPdfInput r, {bool mm58 = false}) async {
  final w = mm58 ? 164.0 : 226.0;
  const fs = 7.0;
  const margin = 8.0;
  final maxChars = ((w - 2 * margin) / (fs * 0.6)).floor();
  final lines = reportThermalLines(r, maxChars: maxChars < 20 ? 20 : maxChars);
  final doc = pw.Document();
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat(w, 600, marginAll: margin),
    build: (_) => [
      for (final l in lines) pw.Text(l, style: pw.TextStyle(font: pw.Font.courier(), fontSize: fs)),
    ],
  ));
  return doc.save();
}
