import '../common/date_range.dart';
import '../printing/bill_finder.dart';
import 'package:flutter/material.dart';

import 'return_repository.dart';

class ReturnScreen extends StatefulWidget {
  const ReturnScreen({super.key});

  @override
  State<ReturnScreen> createState() => _ReturnScreenState();
}

class _ReturnScreenState extends State<ReturnScreen> {
  final _repo = ReturnRepository();
  final _billCtl = TextEditingController();
  ReturnInvoice? _invoice;
  final Map<String, TextEditingController> _qtyCtls = {};
  String _refundMode = kReturnRefundModes.first;
  bool _busy = false;
  String? _from, _to;
  List<BillRow> _bills = [];

  Future<void> _loadBills() async {
    final r = await findBills(_from ?? '0000-01-01', _to ?? '9999-12-31', q: _billCtl.text);
    if (mounted) setState(() => _bills = r);
  }

  Future<void> _find() async {
    final billNo = _billCtl.text.trim();
    if (billNo.isEmpty) return;
    setState(() => _busy = true);
    try {
      final inv = await _repo.findInvoice(billNo);
      _qtyCtls.clear();
      if (inv != null) {
        for (final l in inv.lines) {
          _qtyCtls[l.productId] = TextEditingController(text: '0');
        }
      }
      if (mounted) setState(() => _invoice = inv);
      if (mounted && inv == null) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('ইনভয়েস খুঁজে পাওয়া যায়নি।')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('খুঁজতে সমস্যা: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _processReturn() async {
    final inv = _invoice;
    if (inv == null) return;
    final requests = <ReturnLineRequest>[];
    for (final l in inv.lines) {
      final qty = double.tryParse(_qtyCtls[l.productId]?.text ?? '') ?? 0;
      if (qty > 0) requests.add(ReturnLineRequest(l.productId, qty));
    }
    if (requests.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('ফেরত দেওয়ার জন্য অন্তত একটি আইটেম/পরিমাণ দিন।')));
      return;
    }
    setState(() => _busy = true);
    try {
      final retNo = await _repo.processReturn(
        originalBillNo: inv.billNo,
        lines: requests,
        refundMode: _refundMode,
      );
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Return Saved'),
            content: Text('Return $retNo সেভ হয়েছে।'),
            actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
          ),
        );
        _billCtl.clear();
        setState(() => _invoice = null);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('রিটার্ন সেভ হয়নি: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _billCtl.dispose();
    for (final c in _qtyCtls.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inv = _invoice;
    return Scaffold(
      appBar: AppBar(title: const Text('Sales Return / Refund')),
      body: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _billCtl,
                    decoration: const InputDecoration(labelText: 'Invoice No (bill_no)'),
                    onSubmitted: (_) => _find(),
                    onChanged: (_) { if (_from != null || _to != null) _loadBills(); },
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(onPressed: _busy ? null : _find, child: const Text('Find')),
              ],
            ),
            DateRangeBar(prefix: 'rt', from: _from, to: _to, onChanged: (f, t) { setState(() { _from = f; _to = t; }); _loadBills(); }),
            if (inv == null && (_from != null || _to != null))
              Expanded(
                child: ListView.builder(
                  key: const Key('rt-bills'),
                  itemCount: _bills.length,
                  itemBuilder: (_, i) => ListTile(
                    key: Key('rt-bill-${_bills[i].billNo}'),
                    dense: true,
                    title: Text('${_bills[i].billNo} · ${_bills[i].date}'),
                    subtitle: Text('${_bills[i].name} ${_bills[i].phone}'.trim()),
                    trailing: Text(_bills[i].total.toStringAsFixed(2)),
                    onTap: () { _billCtl.text = _bills[i].billNo; _find(); },
                  ),
                ),
              ),
            if (inv != null) ...[
              const SizedBox(height: 12),
              Text(
                '${inv.customerName.isEmpty ? 'Walking Customer' : inv.customerName}  •  ${inv.date}  •  মোট: ৳${inv.total.toStringAsFixed(2)}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _refundMode,
                decoration: const InputDecoration(labelText: 'Refund Mode'),
                items: kReturnRefundModes.map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
                onChanged: (v) => setState(() => _refundMode = v ?? kReturnRefundModes.first),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: inv.lines.isEmpty
                    ? const Center(child: Text('এই ইনভয়েসে ফেরতযোগ্য কোনো আইটেম নেই (সব আগেই ফেরত হয়ে গেছে)।'))
                    : ListView.separated(
                        itemCount: inv.lines.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, i) {
                          final l = inv.lines[i];
                          return ListTile(
                            title: Text(l.name),
                            subtitle: Text('${l.productId}  •  বিক্রি: ${l.soldQty.toStringAsFixed(2)}  •  ফেরতযোগ্য: ${l.remainingQty.toStringAsFixed(2)}  •  ৳${l.unitPrice.toStringAsFixed(2)}/unit'),
                            trailing: SizedBox(
                              width: 90,
                              child: TextField(
                                controller: _qtyCtls[l.productId],
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: const InputDecoration(labelText: 'Qty'),
                              ),
                            ),
                          );
                        },
                      ),
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: _busy ? null : _processReturn,
                child: const Text('✅ Process Return & Save'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
