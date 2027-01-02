import '../common/date_range.dart';
import '../common/draggable_fab.dart';
import 'package:flutter/material.dart';
import '../purchase/grn_payment_screen.dart';

import 'vendor_repository.dart';

class VendorLedgerScreen extends StatefulWidget {
  const VendorLedgerScreen({super.key});

  @override
  State<VendorLedgerScreen> createState() => _VendorLedgerScreenState();
}

class _VendorLedgerScreenState extends State<VendorLedgerScreen> {
  final _repo = VendorRepository();
  List<Vendor> _vendors = [];
  final _searchCtl = TextEditingController();
  String? _from, _to;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final rows = await _repo.list(query: _searchCtl.text, from: _from, to: _to);
      if (mounted) setState(() => _vendors = rows);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('লোড করতে সমস্যা: $e')));
      }
    }
  }

  Future<void> _addVendor() async {
    final nameCtl = TextEditingController();
    final phoneCtl = TextEditingController();
    final companyCtl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('নতুন ভেন্ডর'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameCtl, decoration: const InputDecoration(labelText: 'নাম*')),
            TextField(controller: phoneCtl, decoration: const InputDecoration(labelText: 'ফোন')),
            TextField(controller: companyCtl, decoration: const InputDecoration(labelText: 'কোম্পানি')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('বাতিল')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('সেভ')),
        ],
      ),
    );
    if (ok != true || nameCtl.text.trim().isEmpty) return;
    try {
      await _repo.upsert(Vendor(name: nameCtl.text.trim(), phone: phoneCtl.text.trim(), company: companyCtl.text.trim()));
      _reload();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('ভেন্ডর সেভ হয়নি: $e')));
      }
    }
  }

  Future<void> _openVendor(Vendor v) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => _VendorDetailScreen(vendor: v)),
    );
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final totalDue = _vendors.fold<double>(0, (s, v) => s + v.duePayable);
    return Scaffold(
      appBar: AppBar(title: const Text('Vendor Ledger')),
      body: DraggableFab(onTap: _addVendor, label: 'Add vendor', icon: Icons.add, child: Column(
        children: [
          Container(
            width: double.infinity,
            color: Theme.of(context).colorScheme.primaryContainer,
            padding: const EdgeInsets.all(12),
            child: Text(
              'মোট পাওনা (ভেন্ডরদের): ৳${totalDue.toStringAsFixed(2)}',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: TextField(
              controller: _searchCtl,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'ভেন্ডর খুঁজুন...',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (_) => _reload(),
            ),
          ),
          DateRangeBar(prefix: 'vl', from: _from, to: _to, onChanged: (f, t) { setState(() { _from = f; _to = t; }); _reload(); }),
          Expanded(
            child: _vendors.isEmpty
                ? const Center(child: Text('কোনো ভেন্ডর নেই'))
                : ListView.separated(
                    itemCount: _vendors.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final v = _vendors[i];
                      return ListTile(
                        title: Text(v.name),
                        subtitle: Text(v.phone),
                        trailing: Text(
                          '৳${v.duePayable.toStringAsFixed(2)}',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: v.duePayable > 0 ? Colors.red : Colors.green,
                          ),
                        ),
                        onTap: () => _openVendor(v),
                      );
                    },
                  ),
          ),
        ],
      )),
    );
  }
}

class _VendorDetailScreen extends StatefulWidget {
  final Vendor vendor;
  const _VendorDetailScreen({required this.vendor});

  @override
  State<_VendorDetailScreen> createState() => _VendorDetailScreenState();
}

class _VendorDetailScreenState extends State<_VendorDetailScreen> {
  final _repo = VendorRepository();
  List<VendorLedgerRow> _ledger = [];
  double _due = 0;

  @override
  void initState() {
    super.initState();
    _due = widget.vendor.duePayable;
    _reload();
  }

  Future<void> _reload() async {
    try {
      final rows = await _repo.ledgerFor(widget.vendor.name);
      final vendors = await _repo.list(query: widget.vendor.name);
      final match = vendors.where((v) => v.id == widget.vendor.id);
      if (mounted) {
        setState(() {
          _ledger = rows;
          if (match.isNotEmpty) _due = match.first.duePayable;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('লোড করতে সমস্যা: $e')));
      }
    }
  }

  Future<void> _pay() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => GrnPaymentScreen(vendor: widget.vendor.name)));
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.vendor.name)),
      body: DraggableFab(onTap: _pay, label: 'পেমেন্ট দিন', icon: Icons.payments, child: Column(
        children: [
          Container(
            width: double.infinity,
            color: Theme.of(context).colorScheme.primaryContainer,
            padding: const EdgeInsets.all(12),
            child: Text(
              'বর্তমান পাওনা: ৳${_due.toStringAsFixed(2)}',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
          Expanded(
            child: _ledger.isEmpty
                ? const Center(child: Text('কোনো লেনদেন নেই'))
                : ListView.separated(
                    itemCount: _ledger.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final l = _ledger[i];
                      return ListTile(
                        title: Text(l.billNo.isEmpty ? '(পেমেন্ট)' : l.billNo),
                        subtitle: Text(l.date),
                        trailing: Text(
                          l.dueAmount >= 0
                              ? '৳${l.totalBill.toStringAsFixed(2)}'
                              : '-৳${l.paidAmount.toStringAsFixed(2)}',
                          style: TextStyle(color: l.dueAmount >= 0 ? Colors.black87 : Colors.green),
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
