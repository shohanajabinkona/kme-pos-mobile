import '../common/draggable_fab.dart';
import '../common/date_range.dart';
import 'package:flutter/material.dart';

import 'warranty_repository.dart';

class WarrantyScreen extends StatefulWidget {
  const WarrantyScreen({super.key});

  @override
  State<WarrantyScreen> createState() => _WarrantyScreenState();
}

class _WarrantyScreenState extends State<WarrantyScreen> {
  final _repo = WarrantyRepository();
  final _searchCtl = TextEditingController();
  String? _from, _to;
  List<WarrantyRow> _rows = [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final rows = await _repo.search(_searchCtl.text, from: _from, to: _to);
      if (mounted) setState(() => _rows = rows);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('লোড করতে সমস্যা: $e')));
      }
    }
  }

  Future<void> _addManual() async {
    final codeCtl = TextEditingController();
    final nameCtl = TextEditingController();
    final serialCtl = TextEditingController();
    final customerCtl = TextEditingController();
    final phoneCtl = TextEditingController();
    final monthsCtl = TextEditingController(text: '12');
    final today = DateTime.now();
    final startDate =
        '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('ম্যানুয়াল ওয়ারেন্টি এন্ট্রি'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: codeCtl, decoration: const InputDecoration(labelText: 'Product code*')),
              TextField(controller: nameCtl, decoration: const InputDecoration(labelText: 'Product name*')),
              TextField(controller: serialCtl, decoration: const InputDecoration(labelText: 'Serial')),
              TextField(controller: customerCtl, decoration: const InputDecoration(labelText: 'Customer')),
              TextField(controller: phoneCtl, decoration: const InputDecoration(labelText: 'Phone')),
              TextField(
                controller: monthsCtl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Warranty (মাস)'),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: Text('শুরুর তারিখ: $startDate', style: const TextStyle(color: Colors.black54)),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('বাতিল')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('সেভ')),
        ],
      ),
    );
    if (ok != true) return;
    if (codeCtl.text.trim().isEmpty || nameCtl.text.trim().isEmpty) return;
    try {
      await _repo.addManual(
        code: codeCtl.text.trim(),
        product: nameCtl.text.trim(),
        serial: serialCtl.text.trim(),
        customer: customerCtl.text.trim(),
        phone: phoneCtl.text.trim(),
        months: int.tryParse(monthsCtl.text) ?? 0,
        startDate: startDate,
      );
      _reload();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('ওয়ারেন্টি সেভ হয়নি: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Warranty')),
      body: DraggableFab(onTap: _addManual, label: 'Add warranty', icon: Icons.add, child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: TextField(
              controller: _searchCtl,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'ফোন / সিরিয়াল / কোড / বিল নং দিয়ে খুঁজুন...',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (_) => _reload(),
            ),
          ),
          DateRangeBar(prefix: 'wr', from: _from, to: _to, onChanged: (f, t) { setState(() { _from = f; _to = t; }); _reload(); }),
          Expanded(
            child: _rows.isEmpty
                ? const Center(child: Text('কোনো ওয়ারেন্টি রেকর্ড নেই'))
                : ListView.separated(
                    itemCount: _rows.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final r = _rows[i];
                      final expired = r.isExpired;
                      return ListTile(
                        title: Text(r.product.isEmpty ? r.code : r.product),
                        subtitle: Text(
                          [
                            if (r.serial.isNotEmpty) 'Serial: ${r.serial}',
                            if (r.customer.isNotEmpty) r.customer,
                            if (r.vendor.isNotEmpty) 'Vendor: ${r.vendor}',
                            'শেষ: ${r.effectiveEnd}',
                          ].join('  •  '),
                        ),
                        trailing: Chip(
                          label: Text(expired ? 'Expired' : 'Active'),
                          backgroundColor: expired ? Colors.red.shade100 : Colors.green.shade100,
                        ),
                      );
                    },
                  ),
          ),
        ],
      )),
    );
  }
}
