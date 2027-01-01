/// Generic structured document description -- a faithful port of
/// kme.py's own `doc_spec` dict shape (built by `kme_sale_to_doc_spec`
/// / `kme_grn_to_doc_spec` / etc, source ~line 22076 onward, and
/// rendered by the ONE shared renderer `kme_create_aligned_doc_pdf`,
/// source ~line 21297). Desktop deliberately separates "what the
/// document says" (the doc_spec) from "how it's drawn" (the renderer)
/// so every document type -- Invoice, Challan, Money Receipt, Mushak
/// 6.3 tax invoice, GRN, etc -- shares one layout engine. This port
/// keeps that same split: build a [DocSpec], hand it to the one PDF
/// renderer in doc_spec_pdf.dart.
///
/// SCOPE LIMIT: only the Invoice doc_spec (`kme_sale_to_doc_spec`'s
/// default branch) is built on mobile so far -- Challan, Money
/// Receipt and the Mushak 6.3 tax invoice are real desktop doc types
/// this port does not build yet. Because the renderer is generic,
/// adding them later is "write another `...ToDocSpec()` function",
/// not touching the renderer at all.
class DocInfoRow {
  final String leftLabel;
  final String leftValue;
  final String rightLabel;
  final String rightValue;
  const DocInfoRow(this.leftLabel, this.leftValue, this.rightLabel, this.rightValue);
}

enum DocColAlign { center, left, right }

class DocColumn {
  final String header;
  final double width;
  final DocColAlign align;
  const DocColumn(this.header, this.width, this.align);
}

class DocTotalLine {
  final String label;
  final String value;
  final bool highlight;
  const DocTotalLine(this.label, this.value, {this.highlight = false});
}

class DocSpec {
  final String company;
  final String subtitle;
  final String hotline;
  final String generated;
  final List<DocInfoRow> infoRows;
  final List<DocColumn> columns;
  final List<List<String>> tableRows;
  final int boldCol;
  final List<DocTotalLine> totals;
  final String summaryStrip;
  final String notesTitle;
  final List<String> notesLines;
  final List<String> signatures;

  const DocSpec({
    required this.company,
    required this.subtitle,
    this.hotline = '',
    required this.generated,
    this.infoRows = const [],
    this.columns = const [],
    this.tableRows = const [],
    this.boldCol = -1,
    this.totals = const [],
    this.summaryStrip = '',
    this.notesTitle = '',
    this.notesLines = const [],
    this.signatures = const [],
  });
}
