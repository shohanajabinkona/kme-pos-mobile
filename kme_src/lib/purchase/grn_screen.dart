import '../common/draggable_fab.dart';
import 'package:flutter/material.dart';

import '../barcode/scan_screen.dart';
import '../inventory/product_repository.dart';
import 'grn_repository.dart';

class GrnScreen extends StatefulWidget {
  const GrnScreen({super.key});

  @override
  State<GrnScreen> createState() => _GrnScreenState();
}

class _GrnScreenState extends State<GrnScreen> {
  final _productRepo = ProductRepository();
  final _grnRepo = GrnRepository();
  final _lines = <GrnCartLine>[];

  final _vendorCtl = TextEditingController();
  final _vendorPhoneCtl = TextEditingController();
  final _invoiceCtl = TextEditingController();
  final _challanCtl = TextEditingController();
  final _discountCtl = TextEditingController(text: '0');
  final _paidCtl = TextEditingController();
  bool _busy = false;

  double get _subtotal => _lines.fold(0, (s, l) => s + l.total);
  double get _discount => double.tryParse(_discountCtl.text) ?? 0;
  double get _total => (_subtotal - _discount).clamp(0, double.infinity);

  Future<void> _addItem() async {
    final line = await showDialog<GrnCartLine>(
      context: context,
      builder: (_) => _GrnItemDialog(productRepo: _productRepo),
    );
    if (line == null) return;
    setState(() => _lines.add(line));
  }

  Future<void> _save() async {
    if (_lines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('কোনো আইটেম যোগ করা হয়নি')));
      return;
    }
    if (_vendorCtl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('ভেন্ডরের নাম দিন')));
      return;
    }
    setState(() => _busy = true);
    try {
      final paid = double.tryParse(_paidCtl.text) ?? 0;
      final result = await _grnRepo.save(
        vendorName: _vendorCtl.text.trim(),
        vendorPhone: _vendorPhoneCtl.text.trim(),
        invoiceNo: _invoiceCtl.text.trim(),
        challanNo: _challanCtl.text.trim(),
        lines: _lines,
        discount: _discount,
        paidAmount: paid,
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('GRN সেভ হয়েছে'),
          content: Text(
            'GRN No: ${result.grnNo}\n'
            'Total: ৳${result.total.toStringAsFixed(2)}\n'
            'Due: ৳${result.due.toStringAsFixed(2)}',
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
        ),
      );
      setState(() {
        _lines.clear();
        _vendorCtl.clear();
        _vendorPhoneCtl.clear();
        _invoiceCtl.clear();
        _challanCtl.clear();
        _discountCtl.text = '0';
        _paidCtl.clear();
      });
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('ভুল হয়েছে: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('New Purchase (GRN)')),
      body: DraggableFab(onTap: _addItem, label: 'Add item', icon: Icons.add, child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: TextField(controller: _vendorCtl, decoration: const InputDecoration(labelText: 'Vendor*'))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: _vendorPhoneCtl, decoration: const InputDecoration(labelText: 'Vendor phone'))),
                  ],
                ),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _invoiceCtl, decoration: const InputDecoration(labelText: 'Invoice no'))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: _challanCtl, decoration: const InputDecoration(labelText: 'Challan no'))),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _lines.isEmpty
                ? const Center(child: Text('আইটেম নেই -- "Add item" চাপুন'))
                : ListView.builder(
                    itemCount: _lines.length,
                    itemBuilder: (context, i) {
                      final l = _lines[i];
                      return ListTile(
                        title: Text('${l.name} (${l.code})'),
                        subtitle: Text(
                          '৳${l.rate.toStringAsFixed(2)} × ${l.qty.toStringAsFixed(0)}'
                          '${l.warrantyMonths > 0 ? '  •  Warranty ${l.warrantyMonths}m' : ''}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('৳${l.total.toStringAsFixed(2)}'),
                            IconButton(
                              icon: const Icon(Icons.close),
                              onPressed: () => setState(() => _lines.removeAt(i)),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _discountCtl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Discount'),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _paidCtl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Paid now (blank = 0)'),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    'Subtotal: ৳${_subtotal.toStringAsFixed(2)}   Total: ৳${_total.toStringAsFixed(2)}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _busy ? null : _save,
                    child: _busy ? const CircularProgressIndicator() : const Text('Save GRN (stock-এ যোগ হবে)'),
                  ),
                ),
              ],
            ),
          ),
        ],
      )),
    );
  }
}

class _GrnItemDialog extends StatefulWidget {
  final ProductRepository productRepo;
  const _GrnItemDialog({required this.productRepo});

  @override
  State<_GrnItemDialog> createState() => _GrnItemDialogState();
}

class _GrnItemDialogState extends State<_GrnItemDialog> {
  final _codeCtl = TextEditingController();
  final _nameCtl = TextEditingController();
  final _qtyCtl = TextEditingController(text: '1');
  final _rateCtl = TextEditingController();
  final _warrantyCtl = TextEditingController(text: '0');
  final _serialCtl = TextEditingController();
  List<Product> _suggestions = [];

  Future<void> _onCodeChanged(String v) async {
    final results = await widget.productRepo.list(query: v);
    setState(() => _suggestions = results);
    final exact = results.where((p) => p.code.toLowerCase() == v.trim().toLowerCase());
    if (exact.isNotEmpty) {
      _nameCtl.text = exact.first.name;
      _rateCtl.text = exact.first.purchasePrice.toStringAsFixed(2);
    }
  }

  void _pick(Product p) {
    _codeCtl.text = p.code;
    _nameCtl.text = p.name;
    _rateCtl.text = p.purchasePrice.toStringAsFixed(2);
    setState(() => _suggestions = []);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('আইটেম যোগ করুন'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _codeCtl,
                decoration: const InputDecoration(labelText: 'Code (নতুন হলে নতুন কোড লিখুন)'),
                onChanged: _onCodeChanged,
              ),
              if (_suggestions.isNotEmpty)
                SizedBox(
                  height: 120,
                  child: ListView(
                    children: _suggestions
                        .map((p) => ListTile(
                              dense: true,
                              title: Text('${p.code} - ${p.name}'),
                              onTap: () => _pick(p),
                            ))
                        .toList(),
                  ),
                ),
              TextField(controller: _nameCtl, decoration: const InputDecoration(labelText: 'নাম*')),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _qtyCtl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Qty'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _rateCtl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Buy rate'),
                    ),
                  ),
                ],
              ),
              TextField(
                controller: _warrantyCtl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Warranty (মাস, 0 = নেই)'),
              ),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _serialCtl,
                    minLines: 1,
                    maxLines: 4,
                    decoration: const InputDecoration(labelText: 'Serial numbers (কমা বা নতুন লাইন, ঐচ্ছিক)'),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.qr_code_scanner),
                  tooltip: 'Scan serials',
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => ScanScreen(
                      title: 'Scan serial numbers',
                      continuous: true,
                      onCode: (c) async {
                        final cur = _serialCtl.text.trim();
                        final have = cur.split(RegExp(r'[,\n]')).map((e) => e.trim()).toSet();
                        if (have.contains(c)) return '⚠️ $c আগেই আছে';
                        _serialCtl.text = cur.isEmpty ? c : '$cur\n$c';
                        return '✅ $c যোগ হয়েছে';
                      },
                    ),
                  )),
                ),
              ]),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('বাতিল')),
        FilledButton(
          onPressed: () {
            final code = _codeCtl.text.trim();
            final name = _nameCtl.text.trim();
            final qty = double.tryParse(_qtyCtl.text) ?? 0;
            final rate = double.tryParse(_rateCtl.text) ?? 0;
            final wm = int.tryParse(_warrantyCtl.text) ?? 0;
            final serials = _serialCtl.text.split(RegExp(r'[,\n]')).map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList();
            final q = serials.isNotEmpty ? serials.length.toDouble() : qty;
            if (code.isEmpty || name.isEmpty || q <= 0) return;
            Navigator.pop(
              context,
              GrnCartLine(code: code, name: name, qty: q, rate: rate, warrantyMonths: wm, serials: serials),
            );
          },
          child: const Text('যোগ করুন'),
        ),
      ],
    );
  }
}
