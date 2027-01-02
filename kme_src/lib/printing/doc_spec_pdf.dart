import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'doc_spec.dart';

/// Renders a [DocSpec] to a PDF document, in one of two page formats --
/// both built from the SAME DocSpec, exactly mirroring how desktop's
/// one `kme_create_aligned_doc_pdf(doc_spec, path, fmt)` renders either
/// "a4" (595.28 x 841.89pt / A4 portrait) or "pos" (226.8pt / 80mm
/// thermal-roll width) from identical input data.
///
/// SCOPE NOTE: desktop also has a from-scratch raw ESC/POS byte path
/// (`kme_print_thermal_raw`, source ~line 20962) for drivers-less
/// thermal printers that can't accept a PDF at all. This port instead
/// always produces a PDF -- even for the 80mm "thermal" format -- and
/// hands it to Android's own print framework via the `printing`
/// package, which already knows how to talk to any printer with an
/// installed Android print service (most receipt printers sold with
/// Android POS apps ship one). A raw-socket/Bluetooth ESC/POS path for
/// a print-service-less thermal printer is a separate, hardware-
/// specific follow-on, not built here.
// PdfColor.fromInt() is a factory with a computed body, not a const
// constructor, so these are `final`, not `const`.
final _navy = PdfColor.fromInt(0xFF004080);
final _lightBlue = PdfColor.fromInt(0xFFF4F7FB);
final _borderBlue = PdfColor.fromInt(0xFFB8C9DC);
final _zebra = PdfColor.fromInt(0xFFF7F9FC);
final _highlightBg = PdfColor.fromInt(0xFFEBF1F9);

pw.TextAlign _textAlign(DocColAlign a) {
  switch (a) {
    case DocColAlign.center:
      return pw.TextAlign.center;
    case DocColAlign.right:
      return pw.TextAlign.right;
    case DocColAlign.left:
      return pw.TextAlign.left;
  }
}

/// Builds the header banner, metadata grid, item table, totals,
/// summary strip, notes and signature lines -- shared by both page
/// formats, each just wrapping it in a different page width/margin.
List<pw.Widget> _buildBody(DocSpec spec, {required bool compact}) {
  final titleSize = compact ? 10.0 : 15.0;
  final subtitleSize = compact ? 8.5 : 10.0;
  final labelSize = compact ? 7.0 : 8.8;
  final cellSize = compact ? 7.0 : 8.5;

  final widgets = <pw.Widget>[
    // --- Header banner (navy, matches desktop's #004080 banner) ---
    pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.symmetric(vertical: 8, horizontal: 6),
      color: _navy,
      child: pw.Column(
        children: [
          pw.Text(spec.company, style: pw.TextStyle(color: PdfColors.white, fontSize: titleSize, fontWeight: pw.FontWeight.bold), textAlign: pw.TextAlign.center),
          pw.SizedBox(height: 3),
          pw.Text(spec.subtitle, style: pw.TextStyle(color: PdfColors.white, fontSize: subtitleSize, fontWeight: pw.FontWeight.bold), textAlign: pw.TextAlign.center),
          pw.SizedBox(height: 3),
          pw.Text(
            'Generated: ${spec.generated}' + (spec.hotline.isNotEmpty ? '  |  Mobile: ${spec.hotline}' : ''),
            style: pw.TextStyle(color: PdfColor.fromInt(0xFFE0ECFB), fontSize: compact ? 6.8 : 8.0),
            textAlign: pw.TextAlign.center,
          ),
        ],
      ),
    ),
    pw.SizedBox(height: 8),
  ];

  // --- 2-column metadata info grid ---
  for (final row in spec.infoRows) {
    widgets.add(
      pw.Container(
        decoration: pw.BoxDecoration(color: _lightBlue, border: pw.Border.all(color: _borderBlue, width: 0.6)),
        padding: const pw.EdgeInsets.symmetric(vertical: 4, horizontal: 6),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.RichText(
                text: pw.TextSpan(children: [
                  pw.TextSpan(text: '${row.leftLabel} ', style: pw.TextStyle(fontSize: labelSize, fontWeight: pw.FontWeight.bold)),
                  pw.TextSpan(text: row.leftValue, style: pw.TextStyle(fontSize: labelSize)),
                ]),
              ),
            ),
            pw.SizedBox(width: 8),
            pw.Expanded(
              child: pw.RichText(
                text: pw.TextSpan(children: [
                  pw.TextSpan(text: '${row.rightLabel} ', style: pw.TextStyle(fontSize: labelSize, fontWeight: pw.FontWeight.bold)),
                  pw.TextSpan(text: row.rightValue, style: pw.TextStyle(fontSize: labelSize)),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }
  if (spec.infoRows.isNotEmpty) widgets.add(pw.SizedBox(height: 8));

  // --- Item table (navy header, zebra rows) ---
  if (spec.columns.isNotEmpty) {
    final sumW = spec.columns.fold<double>(0, (s, c) => s + c.width);
    final colWidths = <int, pw.TableColumnWidth>{
      for (var i = 0; i < spec.columns.length; i++) i: pw.FlexColumnWidth(spec.columns[i].width / sumW),
    };

    final headerRow = pw.TableRow(
      decoration: pw.BoxDecoration(color: _navy),
      children: spec.columns
          .map((c) => pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 4, horizontal: 3),
                child: pw.Text(c.header, style: pw.TextStyle(color: PdfColors.white, fontSize: labelSize, fontWeight: pw.FontWeight.bold), textAlign: _textAlign(c.align)),
              ))
          .toList(),
    );

    final dataRows = <pw.TableRow>[];
    for (var r = 0; r < spec.tableRows.length; r++) {
      final row = spec.tableRows[r];
      dataRows.add(pw.TableRow(
        decoration: pw.BoxDecoration(color: r.isOdd ? _zebra : PdfColors.white),
        children: List.generate(spec.columns.length, (ci) {
          final val = ci < row.length ? row[ci] : '';
          final isBold = ci == spec.boldCol;
          return pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 3, horizontal: 3),
            child: pw.Text(
              val,
              style: pw.TextStyle(fontSize: cellSize, fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal),
              textAlign: _textAlign(spec.columns[ci].align),
            ),
          );
        }),
      ));
    }

    widgets.add(pw.Table(
      columnWidths: colWidths,
      border: pw.TableBorder.all(color: _borderBlue, width: 0.4),
      children: [headerRow, ...dataRows],
    ));
    widgets.add(pw.SizedBox(height: 8));
  }

  // --- Totals block (last/highlighted line gets a tinted background) ---
  for (final t in spec.totals) {
    widgets.add(
      pw.Container(
        width: double.infinity,
        color: t.highlight ? _highlightBg : null,
        padding: const pw.EdgeInsets.symmetric(vertical: 2, horizontal: 4),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.end,
          children: [
            pw.Text(t.label, style: pw.TextStyle(fontSize: cellSize + 0.3, fontWeight: t.highlight ? pw.FontWeight.bold : pw.FontWeight.normal)),
            pw.SizedBox(width: 6),
            pw.Text(t.value, style: pw.TextStyle(fontSize: cellSize + 0.3, fontWeight: t.highlight ? pw.FontWeight.bold : pw.FontWeight.normal)),
          ],
        ),
      ),
    );
  }

  if (spec.summaryStrip.isNotEmpty) {
    widgets.add(pw.SizedBox(height: 6));
    widgets.add(pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.symmetric(vertical: 3),
      decoration: pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(color: _borderBlue, width: 0.6), bottom: pw.BorderSide(color: _borderBlue, width: 0.6))),
      child: pw.Text(spec.summaryStrip, style: pw.TextStyle(fontSize: cellSize, fontWeight: pw.FontWeight.bold)),
    ));
  }

  if (spec.notesLines.isNotEmpty) {
    widgets.add(pw.SizedBox(height: 8));
    if (spec.notesTitle.isNotEmpty) {
      widgets.add(pw.Text(spec.notesTitle, style: pw.TextStyle(fontSize: cellSize, fontWeight: pw.FontWeight.bold)));
    }
    for (final n in spec.notesLines) {
      widgets.add(pw.Text(n, style: pw.TextStyle(fontSize: cellSize - 0.5)));
    }
  }

  if (spec.signatures.isNotEmpty) {
    widgets.add(pw.SizedBox(height: compact ? 18 : 30));
    if (compact) {
      for (final s in spec.signatures) {
        widgets.add(pw.Column(children: [
          pw.Container(width: double.infinity, height: 0.6, color: PdfColors.black),
          pw.SizedBox(height: 2),
          pw.Text(s, style: const pw.TextStyle(fontSize: 6.8), textAlign: pw.TextAlign.center),
          pw.SizedBox(height: 10),
        ]));
      }
    } else {
      widgets.add(pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: spec.signatures
            .map((s) => pw.Column(children: [
                  pw.Container(width: 140, height: 0.6, color: PdfColors.black),
                  pw.SizedBox(height: 3),
                  pw.Text(s, style: const pw.TextStyle(fontSize: 8.5)),
                ]))
            .toList(),
      ));
    }
  }

  return widgets;
}

/// A4 portrait page (595.28 x 841.89pt), 42pt margins -- same geometry
/// as desktop's own A4 branch.
Future<Uint8List> buildDocSpecPdfA4(DocSpec spec) async {
  final doc = pw.Document();
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(42),
    build: (context) => _buildBody(spec, compact: false),
  ));
  return doc.save();
}

/// 80mm thermal-roll-width page (226.8pt wide, same as desktop's "pos"
/// format), auto height so nothing is cut off.
Future<Uint8List> buildDocSpecPdfThermal(DocSpec spec) async {
  final doc = pw.Document();
  // A tall, fixed-height page at 80mm width (same width desktop's own
  // "pos" format uses, 226.8pt). There is no true "infinite roll"
  // concept in a static PDF page -- desktop itself computes an exact
  // `ph` from its own block heights before writing the file (source
  // ~line 21402); MultiPage does the equivalent job for us by only
  // spilling onto a second page if the content actually overflows this
  // generous height, which a single invoice/receipt never will.
  const pageFormat = PdfPageFormat(80 * PdfPageFormat.mm, 2000);
  doc.addPage(pw.MultiPage(
    pageFormat: pageFormat,
    margin: const pw.EdgeInsets.all(8),
    build: (context) => _buildBody(spec, compact: true),
  ));
  return doc.save();
}

/// Several documents in ONE pdf (one invoice after another), A4 or 80mm.
Future<Uint8List> buildDocSpecsPdf(List<DocSpec> specs, {bool thermal = false}) async {
  final doc = pw.Document();
  for (final spec in specs) {
    doc.addPage(pw.MultiPage(
      pageFormat: thermal ? const PdfPageFormat(80 * PdfPageFormat.mm, 2000) : PdfPageFormat.a4,
      margin: pw.EdgeInsets.all(thermal ? 8 : 42),
      build: (context) => _buildBody(spec, compact: thermal),
    ));
  }
  return doc.save();
}
