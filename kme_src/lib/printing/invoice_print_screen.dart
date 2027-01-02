import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import 'dart:io';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';

import 'bill_finder.dart';
import 'doc_spec_pdf.dart';
import 'sale_doc_spec.dart';

/// Lets the user pull up any saved invoice by bill_no and print it --
/// A4 (full page) or 80mm thermal-width -- share it as a PDF, or just
/// preview it, mirroring desktop's "Invoice preview খোলে: A4 বা
/// Thermal বেছে Direct Print, Save PDF" flow (source ~line 37201).
///
/// SCOPE LIMIT: only the Invoice document is wired up here. Desktop's
/// Challan / Money Receipt / Mushak 6.3 tax invoice doc types are not
/// built on mobile yet (see the SCOPE LIMIT note on [DocSpec]) -- this
/// screen only ever asks for a sale's bill_no.
Future<void> invoicePrintA4(String billNo) async {
  final spec = await buildInvoiceDocSpec(billNo);
  await Printing.layoutPdf(name: 'Invoice-$billNo-A4', onLayout: (_) => buildDocSpecPdfA4(spec));
}

Future<void> invoicePrintThermal(String billNo) async {
  final spec = await buildInvoiceDocSpec(billNo);
  await Printing.layoutPdf(name: 'Invoice-$billNo-Thermal', onLayout: (_) => buildDocSpecPdfThermal(spec));
}

/// Saves the invoice as a PDF and opens the share sheet (WhatsApp, Drive, files...).
Future<void> invoiceSharePdf(String billNo, {bool thermal = false}) async {
  final spec = await buildInvoiceDocSpec(billNo);
  final bytes = thermal ? await buildDocSpecPdfThermal(spec) : await buildDocSpecPdfA4(spec);
  await Printing.sharePdf(bytes: bytes, filename: 'Invoice-$billNo${thermal ? '-80mm' : ''}.pdf');
}

class InvoicePrintScreen extends StatefulWidget {
  const InvoicePrintScreen({super.key});
  @override
  State<InvoicePrintScreen> createState() => _InvoicePrintScreenState();
}

String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class _InvoicePrintScreenState extends State<InvoicePrintScreen> {
  final _from = TextEditingController(text: _ymd(DateTime.now()));
  final _to = TextEditingController(text: _ymd(DateTime.now()));
  final _q = TextEditingController();
  List<BillRow> _bills = [];
  final Set<String> _sel = {};
  bool _busy = false, _thermal = false;
  String _msg = '';

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    _q.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final r = await findBills(_from.text.trim(), _to.text.trim(), q: _q.text);
    if (!mounted) return;
    setState(() {
      _bills = r;
      _sel.removeWhere((b) => !r.any((x) => x.billNo == b));
      _msg = r.isEmpty ? 'এই তারিখে কোনো বিল নেই' : '${r.length}টি বিল পাওয়া গেছে';
    });
  }

  Future<void> _pickDate(TextEditingController c) async {
    final init = DateTime.tryParse(c.text) ?? DateTime.now();
    final d = await showDatePicker(context: context, initialDate: init, firstDate: DateTime(2000), lastDate: DateTime(2100));
    if (d != null) {
      c.text = _ymd(d);
      await _search();
    }
  }

  Future<Uint8List> _pdf() async {
    final specs = [for (final b in _bills.where((b) => _sel.contains(b.billNo))) await buildInvoiceDocSpec(b.billNo)];
    return buildDocSpecsPdf(specs, thermal: _thermal);
  }

  Future<void> _run(Future<void> Function() f) async {
    if (_sel.isEmpty) {
      setState(() => _msg = 'আগে বিল বেছে নিন');
      return;
    }
    setState(() => _busy = true);
    try {
      await f();
    } catch (e) {
      if (mounted) setState(() => _msg = 'ব্যর্থ: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _fname => _sel.length == 1 ? 'Invoice-${_sel.first}${_thermal ? '-80mm' : ''}' : 'Invoices-${_from.text}_to_${_to.text}-${_sel.length}bills${_thermal ? '-80mm' : ''}';

  Future<void> _print() => _run(() async {
        final bytes = await _pdf();
        await Printing.layoutPdf(name: _fname, onLayout: (_) async => bytes);
      });

  /// Saves the PDF in the app's documents folder and says where.
  Future<void> _save() => _run(() async {
        final bytes = await _pdf();
        final dir = await getApplicationDocumentsDirectory();
        final f = File('${dir.path}/$_fname.pdf');
        await f.writeAsBytes(bytes, flush: true);
        if (mounted) setState(() => _msg = '✅ PDF সেভ হয়েছে (${_thermal ? '80mm' : 'A4'}): ${f.path}');
      });

  /// Share sheet: WhatsApp, Drive, file apps...
  Future<void> _share() => _run(() async {
        final bytes = await _pdf();
        await Printing.sharePdf(bytes: bytes, filename: '$_fname.pdf');
      });

  @override
  Widget build(BuildContext context) {
    final all = _bills.isNotEmpty && _sel.length == _bills.length;
    return Scaffold(
      appBar: AppBar(title: const Text('Print Invoice')),
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
            child: Row(children: [
              Expanded(child: TextField(key: const Key('pi-from'), controller: _from, readOnly: true, onTap: () => _pickDate(_from), decoration: const InputDecoration(labelText: 'From', border: OutlineInputBorder(), isDense: true, suffixIcon: Icon(Icons.calendar_month)))),
              const SizedBox(width: 8),
              Expanded(child: TextField(key: const Key('pi-to'), controller: _to, readOnly: true, onTap: () => _pickDate(_to), decoration: const InputDecoration(labelText: 'To', border: OutlineInputBorder(), isDense: true, suffixIcon: Icon(Icons.calendar_month)))),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
            child: TextField(key: const Key('pi-q'), controller: _q, onChanged: (_) => _search(), decoration: const InputDecoration(labelText: 'বিল নং / নাম / ফোন (ঐচ্ছিক)', prefixIcon: Icon(Icons.search), border: OutlineInputBorder(), isDense: true)),
          ),
          Row(children: [
            Checkbox(key: const Key('pi-all'), value: all, onChanged: (v) => setState(() { _sel..clear(); if (v == true) _sel.addAll(_bills.map((b) => b.billNo)); })),
            const Text('সব বেছে নিন'),
            const Spacer(),
            Text('বাছাই: ${_sel.length}', key: const Key('pi-count')),
            const SizedBox(width: 10),
          ]),
          Expanded(
            child: ListView.builder(
              key: const Key('pi-list'),
              itemCount: _bills.length,
              itemBuilder: (_, i) {
                final b = _bills[i];
                return CheckboxListTile(
                  key: Key('pi-bill-${b.billNo}'),
                  dense: true,
                  value: _sel.contains(b.billNo),
                  onChanged: (v) => setState(() => v == true ? _sel.add(b.billNo) : _sel.remove(b.billNo)),
                  title: Text('${b.billNo} · ${b.date}'),
                  subtitle: Text('${b.name} ${b.phone}'.trim()),
                  secondary: Text(b.total.toStringAsFixed(2)),
                );
              },
            ),
          ),
          if (_msg.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2), child: Text(_msg, key: const Key('pi-msg'), style: const TextStyle(fontSize: 12))),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
            child: Column(children: [
              SegmentedButton<bool>(
                key: const Key('pi-size'),
                segments: const [ButtonSegment(value: false, label: Text('A4')), ButtonSegment(value: true, label: Text('80mm'))],
                selected: {_thermal},
                onSelectionChanged: (s) => setState(() => _thermal = s.first),
              ),
              const SizedBox(height: 6),
              Row(children: [
                Expanded(child: FilledButton.icon(key: const Key('pi-print'), onPressed: _busy ? null : _print, icon: const Icon(Icons.print), label: const Text('Print'))),
                const SizedBox(width: 6),
                Expanded(child: OutlinedButton.icon(key: const Key('pi-save'), onPressed: _busy ? null : _save, icon: const Icon(Icons.picture_as_pdf), label: const Text('PDF সেভ'))),
                const SizedBox(width: 6),
                Expanded(child: OutlinedButton.icon(key: const Key('pi-share'), onPressed: _busy ? null : _share, icon: const Icon(Icons.share), label: const Text('WhatsApp/Share'))),
              ]),
              if (_busy) const Padding(padding: EdgeInsets.only(top: 6), child: LinearProgressIndicator()),
            ]),
          ),
        ]),
      ),
    );
  }
}
