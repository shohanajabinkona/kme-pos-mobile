import '../common/draggable_fab.dart';
import '../common/date_range.dart';
import 'package:flutter/material.dart';

import 'expense_repository.dart';

class ExpenseScreen extends StatefulWidget {
  const ExpenseScreen({super.key});

  @override
  State<ExpenseScreen> createState() => _ExpenseScreenState();
}

class _ExpenseScreenState extends State<ExpenseScreen> {
  final _repo = ExpenseRepository();
  final _q = TextEditingController();
  String? _from, _to;
  List<ExpenseRow> _rows = [];
  List<String> _categories = [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final cats = await _repo.categories();
      final rows = await _repo.list(from: _from, to: _to, q: _q.text);
      if (mounted) {
        setState(() {
          _categories = cats;
          _rows = rows;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('লোড করতে সমস্যা: $e')));
      }
    }
  }

  Future<void> _addExpense() async {
    final amountCtl = TextEditingController();
    final payeeCtl = TextEditingController();
    final descCtl = TextEditingController();
    String? category = _categories.isNotEmpty ? _categories.first : null;
    String method = 'Cash';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('নতুন খরচ (Expense)'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: category,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'খাত (Category)'),
                  items: _categories.map((c) => DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (v) => setDialogState(() => category = v),
                ),
                TextField(
                  controller: amountCtl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'পরিমাণ (Amount)'),
                ),
                DropdownButtonFormField<String>(
                  initialValue: method,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Payment method'),
                  items: const ['Cash', 'Bank', 'bKash', 'Nagad', 'Rocket', 'Card', 'Cheque']
                      .map((m) => DropdownMenuItem(value: m, child: Text(m, overflow: TextOverflow.ellipsis)))
                      .toList(),
                  onChanged: (v) => setDialogState(() => method = v ?? 'Cash'),
                ),
                TextField(
                  controller: payeeCtl,
                  decoration: const InputDecoration(labelText: 'পাওনাদার (Payee, ঐচ্ছিক)'),
                ),
                TextField(
                  controller: descCtl,
                  decoration: const InputDecoration(labelText: 'বিবরণ (Description, ঐচ্ছিক)'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final amount = double.tryParse(amountCtl.text) ?? 0;
    if (amount <= 0 || category == null) return;
    try {
      await _repo.add(
        category: category!,
        amount: amount,
        paymentMethod: method,
        payee: payeeCtl.text.trim(),
        description: descCtl.text.trim(),
      );
      _reload();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('খরচ সেভ হয়নি: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final totalToday = _rows
        .where((r) => r.date == _todayStr())
        .fold<double>(0, (s, r) => s + r.amount);
    return Scaffold(
      appBar: AppBar(title: const Text('Expense')),
      body: DraggableFab(onTap: _addExpense, label: 'Add expense', icon: Icons.add, child: Column(
        children: [
          Container(
            width: double.infinity,
            color: Theme.of(context).colorScheme.primaryContainer,
            padding: const EdgeInsets.all(12),
            child: Text(
              'আজকের খরচ: ৳${totalToday.toStringAsFixed(2)}',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
            child: TextField(key: const Key('ex-q'), controller: _q, onChanged: (_) => _reload(), decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'ভাউচার / ক্যাটাগরি / প্রাপক খুঁজুন', border: OutlineInputBorder(), isDense: true)),
          ),
          DateRangeBar(prefix: 'ex', from: _from, to: _to, onChanged: (f, t) { setState(() { _from = f; _to = t; }); _reload(); }),
          Expanded(
            child: _rows.isEmpty
                ? const Center(child: Text('কোনো খরচ এন্ট্রি নেই'))
                : ListView.separated(
                    itemCount: _rows.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final r = _rows[i];
                      return ListTile(
                        title: Text(r.category),
                        subtitle: Text('${r.voucherNo}  •  ${r.date}  •  ${r.paymentMethod}${r.payee.isNotEmpty ? '  •  ${r.payee}' : ''}'),
                        trailing: Text(
                          '৳${r.amount.toStringAsFixed(2)}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      );
                    },
                  ),
          ),
        ],
      )),
    );
  }

  String _todayStr() {
    final now = DateTime.now();
    return '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }
}
