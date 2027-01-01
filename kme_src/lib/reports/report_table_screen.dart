import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../db/database_helper.dart';
import '../excel_io/xlsx_builder.dart';
import 'report_catalog.dart';
import 'report_pdf.dart';

/// One generic screen for every table-type report of the Reports Center:
/// date filter, search, summary line, a table whose header and data
/// columns share the same widths, vertical scrolling, row details, and
/// Excel / PDF export.
class ReportTableScreen extends StatefulWidget {
  final ReportDef def;
  const ReportTableScreen({super.key, required this.def});

  @override
  State<ReportTableScreen> createState() => _ReportTableScreenState();
}

class _ReportTableScreenState extends State<ReportTableScreen> {
  late DateTime _from;
  late DateTime _to;
  final _search = TextEditingController();
  List<List<String>> _rows = [];
  String _summary = '';
  bool _loading = true;
  String? _error;
  int _ms = 0;

  @override
  void initState() {
    super.initState();
    final n = DateTime.now();
    _to = DateTime(n.year, n.month, n.day);
    _from = _to.subtract(const Duration(days: 30));
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String _iso(DateTime d) => d.toIso8601String().substring(0, 10);

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final sw = Stopwatch()..start();
    try {
      final db = await DatabaseHelper.instance.database;
      final data = await widget.def.run!(db, _iso(_from), _iso(_to));
      if (!mounted) return;
      setState(() {
        _rows = data.rows;
        _summary = data.summary;
        _ms = sw.elapsedMilliseconds;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'রিপোর্ট লোড হয়নি: $e';
        _loading = false;
      });
    }
  }

  List<List<String>> get _shown {
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return _rows;
    return _rows.where((r) => r.join(' ').toLowerCase().contains(q)).toList();
  }

  Future<void> _pick(bool from) async {
    final d = await showDatePicker(
      context: context,
      initialDate: from ? _from : _to,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (d == null) return;
    setState(() {
      if (from) {
        _from = d;
        if (_from.isAfter(_to)) _to = d;
      } else {
        _to = d;
        if (_to.isBefore(_from)) _from = d;
      }
    });
    _load();
  }

  void _range(int days) {
    final n = DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    setState(() {
      _to = today;
      _from = days < 0 ? DateTime(2000) : today.subtract(Duration(days: days));
    });
    _load();
  }

  void _thisMonth() {
    final n = DateTime.now();
    setState(() {
      _from = DateTime(n.year, n.month, 1);
      _to = DateTime(n.year, n.month, n.day);
    });
    _load();
  }

  Object _cellValue(String s, bool right) {
    if (!right) return s;
    final v = double.tryParse(s.replaceAll(',', ''));
    return v ?? s;
  }

  Future<void> _excel() async {
    try {
      final cols = widget.def.cols;
      final bytes = buildXlsxBytes(
        sheetName: widget.def.title.length > 28 ? widget.def.title.substring(0, 28) : widget.def.title,
        headers: [for (final c in cols) c.label],
        rows: [
          for (final r in _shown)
            [for (var i = 0; i < cols.length; i++) _cellValue(r[i], cols[i].right)],
        ],
      );
      await SharePlus.instance.share(ShareParams(files: [
        XFile.fromData(bytes, name: '${widget.def.id}.xlsx', mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'),
      ]));
    } catch (e) {
      _snack('Excel ব্যর্থ: $e');
    }
  }

  Future<ReportPdfInput> _pdfInput() async {
    final db = await DatabaseHelper.instance.database;
    final rowsQ = await db.query('meta', where: 'key IN (?,?)', whereArgs: ['company_name', 'shop_phone']);
    final m = {for (final r in rowsQ) r['key'] as String: (r['value'] as String?) ?? ''};
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return ReportPdfInput(
      company: (m['company_name'] ?? '').trim().isEmpty ? 'KME POS' : m['company_name']!,
      hotline: m['shop_phone'] ?? '',
      title: widget.def.title,
      period: widget.def.hasDate ? '${_iso(_from)} to ${_iso(_to)}' : '',
      headers: [for (final c in widget.def.cols) c.label],
      right: [for (final c in widget.def.cols) c.right],
      rows: [for (final r in _shown) [for (final c in r) '$c']],
      summary: _summary,
      generated: '${n.year}-${two(n.month)}-${two(n.day)} ${two(n.hour)}:${two(n.minute)}:${two(n.second)}',
    );
  }

  /// kind: a4 | 80 | 58. share=true sends the PDF (WhatsApp etc.), false prints.
  Future<void> _pdf({String kind = 'a4', bool share = true}) async {
    try {
      final input = await _pdfInput();
      final bytes = kind == 'a4'
          ? await buildReportPdfA4(input)
          : await buildReportPdfThermal(input, mm58: kind == '58');
      final name = '${widget.def.id}${kind == 'a4' ? '' : '-${kind}mm'}.pdf';
      if (share) {
        await Printing.sharePdf(bytes: bytes, filename: name);
      } else {
        await Printing.layoutPdf(onLayout: (_) async => bytes, name: name);
      }
    } catch (e) {
      _snack('PDF ব্যর্থ: $e');
    }
  }

  Future<void> _pdfMenu() async {
    final pick = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final o in const [
              ['share-a4', 'PDF — A4 (WhatsApp / শেয়ার)'],
              ['share-80', 'PDF — Thermal 80mm (WhatsApp / শেয়ার)'],
              ['share-58', 'PDF — Thermal 58mm (WhatsApp / শেয়ার)'],
              ['print-a4', 'Print — A4'],
              ['print-80', 'Print — Thermal 80mm'],
              ['print-58', 'Print — Thermal 58mm'],
            ])
              ListTile(key: Key('rpt-${o[0]}'), title: Text(o[1]), onTap: () => Navigator.pop(ctx, o[0])),
          ]),
        ),
      ),
    );
    if (pick == null) return;
    final parts = pick.split('-');
    await _pdf(kind: parts[1], share: parts[0] == 'share');
  }

  void _snack(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  void _detail(List<String> row) {
    final cols = widget.def.cols;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.95,
        builder: (ctx, sc) => ListView(
          controller: sc,
          padding: const EdgeInsets.all(16),
          children: [
            Text(widget.def.title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const Divider(),
            for (var i = 0; i < cols.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 120, child: Text(cols[i].label, style: const TextStyle(color: Colors.black54))),
                  Expanded(child: SelectableText(row[i].isEmpty ? '-' : row[i])),
                ]),
              ),
          ],
        ),
      ),
    );
  }

  Widget _cell(RCol c, double scale, String text, {bool bold = false, Color? color}) {
    return SizedBox(
      width: c.width * scale,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Text(
          text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: c.right ? TextAlign.right : TextAlign.left,
          style: TextStyle(fontSize: 12, fontWeight: bold ? FontWeight.bold : FontWeight.normal, color: color),
        ),
      ),
    );
  }

  Widget _table() {
    final cols = widget.def.cols;
    final rows = _shown;
    final total = cols.fold<double>(0, (a, c) => a + c.width);
    return LayoutBuilder(builder: (ctx, cons) {
      final w = math.max(total, cons.maxWidth);
      final scale = w / total;
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: w,
          child: Column(children: [
            Container(
              height: 40,
              color: Theme.of(context).colorScheme.primary,
              child: Row(children: [for (final c in cols) _cell(c, scale, c.label, bold: true, color: Colors.white)]),
            ),
            Expanded(
              child: rows.isEmpty
                  ? const Center(child: Text('এই সময়ে কোনো ডেটা নেই'))
                  : ListView.builder(
                      itemCount: rows.length,
                      itemExtent: 44,
                      itemBuilder: (ctx, i) => InkWell(
                        onTap: () => _detail(rows[i]),
                        child: Container(
                          decoration: BoxDecoration(
                            color: i.isEven ? Colors.white : const Color(0xFFF3F6FB),
                            border: const Border(bottom: BorderSide(color: Color(0xFFE0E4EA))),
                          ),
                          alignment: Alignment.centerLeft,
                          child: Row(children: [for (var k = 0; k < cols.length; k++) _cell(cols[k], scale, rows[i][k])]),
                        ),
                      ),
                    ),
            ),
          ]),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final def = widget.def;
    final maxTop = MediaQuery.of(context).size.height * 0.4;
    return Scaffold(
      appBar: AppBar(
        title: Text(def.title, style: const TextStyle(fontSize: 16)),
        actions: [
          IconButton(tooltip: 'Excel', icon: const Icon(Icons.table_view), onPressed: _loading ? null : _excel),
          IconButton(tooltip: 'PDF', icon: const Icon(Icons.picture_as_pdf), onPressed: _loading ? null : _pdfMenu),
        ],
      ),
      body: Column(children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxTop),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (def.hasDate) ...[
                Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  OutlinedButton(onPressed: () => _pick(true), child: Text('From ${_iso(_from)}')),
                  OutlinedButton(onPressed: () => _pick(false), child: Text('To ${_iso(_to)}')),
                ]),
                Wrap(spacing: 6, children: [
                  ActionChip(label: const Text('Today'), onPressed: () => _range(0)),
                  ActionChip(label: const Text('7 days'), onPressed: () => _range(7)),
                  ActionChip(label: const Text('This month'), onPressed: _thisMonth),
                  ActionChip(label: const Text('30 days'), onPressed: () => _range(30)),
                  ActionChip(label: const Text('All time'), onPressed: () => _range(-1)),
                ]),
              ],
              const SizedBox(height: 4),
              TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  isDense: true,
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search in this report',
                  border: OutlineInputBorder(),
                ),
              ),
              if (_summary.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(_summary, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
                ),
              if (!_loading && _error == null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text('${_shown.length} rows • $_ms ms', style: const TextStyle(fontSize: 11, color: Colors.black45)),
                ),
            ]),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? SingleChildScrollView(padding: const EdgeInsets.all(16), child: Text(_error!, style: const TextStyle(color: Colors.red)))
                  : _table(),
        ),
      ]),
    );
  }
}
