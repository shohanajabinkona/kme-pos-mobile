import '../common/draggable_fab.dart';
import 'package:flutter/material.dart';

import 'vat_repository.dart';

class VatScreen extends StatefulWidget {
  const VatScreen({super.key});

  @override
  State<VatScreen> createState() => _VatScreenState();
}

class _VatScreenState extends State<VatScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  final _repo = VatRepository();

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('VAT'),
        bottom: TabBar(controller: _tabs, tabs: const [Tab(text: 'Rates'), Tab(text: 'Payments to NBR')]),
      ),
      body: TabBarView(controller: _tabs, children: [_RatesTab(repo: _repo), _PaymentsTab(repo: _repo)]),
    );
  }
}

class _RatesTab extends StatefulWidget {
  final VatRepository repo;
  const _RatesTab({required this.repo});

  @override
  State<_RatesTab> createState() => _RatesTabState();
}

class _RatesTabState extends State<_RatesTab> {
  List<VatRateRow> _rows = [];

  @override
  void initState() {
    super.initState();
    widget.repo.rates().then((r) {
      if (mounted) setState(() => _rows = r);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      itemCount: _rows.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, i) {
        final r = _rows[i];
        return ListTile(
          title: Text(r.category),
          subtitle: Text(r.sroRef.isEmpty ? r.notes : '${r.sroRef}${r.notes.isNotEmpty ? ' — ${r.notes}' : ''}'),
          trailing: Text(
            '${r.ratePct.toStringAsFixed(r.ratePct == r.ratePct.roundToDouble() ? 0 : 2)}%',
            style: TextStyle(fontWeight: FontWeight.bold, color: r.kind == 'VAT' ? Colors.indigo : Colors.deepOrange),
          ),
        );
      },
    );
  }
}

class _PaymentsTab extends StatefulWidget {
  final VatRepository repo;
  const _PaymentsTab({required this.repo});

  @override
  State<_PaymentsTab> createState() => _PaymentsTabState();
}

class _PaymentsTabState extends State<_PaymentsTab> {
  List<VatPaymentRow> _rows = [];
  double _totalPaid = 0;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final rows = await widget.repo.payments();
    final total = await widget.repo.totalPaid();
    if (mounted) setState(() {
      _rows = rows;
      _totalPaid = total;
    });
  }

  Future<void> _addPayment() async {
    final amountCtl = TextEditingController();
    final periodCtl = TextEditingController();
    final challanCtl = TextEditingController();
    final noteCtl = TextEditingController();
    String method = 'Cash';
    final today = DateTime.now();
    final dateStr = '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('VAT Payment (to NBR)'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: amountCtl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Amount*'),
                ),
                DropdownButtonFormField<String>(
                  initialValue: method,
                  decoration: const InputDecoration(labelText: 'Payment method'),
                  items: const ['Cash', 'Bank', 'bKash', 'Nagad', 'Rocket']
                      .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                      .toList(),
                  onChanged: (v) => setDialogState(() => method = v ?? 'Cash'),
                ),
                TextField(controller: periodCtl, decoration: const InputDecoration(labelText: 'Period (যেমন 2026-11)')),
                TextField(controller: challanCtl, decoration: const InputDecoration(labelText: 'Challan no')),
                TextField(controller: noteCtl, decoration: const InputDecoration(labelText: 'Note')),
                Align(alignment: Alignment.centerLeft, child: Text('তারিখ: $dateStr', style: const TextStyle(color: Colors.black54))),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('বাতিল')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('সেভ')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final amount = double.tryParse(amountCtl.text) ?? 0;
    final err = await widget.repo.pay(
      amount: amount,
      method: method,
      whenYmd: dateStr,
      period: periodCtl.text.trim(),
      challanNo: challanCtl.text.trim(),
      note: noteCtl.text.trim(),
    );
    if (err != null) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: DraggableFab(onTap: _addPayment, label: 'Record payment', icon: Icons.add, child: Column(
        children: [
          Container(
            width: double.infinity,
            color: Theme.of(context).colorScheme.primaryContainer,
            padding: const EdgeInsets.all(12),
            child: Text('মোট NBR-কে পরিশোধ: ৳${_totalPaid.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
          Expanded(
            child: _rows.isEmpty
                ? const Center(child: Text('কোনো VAT payment রেকর্ড নেই'))
                : ListView.separated(
                    itemCount: _rows.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final r = _rows[i];
                      return ListTile(
                        title: Text('৳${r.amount.toStringAsFixed(2)}  (${r.method})'),
                        subtitle: Text('${r.date}${r.period.isNotEmpty ? '  •  ${r.period}' : ''}${r.challanNo.isNotEmpty ? '  •  Challan ${r.challanNo}' : ''}'),
                        trailing: r.voided ? const Chip(label: Text('Voided')) : null,
                      );
                    },
                  ),
          ),
        ],
      )),
    );
  }
}
