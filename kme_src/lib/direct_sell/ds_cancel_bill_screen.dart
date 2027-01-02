import 'package:flutter/material.dart';

import 'ds_money_repository.dart';

/// Isolated Direct Sell bill cancellation, matching the desktop Bills
/// report's Cancel Bill action. The normal Bills report remains available.
class DsCancelBillScreen extends StatefulWidget {
  const DsCancelBillScreen({super.key});

  @override
  State<DsCancelBillScreen> createState() => _DsCancelBillScreenState();
}

class _DsCancelBillScreenState extends State<DsCancelBillScreen> {
  final _repo = DsMoneyRepository();
  final _q = TextEditingController();
  List<DsBillDue> _bills = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final rows = await _repo.bills(q: _q.text);
    if (mounted) setState(() => _bills = rows);
  }

  Future<void> _cancel(DsBillDue bill) async {
    if (bill.recon.isNotEmpty) {
      _message('এই বিলটি পোস্টেড পিরিয়ডের — বাতিল করা যাবে না।');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${bill.billNo} বিলটি বাতিল করবেন?'),
        content: const Text('Direct Sell বিল Cancelled হবে; সাথে লাগা অমীমাংসিত collection/return মুছে যাবে এবং ব্যবহৃত অগ্রিম মুক্তি পাবে। মূল stock/accounts অপরিবর্তিত থাকবে।'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            key: Key('dcb-confirm-${bill.billNo}'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm Cancel'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final result = await _repo.cancelBill(bill.billNo);
      if (!mounted) return;
      _message('বাতিল হয়েছে: collection ${result['coll']}, return ${result['ret']}, অগ্রিম মুক্ত ${result['adv_released']} BDT');
      await _load();
    } catch (e) {
      if (mounted) _message('$e');
    }
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('🚫 Direct Sell — Cancel Bill 🔒')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          TextField(
            key: const Key('dcb-search'),
            controller: _q,
            decoration: const InputDecoration(labelText: 'বিল/ক্লায়েন্ট সার্চ', border: OutlineInputBorder()),
            onChanged: (_) => _load(),
          ),
          const SizedBox(height: 12),
          const Text('Direct Sell বিল', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          for (final b in _bills)
            ListTile(
              key: Key('dcb-bill-${b.billNo}'),
              dense: true,
              title: Text('${b.billNo} • ${b.name}'),
              subtitle: Text('${b.date}  ${b.phone}\nTotal ${b.total.toStringAsFixed(2)}  Live Due ${b.live.toStringAsFixed(2)}  ${b.recon.isEmpty ? 'অমীমাংসিত' : b.recon}'),
              isThreeLine: true,
              trailing: IconButton(
                key: Key('dcb-cancel-${b.billNo}'),
                tooltip: 'Cancel Bill',
                icon: const Icon(Icons.cancel_outlined),
                onPressed: () => _cancel(b),
              ),
            ),
        ],
      ),
    );
  }
}
