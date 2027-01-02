import '../common/draggable_fab.dart';
import 'package:flutter/material.dart';

import 'direct_sell_reconciliation_repository.dart';

/// Ports kme.py's Direct Sell "Reconciliation Post" screen -- the only
/// place a Direct Sell bill's money ever enters the main books (see the
/// SCOPE NOTE on [DirectSellReconciliationRepository] for exactly how far
/// this goes versus the full desktop subsystem). A cashier picks a
/// calendar month, reviews the proposed totals (auto-computed from that
/// month's still-unreconciled Direct Sell bills), fills in the few
/// figures the system can't know on its own (actual cost, any adjustment
/// expense/discount, and cash actually collected), and posts -- which
/// locks those bills and books a balanced GL journal via account 1230.
class DirectSellReconciliationScreen extends StatefulWidget {
  const DirectSellReconciliationScreen({super.key});

  @override
  State<DirectSellReconciliationScreen> createState() => _DirectSellReconciliationScreenState();
}

class _DirectSellReconciliationScreenState extends State<DirectSellReconciliationScreen> {
  final _repo = DirectSellReconciliationRepository();
  List<DsReconciliation> _posted = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final posted = await _repo.listPosted();
    if (!mounted) return;
    setState(() {
      _posted = posted;
      _loading = false;
    });
  }

  Future<void> _newReconciliation() async {
    final now = DateTime.now();
    final pick = await showDialog<(String, String)>(
      context: context,
      builder: (ctx) {
        var y = now.year, m = now.month;
        var yearly = false;
        return StatefulBuilder(
          builder: (ctx, setD) => AlertDialog(
            title: const Text('পিরিয়ড বাছুন'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(spacing: 8, children: [
                  ChoiceChip(key: const Key('recon-monthly'), label: const Text('মাসিক (Monthly)'), selected: !yearly, onSelected: (_) => setD(() => yearly = false)),
                  ChoiceChip(key: const Key('recon-yearly'), label: const Text('বার্ষিক (Yearly)'), selected: yearly, onSelected: (_) => setD(() => yearly = true)),
                ]),
                const SizedBox(height: 8),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  if (!yearly) ...[
                    DropdownButton<int>(
                      value: m,
                      items: List.generate(12, (i) => i + 1).map((mm) => DropdownMenuItem(value: mm, child: Text(mm.toString().padLeft(2, '0')))).toList(),
                      onChanged: (v) => setD(() => m = v ?? m),
                    ),
                    const SizedBox(width: 12),
                  ],
                  DropdownButton<int>(
                    value: y,
                    items: List.generate(6, (i) => now.year - 3 + i).map((yy) => DropdownMenuItem(value: yy, child: Text(yy.toString()))).toList(),
                    onChanged: (v) => setD(() => y = v ?? y),
                  ),
                ]),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              FilledButton(
                key: const Key('recon-next'),
                onPressed: () => Navigator.pop(ctx, yearly ? ('YEAR', '$y') : ('MONTH', '$y-${m.toString().padLeft(2, '0')}')),
                child: const Text('Next'),
              ),
            ],
          ),
        );
      },
    );
    if (pick == null) return;
    final proposal = await _repo.buildProposal(pick.$2, type: pick.$1);
    if (!mounted) return;
    if (proposal == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Nothing to reconcile: এই পিরিয়ড পর্যন্ত কোনো অমীমাংসিত Direct Sell কার্যক্রম নেই।')),
      );
      return;
    }
    final posted = await showDialog<bool>(
      context: context,
      builder: (_) => _PostReconciliationDialog(repo: _repo, proposal: proposal),
    );
    if (posted == true) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Direct Sell Reconciliation')),
      body: DraggableFab(onTap: _newReconciliation, label: 'Reconcile a month', icon: Icons.fact_check, child: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _refresh,
              child: _posted.isEmpty
                  ? ListView(
                      children: const [
                        Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('No periods reconciled yet. Tap "Reconcile a month" to post one.'),
                        ),
                      ],
                    )
                  : ListView.builder(
                      itemCount: _posted.length,
                      itemBuilder: (context, i) {
                        final r = _posted[i];
                        return Card(
                          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          child: ListTile(
                            title: Text(r.periodKey),
                            subtitle: Text(
                              'Sales ৳${r.finalSales.toStringAsFixed(2)}  •  Cost ৳${r.actualCost.toStringAsFixed(2)}  •  '
                              'Profit ৳${r.estProfit.toStringAsFixed(2)}\n'
                              'Cash received ৳${r.cashReceived.toStringAsFixed(2)}  •  Posted ${r.postedAt}',
                            ),
                            isThreeLine: true,
                          ),
                        );
                      },
                    ),
            )),
    );
  }
}

class _PostReconciliationDialog extends StatefulWidget {
  final DirectSellReconciliationRepository repo;
  final DsReconProposal proposal;
  const _PostReconciliationDialog({required this.repo, required this.proposal});

  @override
  State<_PostReconciliationDialog> createState() => _PostReconciliationDialogState();
}

class _PostReconciliationDialogState extends State<_PostReconciliationDialog> {
  late final _salesCtl = TextEditingController(text: widget.proposal.finalSales.toStringAsFixed(2));
  late final _costCtl = TextEditingController(text: widget.proposal.estCost.toStringAsFixed(2));
  late final _expenseCtl = TextEditingController(text: '0');
  late final _discountCtl = TextEditingController(text: '0');
  late final Map<String, TextEditingController> _chCtl = {
    for (final e in widget.proposal.channels.entries) e.key: TextEditingController(text: e.value.toStringAsFixed(2)),
  };
  final _notesCtl = TextEditingController();
  bool _busy = false;
  String? _error;
  List<DsPurchaseRow> _pur = [];
  final Map<String, List<TextEditingController>> _purCtl = {}; // code -> vendor, rate, warranty, paid

  @override
  void initState() {
    super.initState();
    _loadPur();
  }

  Future<void> _loadPur() async {
    final rows = await widget.repo.purchaseRows(widget.proposal);
    if (!mounted) return;
    setState(() {
      _pur = rows;
      for (final r in rows) {
        _purCtl[r.code] = [
          TextEditingController(text: r.vendor),
          TextEditingController(text: r.rate.toStringAsFixed(2)),
          TextEditingController(text: '${r.warrantyMonths}'),
          TextEditingController(text: r.paid.toStringAsFixed(2)),
        ];
      }
      _syncCost();
    });
  }

  void _readPur() {
    for (final r in _pur) {
      final c = _purCtl[r.code]!;
      r.vendor = c[0].text.trim();
      r.rate = double.tryParse(c[1].text.trim()) ?? 0;
      r.warrantyMonths = int.tryParse(c[2].text.trim()) ?? 0;
      r.paid = double.tryParse(c[3].text.trim()) ?? 0;
    }
  }

  /// Desktop `_sync_cost_from_pur`: actual cost follows the purchase panel.
  void _syncCost() {
    _readPur();
    final tot = _pur.fold<double>(0, (a, r) => a + r.total);
    if (tot > 0) _costCtl.text = tot.toStringAsFixed(2);
  }

  Widget _purPanel() {
    if (_pur.isEmpty) return const SizedBox.shrink();
    _readPur();
    final tot = _pur.fold<double>(0, (a, r) => a + r.total);
    final paid = _pur.fold<double>(0, (a, r) => a + r.paid);
    InputDecoration d(String l) => InputDecoration(labelText: l, border: const OutlineInputBorder(), isDense: true);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Divider(),
      const Text('📦 ক্রয় তথ্য (বিক্রি মানেই ক্রয়)', style: TextStyle(fontWeight: FontWeight.bold)),
      const Text('প্রতিটি পণ্যে ভেন্ডর ও ক্রয় রেট আবশ্যক। না দিলে Post হবে না।', style: TextStyle(fontSize: 11)),
      for (final r in _pur)
        Card(
          key: Key('pur-${r.code}'),
          margin: const EdgeInsets.only(top: 6),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${r.code} · ${r.name} · পরিমাণ ${r.qty.toStringAsFixed(r.qty == r.qty.roundToDouble() ? 0 : 2)}', style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              TextField(key: Key('pur-vendor-${r.code}'), controller: _purCtl[r.code]![0], onChanged: (_) => setState(() {}), decoration: d('ভেন্ডর')),
              const SizedBox(height: 6),
              Row(children: [
                Expanded(child: TextField(key: Key('pur-rate-${r.code}'), controller: _purCtl[r.code]![1], keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(_syncCost), decoration: d('ক্রয় রেট'))),
                const SizedBox(width: 6),
                Expanded(child: TextField(key: Key('pur-wm-${r.code}'), controller: _purCtl[r.code]![2], keyboardType: TextInputType.number, decoration: d('ওয়ারেন্টি (মাস)'))),
              ]),
              const SizedBox(height: 6),
              Row(children: [
                Expanded(child: TextField(key: Key('pur-paid-${r.code}'), controller: _purCtl[r.code]![3], keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {}), decoration: d('ভেন্ডরকে পরিশোধ'))),
                const SizedBox(width: 6),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    key: Key('pur-method-${r.code}'),
                    value: r.method,
                    decoration: d('মাধ্যম'),
                    items: [for (final m in const ['Due', 'Cash', 'bKash', 'Nagad', 'Rocket', 'Bank', 'Card']) DropdownMenuItem(value: m, child: Text(m))],
                    onChanged: (v) => setState(() => r.method = v ?? 'Due'),
                  ),
                ),
              ]),
              Text('বিল ${r.total.toStringAsFixed(2)}  বাকি ${(r.total - r.paid).toStringAsFixed(2)}', style: const TextStyle(fontSize: 11)),
            ]),
          ),
        ),
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text('মোট ক্রয় ${tot.toStringAsFixed(2)} · পরিশোধ ${paid.toStringAsFixed(2)} · ভেন্ডর পাওনা ${(tot - paid).toStringAsFixed(2)}', key: const Key('pur-total'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
      ),
    ]);
  }

  double _v(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;

  Future<void> _post() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ch = {for (final e in _chCtl.entries) e.key: _v(e.value)};
      _readPur();
      await widget.repo.post(
        purchases: _pur,
        proposal: widget.proposal,
        actualCost: _v(_costCtl),
        adjExpense: _v(_expenseCtl),
        adjDiscount: _v(_discountCtl),
        cashReceived: ch.values.fold<double>(0, (a, b) => a + b),
        notes: _notesCtl.text.trim(),
        createdBy: 'mobile',
        channels: ch,
        finalSalesOverride: _v(_salesCtl),
      );
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _row(String k, double v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Row(children: [Expanded(child: Text(k)), Text(v.toStringAsFixed(2), style: const TextStyle(fontWeight: FontWeight.bold))]),
      );

  Widget _num(String label, TextEditingController c, {Key? key}) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: TextField(
          key: key,
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final p = widget.proposal;
    final expect = (double.tryParse(_salesCtl.text) ?? p.finalSales) - p.dueOutstanding + p.unappliedAdv - p.expenses;
    final chTot = _chCtl.values.fold<double>(0, (a, c) => a + _v(c));
    return AlertDialog(
      title: Text('Reconcile ${p.periodType == 'YEAR' ? 'Year ' : ''}${p.periodKey}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('অটো-প্রপোজাল (read-only)', style: TextStyle(fontWeight: FontWeight.bold)),
              Text('বিল ${p.billsCount} টি — ${p.includedMonthsText.isEmpty ? '—' : p.includedMonthsText}', style: const TextStyle(fontSize: 12)),
              _row('মোট বিক্রি', p.grossSales),
              _row('রিটার্ন (−)', p.returns),
              _row('নিট বিক্রি', p.finalSales),
              _row('বিলে পরিশোধ', p.paidAtSale),
              _row('পরবর্তী কালেকশন-ক্যাশ (+)', p.collections),
              _row('অগ্রিম জমা (+)', p.advReceived),
              _row('খরচ (−)', p.expenses),
              _row('মোট প্রাপ্ত টাকা', p.cashReceived),
              _row('বাকি (direct ট্র্যাকে)', p.dueOutstanding),
              _row('অগ্রিম অব্যবহৃত (দায়)', p.unappliedAdv),
              _row('আনুমানিক খরচ', p.estCost),
              _row('আনুমানিক লাভ', p.estProfit),
              const Divider(),
              const Text('আপনার ইনপুট (প্রি-ফিল)', style: TextStyle(fontWeight: FontWeight.bold)),
              _num('Final / Adjusted Total Sales', _salesCtl, key: const Key('recon-final-sales')),
              _num('Actual Cost (ক্রয়মূল্য)', _costCtl, key: const Key('recon-cost')),
              _num('Additional Expense (direct sell)', _expenseCtl, key: const Key('recon-expense')),
              _num('Discount / Gift adjustment', _discountCtl, key: const Key('recon-discount')),
              const SizedBox(height: 8),
              const Text('চ্যানেল-ভিত্তিক প্রাপ্তি (নিট)', style: TextStyle(fontWeight: FontWeight.bold)),
              for (final e in _chCtl.entries) _num('${e.key}   (প্রস্তাব ${(p.channels[e.key] ?? 0).toStringAsFixed(2)})', e.value, key: Key('recon-ch-${e.key}')),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'চ্যানেল-মোট ${chTot.toStringAsFixed(2)}'
                  '${(chTot - expect).abs() > 0.02 ? '   ⚠ প্রত্যাশিত ${expect.toStringAsFixed(2)} (Final Sales − বাকি + অব্যবহৃত অগ্রিম − খরচ)' : ''}',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0A7A2F)),
                ),
              ),
              _purPanel(),
              _num('Notes / মন্তব্য', _notesCtl),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!, style: const TextStyle(color: Colors.red)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(key: const Key('recon-post'), onPressed: _busy ? null : _post, child: _busy ? const _Spinner() : const Text('Post')),
      ],
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner();
  @override
  Widget build(BuildContext context) => const SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
}
