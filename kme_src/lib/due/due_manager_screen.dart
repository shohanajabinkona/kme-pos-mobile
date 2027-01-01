import 'package:flutter/material.dart';
import '../common/date_range.dart';

import 'due_repository.dart';

class DueManagerScreen extends StatefulWidget {
  const DueManagerScreen({super.key});

  @override
  State<DueManagerScreen> createState() => _DueManagerScreenState();
}

class _DueManagerScreenState extends State<DueManagerScreen> {
  final _repo = DueRepository();
  List<DuePartyRow> _rows = [];
  final _q = TextEditingController();
  String? _from, _to;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final rows = await _repo.listWithDue(from: _from, to: _to, q: _q.text);
      if (mounted) setState(() => _rows = rows);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('লোড করতে সমস্যা: $e')));
      }
    }
  }

  Future<void> _collect(DuePartyRow row) async {
    final amountCtl = TextEditingController(text: row.liveDue.toStringAsFixed(2));
    final discountCtl = TextEditingController(text: '0');
    String method = 'Cash';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(row.partyName.isEmpty ? row.partyKey : row.partyName),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('বর্তমান বাকি: ৳${row.liveDue.toStringAsFixed(2)}'),
              const SizedBox(height: 12),
              TextField(
                controller: amountCtl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'আদায়ের পরিমাণ'),
              ),
              DropdownButtonFormField<String>(
                initialValue: method,
                decoration: const InputDecoration(labelText: 'Payment method'),
                items: const ['Cash', 'Bank', 'bKash', 'Nagad', 'Rocket', 'Card', 'Cheque']
                    .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                    .toList(),
                onChanged: (v) => setDialogState(() => method = v ?? 'Cash'),
              ),
              TextField(
                controller: discountCtl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'মওকুফ (discount, ঐচ্ছিক)'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Collect')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final amount = double.tryParse(amountCtl.text) ?? 0;
    final discount = double.tryParse(discountCtl.text) ?? 0;
    if (amount <= 0 && discount <= 0) return;
    try {
      await _repo.collect(
        customerName: row.partyName,
        customerPhone: row.partyPhone,
        amount: amount,
        paymentMethod: method,
        dueDiscount: discount,
      );
      _reload();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('আদায় সেভ হয়নি: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final totalDue = _rows.fold<double>(0, (s, r) => s + r.liveDue);
    return Scaffold(
      appBar: AppBar(title: const Text('Due Manager')),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            color: Theme.of(context).colorScheme.primaryContainer,
            padding: const EdgeInsets.all(12),
            child: Text(
              'মোট বাকি: ৳${totalDue.toStringAsFixed(2)}  (${_rows.length} জন)',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
            child: TextField(key: const Key('du-q'), controller: _q, onChanged: (_) => _reload(), decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'নাম / ফোন খুঁজুন', border: OutlineInputBorder(), isDense: true)),
          ),
          DateRangeBar(prefix: 'du', from: _from, to: _to, onChanged: (f, t) { setState(() { _from = f; _to = t; }); _reload(); }),
          Expanded(
            child: _rows.isEmpty
                ? const Center(child: Text('কোনো বাকি নেই 🎉'))
                : ListView.separated(
                    itemCount: _rows.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final r = _rows[i];
                      return ListTile(
                        title: Text(r.partyName.isEmpty ? r.partyKey : r.partyName),
                        subtitle: Text(r.partyPhone),
                        trailing: Text(
                          '৳${r.liveDue.toStringAsFixed(2)}',
                          style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.red),
                        ),
                        onTap: () => _collect(r),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
