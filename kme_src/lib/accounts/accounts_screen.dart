import 'package:flutter/material.dart';

import '../reports/report_catalog.dart' show fmt;
import 'accounts_repository.dart';

/// Accounts: Cash / Bank / MFS ledger, contra transfer and opening
/// balances -- the desktop "Cash & Bank Account Ledger + Contra Transfer".
class AccountsScreen extends StatefulWidget {
  const AccountsScreen({super.key});

  @override
  State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 4, vsync: this);
  final _repo = AccountsRepository();

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Accounts (Cash / Bank / MFS)'),
        bottom: TabBar(controller: _tabs, tabs: const [Tab(text: 'Ledger'), Tab(text: 'Transfer'), Tab(text: 'Opening'), Tab(text: 'Cash Count')]),
      ),
      body: TabBarView(controller: _tabs, children: [
        _LedgerTab(repo: _repo),
        _TransferTab(repo: _repo),
        _OpeningTab(repo: _repo),
        _CashCountTab(repo: _repo),
      ]),
    );
  }
}

String _iso(DateTime d) => d.toIso8601String().substring(0, 10);

class _LedgerTab extends StatefulWidget {
  final AccountsRepository repo;
  const _LedgerTab({required this.repo});
  @override
  State<_LedgerTab> createState() => _LedgerTabState();
}

class _LedgerTabState extends State<_LedgerTab> {
  late DateTime _from;
  late DateTime _to;
  String _acc = 'All';
  final _q = TextEditingController();
  AccountSummary? _sum;
  List<AccountRow> _rows = [];
  bool _loading = true;
  String? _err;

  @override
  void initState() {
    super.initState();
    final n = DateTime.now();
    _to = DateTime(n.year, n.month, n.day);
    _from = DateTime(n.year, n.month, 1);
    _load();
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final s = await widget.repo.summary(_iso(_from), _iso(_to));
      final r = await widget.repo.movements(_iso(_from), _iso(_to));
      if (!mounted) return;
      setState(() {
        _sum = s;
        _rows = r;
        _loading = false;
        _err = null;
      });
    } catch (e) {
      if (mounted) setState(() {
        _err = '$e';
        _loading = false;
      });
    }
  }

  Future<void> _pick(bool from) async {
    final d = await showDatePicker(context: context, initialDate: from ? _from : _to, firstDate: DateTime(2000), lastDate: DateTime(2100));
    if (d == null) return;
    setState(() => from ? _from = d : _to = d);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final q = _q.text.trim().toLowerCase();
    final shown = _rows
        .where((r) => (_acc == 'All' || r.channel == _acc) && (q.isEmpty || '${r.type} ${r.ref} ${r.party} ${r.note}'.toLowerCase().contains(q)))
        .toList();
    final inn = shown.fold(0.0, (a, r) => a + r.inflow);
    final out = shown.fold(0.0, (a, r) => a + r.outflow);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(10),
        children: [
          if (_sum != null)
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final c in accountChannels)
                _Card(c, _sum!.balance(c)),
              _Card('TOTAL LIQUID', _sum!.total, strong: true),
            ]),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            OutlinedButton(onPressed: () => _pick(true), child: Text('From ${_iso(_from)}')),
            OutlinedButton(onPressed: () => _pick(false), child: Text('To ${_iso(_to)}')),
            DropdownButton<String>(
              value: _acc,
              items: [for (final c in ['All', ...accountChannels]) DropdownMenuItem(value: c, child: Text(c))],
              onChanged: (v) => setState(() => _acc = v ?? 'All'),
            ),
          ]),
          TextField(
            controller: _q,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(isDense: true, prefixIcon: Icon(Icons.search), hintText: 'Search', border: OutlineInputBorder()),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text('In: ${fmt(inn)}   Out: ${fmt(out)}   Net: ${fmt(inn - out)}', style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
          if (_loading) const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())),
          if (_err != null) Text(_err!, style: const TextStyle(color: Colors.red)),
          if (!_loading && shown.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('এই সময়ে কোনো লেনদেন নেই'))),
          for (final r in shown)
            Card(
              margin: const EdgeInsets.symmetric(vertical: 3),
              child: ListTile(
                dense: true,
                title: Text('${r.type}  •  ${r.channel}'),
                subtitle: Text('${r.date}  ${r.ref}  ${r.party}${r.note.isEmpty ? '' : '\n${r.note}'}'),
                isThreeLine: r.note.isNotEmpty,
                trailing: Text(
                  r.inflow > 0 ? '+${fmt(r.inflow)}' : '-${fmt(r.outflow)}',
                  style: TextStyle(fontWeight: FontWeight.bold, color: r.inflow > 0 ? Colors.green.shade800 : Colors.red.shade800),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  final String label;
  final double value;
  final bool strong;
  const _Card(this.label, this.value, {this.strong = false});
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 112,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: strong ? const Color(0xFFE3EEFB) : const Color(0xFFF3F6FB),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFD0D7E2)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontSize: 11, color: Colors.black54)),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(fmt(value), style: TextStyle(fontWeight: FontWeight.bold, color: value < 0 ? Colors.red : const Color(0xFF004080))),
        ),
      ]),
    );
  }
}

class _TransferTab extends StatefulWidget {
  final AccountsRepository repo;
  const _TransferTab({required this.repo});
  @override
  State<_TransferTab> createState() => _TransferTabState();
}

class _TransferTabState extends State<_TransferTab> {
  String _from = 'Cash';
  String _to = 'Bank';
  final _amt = TextEditingController();
  final _date = TextEditingController(text: _iso(DateTime.now()));
  final _ref = TextEditingController();
  final _note = TextEditingController();
  List<Map<String, Object?>> _recent = [];
  String? _msg;
  bool _err = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final r = await widget.repo.recentTransfers();
    if (mounted) setState(() => _recent = r);
  }

  Future<void> _save() async {
    final e = await widget.repo.transfer(
      from: _from,
      to: _to,
      amount: double.tryParse(_amt.text.trim()) ?? 0,
      date: _date.text.trim(),
      ref: _ref.text.trim(),
      note: _note.text.trim(),
    );
    if (!mounted) return;
    setState(() {
      _err = e != null;
      _msg = e ?? 'Transfer saved: $_from → $_to ${_amt.text}';
      if (e == null) {
        _amt.clear();
        _ref.clear();
        _note.clear();
      }
    });
    if (e == null) _reload();
  }

  Widget _drop(String label, String v, ValueChanged<String> on) => DropdownButtonFormField<String>(
        value: v,
        decoration: InputDecoration(labelText: label, isDense: true, border: const OutlineInputBorder()),
        items: [for (final c in accountChannels) DropdownMenuItem(value: c, child: Text(c))],
        onChanged: (x) => on(x ?? v),
      );

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.all(12), children: [
      const Text('🔄 Contra Fund Transfer', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(child: _drop('From', _from, (v) => setState(() => _from = v))),
        const SizedBox(width: 10),
        Expanded(child: _drop('To', _to, (v) => setState(() => _to = v))),
      ]),
      const SizedBox(height: 10),
      TextField(controller: _amt, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount', border: OutlineInputBorder())),
      const SizedBox(height: 10),
      TextField(controller: _date, decoration: const InputDecoration(labelText: 'Date (yyyy-MM-dd)', border: OutlineInputBorder())),
      const SizedBox(height: 10),
      TextField(controller: _ref, decoration: const InputDecoration(labelText: 'Ref', border: OutlineInputBorder())),
      const SizedBox(height: 10),
      TextField(controller: _note, decoration: const InputDecoration(labelText: 'Note', border: OutlineInputBorder())),
      const SizedBox(height: 12),
      FilledButton(key: const ValueKey('transfer-save'), onPressed: _save, child: const Text('Save transfer')),
      if (_msg != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_msg!, style: TextStyle(color: _err ? Colors.red : Colors.green.shade800))),
      const Divider(height: 28),
      const Text('Recent transfers', style: TextStyle(fontWeight: FontWeight.bold)),
      for (final r in _recent)
        ListTile(
          dense: true,
          title: Text('${r['from_acc']} → ${r['to_acc']}   ${fmt(r['amount'])}'),
          subtitle: Text('${r['date']}  ${r['ref_no'] ?? ''}  ${r['note'] ?? ''}'),
        ),
    ]);
  }
}

class _OpeningTab extends StatefulWidget {
  final AccountsRepository repo;
  const _OpeningTab({required this.repo});
  @override
  State<_OpeningTab> createState() => _OpeningTabState();
}

class _OpeningTabState extends State<_OpeningTab> {
  final _amt = {for (final c in accountChannels) c: TextEditingController()};
  final _date = TextEditingController(text: _iso(DateTime.now()));
  String? _msg;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rows = await widget.repo.openingRows();
    if (!mounted) return;
    for (final c in accountChannels) {
      final r = rows[c];
      if (r != null) _amt[c]!.text = '${r['amount']}';
    }
    if (rows.isNotEmpty) _date.text = '${rows.values.first['as_on']}';
    setState(() {});
  }

  Future<void> _save() async {
    String? err;
    for (final c in accountChannels) {
      final t = _amt[c]!.text.trim();
      if (t.isEmpty) continue;
      err ??= await widget.repo.setOpening(c, double.tryParse(t) ?? 0, _date.text.trim());
    }
    if (mounted) setState(() => _msg = err ?? 'Opening balances saved');
  }

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.all(12), children: [
      const Text('Opening balance of each account', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
      const SizedBox(height: 10),
      TextField(controller: _date, decoration: const InputDecoration(labelText: 'As on (yyyy-MM-dd)', border: OutlineInputBorder())),
      for (final c in accountChannels)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: TextField(
            controller: _amt[c],
            keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
            decoration: InputDecoration(labelText: c, border: const OutlineInputBorder()),
          ),
        ),
      const SizedBox(height: 12),
      FilledButton(key: const ValueKey('opening-save'), onPressed: _save, child: const Text('Save opening balances')),
      if (_msg != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_msg!)),
    ]);
  }
}

class _CashCountTab extends StatefulWidget {
  final AccountsRepository repo;
  const _CashCountTab({required this.repo});
  @override
  State<_CashCountTab> createState() => _CashCountTabState();
}

class _CashCountTabState extends State<_CashCountTab> {
  final _day = TextEditingController(text: _iso(DateTime.now()));
  final _opening = TextEditingController(text: '0');
  final _notes = TextEditingController();
  String _shift = 'Day';
  final _qty = {for (final d in AccountsRepository.cashDenoms) d: TextEditingController()};
  List<Map<String, Object?>> _counts = [];
  int? _openId;
  double _expected = 0;
  String? _msg;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final c = await widget.repo.cashCounts();
    final open = c.where((r) => '${r['status']}' == 'OPEN').toList();
    if (!mounted) return;
    setState(() {
      _counts = c;
      if (open.isNotEmpty) {
        _openId = open.first['id'] as int;
        _expected = (open.first['expected'] as num).toDouble();
      } else {
        _openId = null;
      }
    });
  }

  Future<void> _open() async {
    final id = await widget.repo.cashCountOpen(day: _day.text.trim(), shift: _shift, opening: double.tryParse(_opening.text) ?? 0);
    setState(() => _msg = 'Cash count #$id opened');
    await _reload();
  }

  double get _counted => AccountsRepository.cashDenoms.fold(0.0, (a, d) => a + d * (int.tryParse(_qty[d]!.text) ?? 0));

  Future<void> _close() async {
    final r = await widget.repo.cashCountClose(
      _openId!,
      {for (final d in AccountsRepository.cashDenoms) d: int.tryParse(_qty[d]!.text) ?? 0},
      notes: _notes.text,
    );
    for (final c in _qty.values) {
      c.clear();
    }
    setState(() => _msg = r.msg);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final os = _counted - _expected;
    return ListView(padding: const EdgeInsets.all(12), children: [
      const Text('💵 Cash Count (over / short)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
      const SizedBox(height: 10),
      if (_openId == null) ...[
        TextField(controller: _day, decoration: const InputDecoration(labelText: 'Date (yyyy-MM-dd)', border: OutlineInputBorder())),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          value: _shift,
          decoration: const InputDecoration(labelText: 'Shift', border: OutlineInputBorder(), isDense: true),
          items: [for (final s in ['Day', 'Evening', 'Night']) DropdownMenuItem(value: s, child: Text(s))],
          onChanged: (v) => setState(() => _shift = v ?? 'Day'),
        ),
        const SizedBox(height: 10),
        TextField(controller: _opening, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Opening cash', border: OutlineInputBorder())),
        const SizedBox(height: 10),
        FilledButton(key: const ValueKey('cc-open'), onPressed: _open, child: const Text('Open cash count')),
      ] else ...[
        Text('Count #$_openId is open.   Expected in drawer: ${fmt(_expected)}', style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        for (final d in AccountsRepository.cashDenoms)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(children: [
              SizedBox(width: 70, child: Text('৳ $d', style: const TextStyle(fontWeight: FontWeight.bold))),
              const Text('×  '),
              Expanded(
                child: TextField(
                  key: ValueKey('denom-$d'),
                  controller: _qty[d],
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(isDense: true, hintText: 'qty', border: OutlineInputBorder()),
                ),
              ),
              SizedBox(width: 90, child: Text(fmt(d * (int.tryParse(_qty[d]!.text) ?? 0)), textAlign: TextAlign.right)),
            ]),
          ),
        const Divider(),
        Text('Counted: ${fmt(_counted)}    ${os > 0.004 ? 'OVER' : (os < -0.004 ? 'SHORT' : 'MATCH')}: ${fmt(os.abs())}',
            style: TextStyle(fontWeight: FontWeight.bold, color: os.abs() < 0.005 ? Colors.green.shade800 : Colors.red.shade800)),
        const SizedBox(height: 8),
        TextField(controller: _notes, decoration: const InputDecoration(labelText: 'Notes', border: OutlineInputBorder())),
        const SizedBox(height: 10),
        FilledButton(key: const ValueKey('cc-close'), onPressed: _close, child: const Text('Close count')),
      ],
      if (_msg != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_msg!)),
      const Divider(height: 28),
      const Text('History', style: TextStyle(fontWeight: FontWeight.bold)),
      for (final r in _counts)
        ListTile(
          dense: true,
          title: Text('#${r['id']}  ${r['cdate']}  ${r['shift']}  ${r['status']}'),
          subtitle: Text('Expected ${fmt(r['expected'])}   Counted ${fmt(r['counted'])}   Over/Short ${fmt(r['over_short'])}'),
        ),
    ]);
  }
}
