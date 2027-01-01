import 'package:flutter/material.dart';

import '../common/draggable_fab.dart';
import 'ds_money_repository.dart';

String _f(double v) => v.toStringAsFixed(2);

void _msg(BuildContext c, String s) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(s)));

Widget _warn(String s) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Text(s, style: const TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: Color(0xFFB35C00))),
    );

Widget _chDrop(List<String> ch, String v, ValueChanged<String> on, {Key? key}) => DropdownButtonFormField<String>(
      key: key,
      value: ch.contains(v) ? v : null,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'চ্যানেল / Channel', border: OutlineInputBorder(), isDense: true),
      items: [for (final c in ch) DropdownMenuItem(value: c, child: Text(c))],
      onChanged: (x) => on(x ?? v),
    );

InputDecoration _dec(String l) => InputDecoration(labelText: l, border: const OutlineInputBorder(), isDense: true);

// =====================================================================
// Direct Sell Due Collection (isolated)
// =====================================================================
class DsCollectionScreen extends StatefulWidget {
  const DsCollectionScreen({super.key});
  @override
  State<DsCollectionScreen> createState() => _DsCollectionScreenState();
}

class _DsCollectionScreenState extends State<DsCollectionScreen> {
  final _repo = DsMoneyRepository();
  final _q = TextEditingController();
  final _amt = TextEditingController();
  final _note = TextEditingController();
  final _date = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
  List<DsBillDue> _bills = [];
  List<DsCollectionRow> _hist = [];
  List<String> _ch = ['Cash'];
  String _channel = 'Cash';
  String _mode = 'selected';
  final Set<String> _sel = {};
  bool _adv = false;
  double _advOpen = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ch = await _repo.channels();
    final b = await _repo.openBills(q: _q.text);
    final h = await _repo.collections();
    _sel.removeWhere((x) => !b.any((e) => e.billNo == x));
    if (mounted) setState(() { _ch = ch; _bills = b; _hist = h; });
    _fill();
  }

  List<DsBillDue> get _picked => [for (final b in _bills) if (_sel.contains(b.billNo)) b];

  Future<void> _fill() async {
    final live = _picked.fold<double>(0, (s, b) => s + b.live);
    // FIFO auto leaves the amount for the cashier; selecting/searching must
    // not silently replace it with the live-due total.
    if (_mode != 'partial' && _mode != 'fifo') _amt.text = live == 0 ? '' : _f(live);
    final ph = _picked.isNotEmpty
        ? _picked.first.phone
        : _mode == 'fifo' && _bills.isNotEmpty
            ? _bills.first.phone
            : '';
    final a = ph.isEmpty ? 0.0 : await _repo.advanceOpenFor(ph);
    if (mounted) setState(() { _advOpen = a; if (a <= 0.004) _adv = false; });
  }

  Future<void> _save() async {
    try {
      final r = await _repo.saveCollection(
        bills: _picked,
        mode: _mode,
        amount: double.tryParse(_amt.text.trim()) ?? 0,
        channel: _channel,
        date: _date.text.trim(),
        note: _note.text.trim(),
        useAdvance: _adv,
        query: _q.text,
      );
      _amt.clear(); _note.clear(); _sel.clear();
      if (mounted) _msg(context, 'Direct Sell কালেকশন সংরক্ষিত (isolated)। Receipt: $r');
      await _load();
    } catch (e) {
      if (mounted) _msg(context, '$e');
    }
  }

  Future<void> _del(DsCollectionRow r) async {
    try {
      await _repo.deleteCollection(r.id);
      await _load();
    } catch (e) {
      if (mounted) _msg(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _bills.fold<double>(0, (s, b) => s + b.live);
    return Scaffold(
      appBar: AppBar(title: const Text('💰 Direct Sell Due Collection'), actions: [
        IconButton(key: const Key('dsc-refresh'), icon: const Icon(Icons.refresh), onPressed: _load),
      ]),
      body: DraggableFab(onTap: _save, label: 'Save', icon: Icons.save, child: ListView(padding: const EdgeInsets.only(bottom: 90), children: [
          _warn('⚠ এখানে আদায় মূল Customer Due / Collection রিপোর্টে যাবে না — শুধু Direct Sell channel-watch ও মীমাংসায় যাবে।'),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(children: [
              Row(children: [
                Expanded(child: TextField(key: const Key('dsc-search'), controller: _q, decoration: _dec('সার্চ (নাম/মোবাইল/বিল)'), onChanged: (_) => _load())),
                const SizedBox(width: 8),
                SizedBox(width: 130, child: TextField(controller: _date, decoration: _dec('তারিখ'))),
              ]),
              const SizedBox(height: 8),
              Wrap(spacing: 4, children: [
                for (final m in const [
                  ['full', 'নির্বাচিতের পুরো বাকি'],
                  ['partial', 'আংশিক'],
                  ['selected', 'ভাগ করে (ক্রমানুসারে)'],
                  ['fifo', 'FIFO auto (সার্চের ক্লায়েন্ট)'],
                ])
                  ChoiceChip(key: Key('dsc-mode-${m[0]}'), label: Text(m[1]), selected: _mode == m[0], onSelected: (_) { setState(() => _mode = m[0]); _fill(); }),
              ]),
              if (_mode == 'fifo' && _sel.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Align(alignment: Alignment.centerLeft, child: Text('FIFO auto: নাম/মোবাইল/বিল সার্চ করুন; oldest open invoice আগে allocated হবে।', style: TextStyle(fontSize: 11)))),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: TextField(key: const Key('dsc-amount'), controller: _amt, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: _dec('পরিমাণ (BDT)'))),
                const SizedBox(width: 8),
                Expanded(child: _chDrop(_ch, _channel, (v) => setState(() => _channel = v), key: const Key('dsc-channel'))),
              ]),
              const SizedBox(height: 8),
              TextField(controller: _note, decoration: _dec('নোট')),
              if (_advOpen > 0.004)
                CheckboxListTile(
                  key: const Key('dsc-use-advance'),
                  dense: true,
                  value: _adv,
                  onChanged: (v) => setState(() => _adv = v ?? false),
                  title: Text('অগ্রিম ব্যবহার করুন (Open ${_f(_advOpen)})'),
                ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: FilledButton.icon(key: const Key('dsc-save'), onPressed: _save, icon: const Icon(Icons.save), label: const Text('Save Collection'))),
              ]),
              const SizedBox(height: 6),
              Align(alignment: Alignment.centerLeft, child: Text('open ইনভয়েস: ${_bills.length}টি  |  মোট Live Due: ${_f(total)} BDT', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF006600)))),
            ]),
          ),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: Text('Direct Sell বিল (বাকিসহ)', style: TextStyle(fontWeight: FontWeight.bold))),
          for (final b in _bills)
            CheckboxListTile(
              key: Key('dsc-bill-${b.billNo}'),
              dense: true,
              value: _sel.contains(b.billNo),
              onChanged: (v) { setState(() { v == true ? _sel.add(b.billNo) : _sel.remove(b.billNo); }); _fill(); },
              title: Text('${b.billNo}  •  ${b.name}'),
              subtitle: Text('${b.date}  ${b.phone}\nTotal ${_f(b.total)}  Paid ${_f(b.paid)}  Due ${_f(b.due)}  Collected ${_f(b.collected)}'),
              secondary: Text(_f(b.live), style: const TextStyle(fontWeight: FontWeight.bold)),
              isThreeLine: true,
            ),
          const Divider(),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: Text('কালেকশন ইতিহাস', style: TextStyle(fontWeight: FontWeight.bold))),
          for (final h in _hist)
            ListTile(
              key: Key('dsc-hist-${h.id}'),
              dense: true,
              title: Text('${h.receipt}  •  ${h.name}'),
              subtitle: Text('${h.date}  ${h.channel}  [${h.bills}]  ${h.recon.isEmpty ? 'অমীমাংসিত' : h.recon}'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(_f(h.amount), style: const TextStyle(fontWeight: FontWeight.bold)),
                IconButton(key: Key('dsc-del-${h.id}'), icon: const Icon(Icons.delete_outline), onPressed: () => _del(h)),
              ]),
            ),
        ]),
      ),
    );
  }
}

// =====================================================================
// Direct Sell Advance (isolated)
// =====================================================================
class DsAdvanceScreen extends StatefulWidget {
  const DsAdvanceScreen({super.key});
  @override
  State<DsAdvanceScreen> createState() => _DsAdvanceScreenState();
}

class _DsAdvanceScreenState extends State<DsAdvanceScreen> {
  final _repo = DsMoneyRepository();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _amt = TextEditingController();
  final _note = TextEditingController();
  final _date = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
  List<DsAdvanceRow> _rows = [];
  List<String> _ch = ['Cash'];
  String _channel = 'Cash';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ch = await _repo.channels();
    final r = await _repo.advances();
    if (mounted) setState(() { _ch = ch; _rows = r; });
  }

  Future<void> _save() async {
    try {
      await _repo.saveAdvance(name: _name.text, phone: _phone.text, amount: double.tryParse(_amt.text.trim()) ?? 0, channel: _channel, date: _date.text.trim(), note: _note.text.trim());
      _amt.clear(); _note.clear();
      if (mounted) _msg(context, 'অগ্রিম সংরক্ষিত (isolated)।');
      await _load();
    } catch (e) {
      if (mounted) _msg(context, '$e');
    }
  }

  Future<void> _apply(DsAdvanceRow r) async {
    if (r.recon.isNotEmpty || r.open <= 0.004) {
      _msg(context, 'এই অগ্রিম আগেই বসানো/পোস্টেড।');
      return;
    }
    final bills = (await _repo.openBills(q: r.phone))
        .where((b) => b.phone == r.phone)
        .toList();
    if (!mounted) return;
    if (bills.isEmpty) {
      _msg(context, 'এই ক্লায়েন্টের বাকি-সহ কোনো Direct Sell বিল নেই।');
      return;
    }
    final amount = TextEditingController(text: r.open.toStringAsFixed(2));
    var billNo = bills.first.billNo;
    final receipt = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('অগ্রিম → বিলে বসান\n${r.name} ${r.phone}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                key: const Key('dsa-apply-bill'),
                value: billNo,
                isExpanded: true,
                decoration: _dec('বিল'),
                items: [for (final b in bills) DropdownMenuItem(value: b.billNo, child: Text('${b.billNo} (live ${_f(b.live)})'))],
                onChanged: (v) => setDialogState(() => billNo = v ?? billNo),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('dsa-apply-amount'),
                controller: amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: _dec('পরিমাণ (BDT)'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
            FilledButton(
              key: const Key('dsa-apply-save'),
              onPressed: () async {
                try {
                  final result = await _repo.applyAdvance(
                    advanceId: r.id,
                    billNo: billNo,
                    amount: double.tryParse(amount.text.trim()) ?? 0,
                  );
                  Navigator.pop(dialogContext, result);
                } catch (e) {
                  ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content: Text('$e')));
                }
              },
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    amount.dispose();
    if (receipt != null && mounted) {
      _msg(context, 'অগ্রিম $receipt বিলে বসানো হয়েছে।');
      await _load();
    }
  }

  Future<void> _del(DsAdvanceRow r) async {
    try {
      await _repo.deleteAdvance(r.id);
      await _load();
    } catch (e) {
      if (mounted) _msg(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final open = _rows.where((r) => r.status == 'Open').fold<double>(0, (s, r) => s + r.open);
    return Scaffold(
      appBar: AppBar(title: const Text('💵 Direct Sell Advance')),
      body: DraggableFab(onTap: _save, label: 'Save', icon: Icons.save, child: ListView(padding: const EdgeInsets.only(bottom: 90), children: [
          _warn('⚠ অগ্রিম মূল হিসাবে যাবে না — Channel Watch ও মীমাংসায় যাবে।'),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(children: [
              TextField(key: const Key('dsa-name'), controller: _name, decoration: _dec('ক্লায়েন্টের নাম')),
              const SizedBox(height: 8),
              TextField(key: const Key('dsa-phone'), controller: _phone, keyboardType: TextInputType.phone, decoration: _dec('মোবাইল')),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: TextField(key: const Key('dsa-amount'), controller: _amt, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: _dec('পরিমাণ (BDT)'))),
                const SizedBox(width: 8),
                SizedBox(width: 130, child: TextField(controller: _date, decoration: _dec('তারিখ'))),
              ]),
              const SizedBox(height: 8),
              _chDrop(_ch, _channel, (v) => setState(() => _channel = v), key: const Key('dsa-channel')),
              const SizedBox(height: 8),
              TextField(controller: _note, decoration: _dec('নোট')),
              const SizedBox(height: 8),
              SizedBox(width: double.infinity, child: FilledButton.icon(key: const Key('dsa-save'), onPressed: _save, icon: const Icon(Icons.save), label: const Text('Save Advance'))),
              const SizedBox(height: 6),
              Align(alignment: Alignment.centerLeft, child: Text('মোট Open অগ্রিম: ${_f(open)} BDT', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF006600)))),
            ]),
          ),
          for (final r in _rows)
            ListTile(
              key: Key('dsa-row-${r.id}'),
              dense: true,
              title: Text('${r.name}  ${r.phone}'),
              subtitle: Text('${r.date}  ${r.channel}  ${r.status}  ব্যবহৃত ${_f(r.applied)}  ${r.recon.isEmpty ? 'অমীমাংসিত' : r.recon}'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(_f(r.amount), style: const TextStyle(fontWeight: FontWeight.bold)),
                IconButton(key: Key('dsa-apply-${r.id}'), tooltip: 'Apply to Bill', icon: const Icon(Icons.arrow_forward), onPressed: () => _apply(r)),
                IconButton(key: Key('dsa-del-${r.id}'), icon: const Icon(Icons.delete_outline), onPressed: () => _del(r)),
              ]),
            ),
        ]),
      ),
    );
  }
}

// =====================================================================
// Direct Sell Expense (isolated)
// =====================================================================
class DsExpenseScreen extends StatefulWidget {
  const DsExpenseScreen({super.key});
  @override
  State<DsExpenseScreen> createState() => _DsExpenseScreenState();
}

class _DsExpenseScreenState extends State<DsExpenseScreen> {
  final _repo = DsMoneyRepository();
  final _cat = TextEditingController();
  final _amt = TextEditingController();
  final _note = TextEditingController();
  final _date = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
  List<DsExpenseRow> _rows = [];
  List<String> _ch = ['Cash'];
  List<String> _cats = [];
  String _channel = 'Cash';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ch = await _repo.channels();
    final c = await _repo.expenseCategories();
    final r = await _repo.expenses();
    if (mounted) setState(() { _ch = ch; _cats = c; _rows = r; });
  }

  Future<void> _save() async {
    try {
      await _repo.saveExpense(category: _cat.text, amount: double.tryParse(_amt.text.trim()) ?? 0, channel: _channel, date: _date.text.trim(), note: _note.text.trim());
      _amt.clear(); _note.clear();
      if (mounted) _msg(context, 'Direct Sell খরচ সংরক্ষিত (isolated)।');
      await _load();
    } catch (e) {
      if (mounted) _msg(context, '$e');
    }
  }

  Future<void> _del(DsExpenseRow r) async {
    try {
      await _repo.deleteExpense(r.id);
      await _load();
    } catch (e) {
      if (mounted) _msg(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _rows.where((r) => r.recon.isEmpty).fold<double>(0, (s, r) => s + r.amount);
    return Scaffold(
      appBar: AppBar(title: const Text('🧾 Direct Sell Expense')),
      body: DraggableFab(onTap: _save, label: 'Save', icon: Icons.save, child: ListView(padding: const EdgeInsets.only(bottom: 90), children: [
          _warn('⚠ এই খরচ মূল Expense রিপোর্টে যাবে না — Channel Watch ও মীমাংসায় যাবে।'),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(children: [
              TextField(key: const Key('dse-category'), controller: _cat, decoration: _dec('খাত / Category')),
              Wrap(spacing: 4, children: [for (final c in _cats) ActionChip(label: Text(c), onPressed: () => setState(() => _cat.text = c))]),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: TextField(key: const Key('dse-amount'), controller: _amt, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: _dec('পরিমাণ (BDT)'))),
                const SizedBox(width: 8),
                SizedBox(width: 130, child: TextField(controller: _date, decoration: _dec('তারিখ'))),
              ]),
              const SizedBox(height: 8),
              _chDrop(_ch, _channel, (v) => setState(() => _channel = v), key: const Key('dse-channel')),
              const SizedBox(height: 8),
              TextField(controller: _note, decoration: _dec('নোট')),
              const SizedBox(height: 8),
              SizedBox(width: double.infinity, child: FilledButton.icon(key: const Key('dse-save'), onPressed: _save, icon: const Icon(Icons.save), label: const Text('Save Expense'))),
              const SizedBox(height: 6),
              Align(alignment: Alignment.centerLeft, child: Text('অমীমাংসিত মোট খরচ: ${_f(total)} BDT', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF006600)))),
            ]),
          ),
          for (final r in _rows)
            ListTile(
              key: Key('dse-row-${r.id}'),
              dense: true,
              title: Text('${r.category}  •  ${r.channel}'),
              subtitle: Text('${r.date}  ${r.note}  ${r.recon.isEmpty ? 'অমীমাংসিত' : r.recon}'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(_f(r.amount), style: const TextStyle(fontWeight: FontWeight.bold)),
                IconButton(key: Key('dse-del-${r.id}'), icon: const Icon(Icons.delete_outline), onPressed: () => _del(r)),
              ]),
            ),
        ]),
      ),
    );
  }
}

// =====================================================================
// Direct Sell Sales Return / Refund (isolated)
// =====================================================================
class DsReturnScreen extends StatefulWidget {
  const DsReturnScreen({super.key});
  @override
  State<DsReturnScreen> createState() => _DsReturnScreenState();
}

class _DsReturnScreenState extends State<DsReturnScreen> {
  final _repo = DsMoneyRepository();
  final _q = TextEditingController();
  final _ref = TextEditingController();
  final _note = TextEditingController();
  final _date = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
  List<DsReturnBill> _bills = [];
  List<DsReturnRow> _hist = [];
  List<DsReturnItem> _items = [];
  final Map<int, TextEditingController> _qty = {};
  List<String> _ch = ['Cash'];
  String _channel = 'Cash';
  String _goods = DsMoneyRepository.goodsActions.keys.first;
  String? _bill;
  double _live = 0, _value = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ch = await _repo.channels();
    final b = await _repo.returnBills(q: _q.text);
    final h = await _repo.returns();
    if (mounted) setState(() { _ch = ch; _bills = b; _hist = h; });
  }

  Future<void> _pick(String billNo) async {
    final it = await _repo.returnItems(billNo);
    final live = await _repo.liveDue(billNo);
    for (final c in _qty.values) { c.dispose(); }
    _qty.clear();
    for (final i in it) { _qty[i.id] = TextEditingController(text: '0'); }
    if (mounted) setState(() { _bill = billNo; _items = it; _live = live; });
    await _auto();
  }

  Map<int, double> _qtys() => {for (final e in _qty.entries) e.key: double.tryParse(e.value.text.trim()) ?? 0};

  Future<void> _auto() async {
    if (_bill == null) return;
    final q = _qtys();
    final gross = _items.fold<double>(0, (s, i) => s + (q[i.id] ?? 0) * i.price);
    final v = await _repo.returnValue(_bill!, gross);
    final cash = (v - _live) < 0 ? 0.0 : v - _live;
    if (mounted) setState(() { _value = v; _ref.text = _f(cash); });
  }

  Future<void> _save() async {
    if (_bill == null) { _msg(context, 'একটি Direct Sell বিল নির্বাচন করুন।'); return; }
    try {
      final r = await _repo.saveReturn(
        billNo: _bill!, qtys: _qtys(), refund: double.tryParse(_ref.text.trim()) ?? 0,
        channel: _channel, goodsAction: _goods, date: _date.text.trim(), note: _note.text.trim());
      _note.clear();
      if (mounted) _msg(context, 'Direct Sell রিটার্ন সংরক্ষিত (isolated)। Return No: $r');
      await _load();
      await _pick(_bill!);
    } catch (e) {
      if (mounted) _msg(context, '$e');
    }
  }

  Future<void> _del(DsReturnRow r) async {
    try {
      await _repo.deleteReturn(r.id);
      await _load();
      if (_bill != null) await _pick(_bill!);
    } catch (e) {
      if (mounted) _msg(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('↩ Direct Sell Return / Refund')),
      body: DraggableFab(
        onTap: _save, label: 'Save Return', icon: Icons.save,
        child: ListView(padding: const EdgeInsets.only(bottom: 90), children: [
          _warn('⚠ সেভ করলে মূল স্টক/হিসাব বদলায় না। ফেরত মালের প্রভাব মীমাংসা পোস্টের সময় পড়বে।'),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(children: [
              Row(children: [
                Expanded(child: TextField(key: const Key('dsr-search'), controller: _q, decoration: _dec('বিল/ক্লায়েন্ট সার্চ'), onChanged: (_) => _load())),
                const SizedBox(width: 8),
                SizedBox(width: 130, child: TextField(controller: _date, decoration: _dec('তারিখ'))),
              ]),
              const SizedBox(height: 8),
              _chDrop(_ch, _channel, (v) => setState(() => _channel = v), key: const Key('dsr-channel')),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                key: const Key('dsr-goods'),
                value: _goods,
                isExpanded: true,
                decoration: _dec('ফেরত মাল কোথায় গেল'),
                items: [for (final k in DsMoneyRepository.goodsActions.keys) DropdownMenuItem(value: k, child: Text(k, overflow: TextOverflow.ellipsis))],
                onChanged: (v) => setState(() => _goods = v ?? _goods),
              ),
              const SizedBox(height: 8),
              TextField(controller: _note, decoration: _dec('কারণ / নোট')),
            ]),
          ),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: Text('Direct Sell বিল', style: TextStyle(fontWeight: FontWeight.bold))),
          for (final b in _bills)
            ListTile(
              key: Key('dsr-bill-${b.billNo}'),
              dense: true,
              selected: _bill == b.billNo,
              title: Text('${b.billNo}  •  ${b.name}'),
              subtitle: Text('${b.date}  ${b.phone}'),
              trailing: Text(_f(b.total), style: const TextStyle(fontWeight: FontWeight.bold)),
              onTap: () => _pick(b.billNo),
            ),
          if (_bill != null) ...[
            const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text('আইটেম — ফেরত পরিমাণ লিখুন ($_bill)   বাকি: ${_f(_live)}', style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
            for (final i in _items)
              ListTile(
                key: Key('dsr-item-${i.id}'),
                dense: true,
                title: Text(i.name),
                subtitle: Text('বিক্রি ${i.sold}  ফেরতযোগ্য ${i.avail}  দাম ${_f(i.price)}'),
                trailing: SizedBox(
                  width: 80,
                  child: TextField(
                    key: Key('dsr-qty-${i.id}'),
                    controller: _qty[i.id],
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: _dec('Qty'),
                    onChanged: (_) => _auto(),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(children: [
                Align(alignment: Alignment.centerLeft, child: Text('ফেরত মালের মূল্য (ডিসকাউন্টসহ): ${_f(_value)}')),
                const SizedBox(height: 6),
                TextField(key: const Key('dsr-refund'), controller: _ref, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: _dec('মোট রিফান্ড (BDT) — নগদ ফেরত')),
                const SizedBox(height: 8),
                SizedBox(width: double.infinity, child: FilledButton.icon(key: const Key('dsr-save'), onPressed: _save, icon: const Icon(Icons.save), label: const Text('Save Return'))),
              ]),
            ),
          ],
          const Divider(),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: Text('রিটার্ন ইতিহাস', style: TextStyle(fontWeight: FontWeight.bold))),
          for (final h in _hist)
            ListTile(
              key: Key('dsr-hist-${h.id}'),
              dense: true,
              title: Text('${h.no}  •  ${h.bill}  •  ${h.name}'),
              subtitle: Text('${h.date}  ${h.channel}  ${h.goods}  ${h.recon.isEmpty ? 'অমীমাংসিত' : h.recon}'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(_f(h.amount), style: const TextStyle(fontWeight: FontWeight.bold)),
                IconButton(key: Key('dsr-del-${h.id}'), icon: const Icon(Icons.delete_outline), onPressed: () => _del(h)),
              ]),
            ),
        ]),
      ),
    );
  }
}
