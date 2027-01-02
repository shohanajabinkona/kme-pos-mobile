import 'package:flutter/material.dart';

import '../common/date_range.dart';
import 'grn_payment_repository.dart';

const kPayMethods = ['Cash', 'bKash', 'Nagad', 'Rocket', 'Bank', 'Card'];

/// Vendor Payment (GRN wise): tick the due GRNs, enter an amount; it is
/// allocated oldest-first. Search by GRN / vendor / invoice and by date.
class GrnPaymentScreen extends StatefulWidget {
  final String? vendor;
  const GrnPaymentScreen({super.key, this.vendor});
  @override
  State<GrnPaymentScreen> createState() => _GrnPaymentScreenState();
}

class _GrnPaymentScreenState extends State<GrnPaymentScreen> {
  final _repo = GrnPaymentRepository();
  final _q = TextEditingController(), _amt = TextEditingController(), _ref = TextEditingController();
  late final TextEditingController _date = TextEditingController(text: ymd(DateTime.now()));
  String? _from, _to;
  String _method = 'Cash', _msg = '';
  List<DueGrn> _rows = [];
  final Set<String> _sel = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _q.dispose();
    _amt.dispose();
    _ref.dispose();
    _date.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final r = await _repo.dueGrns(q: _q.text, from: _from, to: _to, vendor: widget.vendor);
    if (!mounted) return;
    setState(() {
      _rows = r;
      _sel.removeWhere((g) => !r.any((x) => x.grnNo == g));
    });
  }

  double get _selDue => _rows.where((r) => _sel.contains(r.grnNo)).fold<double>(0, (a, r) => a + r.due);

  Future<void> _save() async {
    final amt = double.tryParse(_amt.text.trim()) ?? 0;
    setState(() => _busy = true);
    try {
      final al = await _repo.payFifo(grnNos: _sel.toList(), amount: amt, method: _method, date: _date.text, reference: _ref.text);
      _msg = '✅ পেমেন্ট সেভ হয়েছে: ${al.map((a) => '${a.grnNo} ${a.amount.toStringAsFixed(2)}').join(', ')}';
      _sel.clear();
      _amt.clear();
      _ref.clear();
    } catch (e) {
      _msg = '⚠ $e';
    }
    await _load();
    if (mounted) setState(() => _busy = false);
  }

  InputDecoration _d(String l) => InputDecoration(labelText: l, border: const OutlineInputBorder(), isDense: true);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.vendor == null ? 'Vendor Payment (GRN wise)' : 'Pay ${widget.vendor}')),
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
            child: TextField(key: const Key('gp-q'), controller: _q, onChanged: (_) => _load(), decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'GRN / ভেন্ডর / ইনভয়েস', border: OutlineInputBorder(), isDense: true)),
          ),
          DateRangeBar(prefix: 'gp', from: _from, to: _to, onChanged: (f, t) { setState(() { _from = f; _to = t; }); _load(); }),
          Row(children: [
            Checkbox(key: const Key('gp-all'), value: _rows.isNotEmpty && _sel.length == _rows.length, onChanged: (v) => setState(() { _sel.clear(); if (v == true) _sel.addAll(_rows.map((r) => r.grnNo)); })),
            const Text('সব'),
            const Spacer(),
            Text('সিলেক্ট বাকি: ${_selDue.toStringAsFixed(2)}', key: const Key('gp-seldue')),
            const SizedBox(width: 10),
          ]),
          Expanded(
            child: ListView.builder(
              key: const Key('gp-list'),
              itemCount: _rows.length,
              itemBuilder: (_, i) {
                final r = _rows[i];
                return CheckboxListTile(
                  key: Key('gp-grn-${r.grnNo}'),
                  dense: true,
                  value: _sel.contains(r.grnNo),
                  onChanged: (v) => setState(() => v == true ? _sel.add(r.grnNo) : _sel.remove(r.grnNo)),
                  title: Text('${r.grnNo} · ${r.date} · ${r.vendor}'),
                  subtitle: Text('মোট ${r.total.toStringAsFixed(2)}  পরিশোধ ${r.paid.toStringAsFixed(2)}'),
                  secondary: Text(r.due.toStringAsFixed(2), style: const TextStyle(fontWeight: FontWeight.w700)),
                );
              },
            ),
          ),
          if (_msg.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Text(_msg, key: const Key('gp-msg'), style: const TextStyle(fontSize: 12))),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Column(children: [
              Row(children: [
                Expanded(child: TextField(key: const Key('gp-amt'), controller: _amt, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: _d('Amount'))),
                const SizedBox(width: 6),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    key: const Key('gp-method'),
                    value: _method,
                    decoration: _d('Method'),
                    items: [for (final m in kPayMethods) DropdownMenuItem(value: m, child: Text(m))],
                    onChanged: (v) => setState(() => _method = v ?? 'Cash'),
                  ),
                ),
              ]),
              const SizedBox(height: 6),
              Row(children: [
                Expanded(child: TextField(key: const Key('gp-date'), controller: _date, decoration: _d('Date (YYYY-MM-DD)'))),
                const SizedBox(width: 6),
                Expanded(child: TextField(key: const Key('gp-ref'), controller: _ref, decoration: _d('Reference'))),
              ]),
              const SizedBox(height: 6),
              SizedBox(width: double.infinity, child: FilledButton(key: const Key('gp-save'), onPressed: _busy ? null : _save, child: const Text('💾 Save Payment (FIFO)'))),
            ]),
          ),
        ]),
      ),
    );
  }
}
