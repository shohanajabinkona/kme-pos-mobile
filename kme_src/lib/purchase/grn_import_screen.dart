import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'grn_import.dart';
import 'grn_payment_screen.dart' show kPayMethods;

/// Purchase (GRN) from a vendor's bill file: PDF, Excel or CSV. Review every
/// line (code, qty, rate, warranty, serials), drop the bad ones, then save.
class GrnImportScreen extends StatefulWidget {
  final List<ImportLine>? initialLines; // tests
  const GrnImportScreen({super.key, this.initialLines});
  @override
  State<GrnImportScreen> createState() => _GrnImportScreenState();
}

class _GrnImportScreenState extends State<GrnImportScreen> {
  final _svc = GrnImportService();
  final _vendor = TextEditingController(), _phone = TextEditingController(), _inv = TextEditingController(), _paid = TextEditingController(text: '0');
  String _method = 'Cash', _msg = '', _file = '';
  List<ImportLine> _lines = [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialLines != null) {
      _lines = widget.initialLines!;
      _svc.resolve(_lines).then((_) => mounted ? setState(() {}) : null);
    }
  }

  @override
  void dispose() {
    _vendor.dispose();
    _phone.dispose();
    _inv.dispose();
    _paid.dispose();
    super.dispose();
  }

  double get _total => _lines.fold<double>(0, (a, l) => a + l.total);

  Future<void> _pick() async {
    setState(() => _msg = '');
    try {
      final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['pdf', 'xlsx', 'csv']);
      if (files.isEmpty || files.first.path == null) return;
      final path = files.first.path!;
      setState(() => _busy = true);
      final lines = GrnImportParser.fromFile(path, await File(path).readAsBytes());
      await _svc.resolve(lines);
      if (!mounted) return;
      setState(() {
        _file = path.split('/').last;
        _lines = lines;
        _msg = lines.isEmpty
            ? 'ফাইল থেকে কোনো আইটেম পাওয়া যায়নি। PDF হলে লেখা সিলেক্ট করা যায় এমন (স্ক্যান ছবি নয়) হতে হবে; Excel হলে Code/Name/Qty/Rate হেডিং লাগবে।'
            : '${lines.length} টি আইটেম পাওয়া গেছে। প্রতিটি দেখে নিন।';
      });
    } catch (e) {
      setState(() => _msg = '⚠ ফাইল পড়া যায়নি: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _msg = '';
    });
    try {
      final r = await _svc.save(lines: _lines, vendor: _vendor.text, phone: _phone.text, invoiceNo: _inv.text, paid: double.tryParse(_paid.text.trim()) ?? 0, method: _method);
      setState(() {
        _msg = '✅ GRN ${r.grnNo} সেভ হয়েছে। মোট ${r.total.toStringAsFixed(2)}, বাকি ${r.due.toStringAsFixed(2)}';
        _lines = [];
        _paid.text = '0';
      });
    } catch (e) {
      setState(() => _msg = '⚠ $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  InputDecoration _d(String l) => InputDecoration(labelText: l, border: const OutlineInputBorder(), isDense: true);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Import GRN (PDF / Excel)')),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(10), children: [
          FilledButton.icon(key: const Key('gi-pick'), onPressed: _busy ? null : _pick, icon: const Icon(Icons.upload_file), label: Text(_file.isEmpty ? 'ফাইল বাছুন (PDF / Excel / CSV)' : _file)),
          const SizedBox(height: 8),
          TextField(key: const Key('gi-vendor'), controller: _vendor, decoration: _d('ভেন্ডর')),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(child: TextField(key: const Key('gi-phone'), controller: _phone, decoration: _d('ফোন'))),
            const SizedBox(width: 6),
            Expanded(child: TextField(key: const Key('gi-invoice'), controller: _inv, decoration: _d('ইনভয়েস নং'))),
          ]),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(child: TextField(key: const Key('gi-paid'), controller: _paid, keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {}), decoration: _d('পরিশোধ'))),
            const SizedBox(width: 6),
            Expanded(
              child: DropdownButtonFormField<String>(
                key: const Key('gi-method'),
                value: _method,
                decoration: _d('মাধ্যম'),
                items: [for (final m in kPayMethods) DropdownMenuItem(value: m, child: Text(m))],
                onChanged: (v) => setState(() => _method = v ?? 'Cash'),
              ),
            ),
          ]),
          if (_msg.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_msg, key: const Key('gi-msg'))),
          const SizedBox(height: 6),
          for (var i = 0; i < _lines.length; i++)
            Card(
              key: Key('gi-line-$i'),
              color: _lines[i].ok ? null : const Color(0xFFFFF0F0),
              child: ListTile(
                dense: true,
                title: Text('${_lines[i].code} · ${_lines[i].name}${_lines[i].known ? '' : '  (নতুন)'}'),
                subtitle: Text('পরিমাণ ${_lines[i].qty.toStringAsFixed(_lines[i].qty == _lines[i].qty.roundToDouble() ? 0 : 2)} × ${_lines[i].rate.toStringAsFixed(2)} = ${_lines[i].total.toStringAsFixed(2)}'
                    '${_lines[i].warrantyMonths > 0 ? '  ওয়ারেন্টি ${_lines[i].warrantyMonths} মাস' : ''}'
                    '${_lines[i].serials.isNotEmpty ? '\nসিরিয়াল: ${_lines[i].serials.join(', ')}' : ''}'
                    '${_lines[i].warning.isEmpty ? '' : '\n⚠ ${_lines[i].warning}'}'),
                trailing: IconButton(key: Key('gi-del-$i'), icon: const Icon(Icons.delete_outline), onPressed: () => setState(() => _lines.removeAt(i))),
              ),
            ),
          if (_lines.isNotEmpty) ...[
            Text('মোট ${_total.toStringAsFixed(2)} · বাকি ${(_total - (double.tryParse(_paid.text.trim()) ?? 0)).toStringAsFixed(2)}', key: const Key('gi-total'), style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            FilledButton(key: const Key('gi-save'), onPressed: _busy ? null : _save, child: const Text('💾 GRN সেভ করুন')),
          ],
        ]),
      ),
    );
  }
}
