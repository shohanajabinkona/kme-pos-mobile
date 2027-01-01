import 'package:flutter/material.dart';

import 'gl_opening_repository.dart';
import 'gl_repository.dart';

class AccountingScreen extends StatefulWidget {
  const AccountingScreen({super.key});

  @override
  State<AccountingScreen> createState() => _AccountingScreenState();
}

class _AccountingScreenState extends State<AccountingScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 5, vsync: this);
  final _repo = GlRepository();

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Accounting (GL)'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: 'Trial Balance'),
            Tab(text: 'New Entry'),
            Tab(text: 'Journal'),
            Tab(text: 'Chart'),
            Tab(text: 'Opening/Stock'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          _TrialBalanceTab(repo: _repo),
          _NewJournalTab(repo: _repo),
          _JournalListTab(repo: _repo),
          _ChartTab(repo: _repo),
          const _OpeningStockTab(),
        ],
      ),
    );
  }
}

class _TrialBalanceTab extends StatefulWidget {
  final GlRepository repo;
  const _TrialBalanceTab({required this.repo});

  @override
  State<_TrialBalanceTab> createState() => _TrialBalanceTabState();
}

class _TrialBalanceTabState extends State<_TrialBalanceTab> {
  List<TrialBalanceRow> _rows = [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final rows = await widget.repo.trialBalance();
      if (mounted) setState(() => _rows = rows);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Trial balance লোড করতে সমস্যা: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final totalDr = _rows.fold<double>(0, (s, r) => s + r.debit);
    final totalCr = _rows.fold<double>(0, (s, r) => s + r.credit);
    return RefreshIndicator(
      onRefresh: _reload,
      child: _rows.isEmpty
          ? ListView(
              children: const [
                Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'কোনো journal posted হয়নি এখনো। "New Entry" ট্যাব থেকে একটা journal post করুন।',
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            )
          : ListView(
              children: [
                ..._rows.map((r) => ListTile(
                      title: Text('${r.code}  ${r.name}'),
                      subtitle: Text(r.aclass),
                      trailing: Text(
                        r.debit > 0 ? '৳${r.debit.toStringAsFixed(2)} Dr' : '৳${r.credit.toStringAsFixed(2)} Cr',
                      ),
                    )),
                const Divider(),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Total Dr: ৳${totalDr.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold)),
                      Text('Total Cr: ৳${totalCr.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold)),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

class _JournalListTab extends StatefulWidget {
  final GlRepository repo;
  const _JournalListTab({required this.repo});

  @override
  State<_JournalListTab> createState() => _JournalListTabState();
}

class _JournalListTabState extends State<_JournalListTab> {
  List<JournalRow> _rows = [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final rows = await widget.repo.recentJournals();
      if (mounted) setState(() => _rows = rows);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Journal লোড করতে সমস্যা: $e')));
      }
    }
  }

  Future<void> _showLines(JournalRow j) async {
    List<Map<String, Object?>> lines;
    try {
      lines = await widget.repo.linesFor(j.id);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Journal lines লোড করতে সমস্যা: $e')));
      }
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Journal #${j.id}'),
        content: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: lines
                .map((l) => ListTile(
                      dense: true,
                      title: Text('${l['account_code']}'),
                      subtitle: Text((l['memo'] as String?) ?? ''),
                      trailing: Text(
                        (l['debit'] as num) > 0
                            ? '৳${(l['debit'] as num).toStringAsFixed(2)} Dr'
                            : '৳${(l['credit'] as num).toStringAsFixed(2)} Cr',
                      ),
                    ))
                .toList(),
          ),
        ),
        actions: [
          if (j.status == 'POSTED')
            TextButton(
              key: const ValueKey('journal-reverse'),
              onPressed: () async {
                Navigator.pop(context);
                await _reverse(j);
              },
              child: const Text('Reverse'),
            ),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK')),
        ],
      ),
    );
  }

  Future<void> _reverse(JournalRow j) async {
    final reason = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Reverse journal #${j.id}?'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('একটা উল্টো এন্ট্রি হবে। পুরনো এন্ট্রি মুছবে না।'),
            TextField(key: const ValueKey('reverse-reason'), controller: reason, decoration: const InputDecoration(labelText: 'Reason')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(key: const ValueKey('reverse-confirm'), onPressed: () => Navigator.pop(ctx, true), child: const Text('Reverse')),
        ],
      ),
    );
    if (go != true) return;
    final r = await widget.repo.unpost(j.id, reason: reason.text.trim(), user: 'mobile');
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(r.message)));
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _reload,
      child: _rows.isEmpty
          ? ListView(children: const [Padding(padding: EdgeInsets.all(24), child: Text('কোনো journal নেই'))])
          : ListView.separated(
              itemCount: _rows.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final j = _rows[i];
                return ListTile(
                  title: Text('#${j.id}  ${j.description}'),
                  subtitle: Text('${j.jdate}  •  ${j.srcType}${j.srcNo.isNotEmpty ? ' ${j.srcNo}' : ''}${j.status == 'REVERSED' ? '  •  REVERSED' : ''}'),
                  trailing: Text('৳${j.amount.toStringAsFixed(2)}'),
                  onTap: () => _showLines(j),
                );
              },
            ),
    );
  }
}

class _NewJournalTab extends StatefulWidget {
  final GlRepository repo;
  const _NewJournalTab({required this.repo});

  @override
  State<_NewJournalTab> createState() => _NewJournalTabState();
}

class _LineDraft {
  String accountCode = '';
  final amountCtl = TextEditingController();
  bool isDebit = true;
  final memoCtl = TextEditingController();
}

class _NewJournalTabState extends State<_NewJournalTab> {
  final _descCtl = TextEditingController();
  List<GlAccount> _accounts = [];
  final List<_LineDraft> _lines = [_LineDraft(), _LineDraft()];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.repo.accounts().then((a) {
      if (mounted) setState(() => _accounts = a);
    }).catchError((e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Accounts লোড করতে সমস্যা: $e')));
      }
    });
  }

  Future<void> _post() async {
    if (_descCtl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Description দিন')));
      return;
    }
    final glLines = <GlLineInput>[];
    for (final l in _lines) {
      final amt = double.tryParse(l.amountCtl.text) ?? 0;
      if (l.accountCode.isEmpty || amt <= 0) continue;
      glLines.add(GlLineInput(
        accountCode: l.accountCode,
        debit: l.isDebit ? amt : 0,
        credit: l.isDebit ? 0 : amt,
        memo: l.memoCtl.text.trim(),
      ));
    }
    setState(() => _busy = true);
    final now = DateTime.now();
    final dateStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    try {
      final result = await widget.repo.post(
        jdate: dateStr,
        srcType: 'MANUAL',
        description: _descCtl.text.trim(),
        lines: glLines,
        createdBy: 'mobile',
      );
      if (mounted) setState(() => _busy = false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result.message)));
      if (result.ok) {
        setState(() {
          _descCtl.clear();
          for (final l in _lines) {
            l.amountCtl.clear();
            l.memoCtl.clear();
          }
        });
      }
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Journal post হয়নি: $e')));
      }
    }
  }

  Widget _lineRow(_LineDraft l, int i) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          children: [
            DropdownButtonFormField<String>(
              key: ValueKey('gl-account-$i'),
              initialValue: l.accountCode.isEmpty ? null : l.accountCode,
              decoration: const InputDecoration(labelText: 'Account'),
              isExpanded: true,
              items: _accounts
                  .map((a) => DropdownMenuItem(value: a.code, child: Text('${a.code} ${a.name}', overflow: TextOverflow.ellipsis)))
                  .toList(),
              onChanged: (v) => setState(() => l.accountCode = v ?? ''),
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: ValueKey('gl-amount-$i'),
                    controller: l.amountCtl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Amount'),
                  ),
                ),
                const SizedBox(width: 8),
                ToggleButtons(
                  isSelected: [l.isDebit, !l.isDebit],
                  onPressed: (idx) => setState(() => l.isDebit = idx == 0),
                  children: const [Padding(padding: EdgeInsets.all(8), child: Text('Dr')), Padding(padding: EdgeInsets.all(8), child: Text('Cr'))],
                ),
                if (_lines.length > 2)
                  IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _lines.removeAt(i))),
              ],
            ),
            TextField(key: ValueKey('gl-memo-$i'), controller: l.memoCtl, decoration: const InputDecoration(labelText: 'Memo (optional)')),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(key: const ValueKey('gl-description'), controller: _descCtl, decoration: const InputDecoration(labelText: 'Description*')),
          const SizedBox(height: 8),
          const Text('Lines (মোট Dr = মোট Cr হতে হবে)', style: TextStyle(fontWeight: FontWeight.bold)),
          for (int i = 0; i < _lines.length; i++) _lineRow(_lines[i], i),
          TextButton.icon(
            onPressed: () => setState(() => _lines.add(_LineDraft())),
            icon: const Icon(Icons.add),
            label: const Text('আরেকটা লাইন যোগ করুন'),
          ),
          const SizedBox(height: 8),
          FilledButton(
            key: const ValueKey('gl-post'),
            onPressed: _busy ? null : _post,
            child: _busy ? const CircularProgressIndicator() : const Text('Post Journal'),
          ),
        ],
      ),
    );
  }
}

class _ChartTab extends StatefulWidget {
  final GlRepository repo;
  const _ChartTab({required this.repo});

  @override
  State<_ChartTab> createState() => _ChartTabState();
}

class _ChartTabState extends State<_ChartTab> {
  late final Future<List<({GlAccount account, double balance, bool active})>> _future = widget.repo.chart();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: _future,
      builder: (context, snap) {
        if (snap.hasError) return Padding(padding: const EdgeInsets.all(16), child: Text('${snap.error}'));
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        final rows = snap.data!;
        final items = <Widget>[];
        String? cls;
        for (final r in rows) {
          if (r.account.aclass != cls) {
            cls = r.account.aclass;
            items.add(Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Text(cls, style: TextStyle(fontWeight: FontWeight.bold, color: Theme.of(context).colorScheme.primary)),
            ));
          }
          items.add(ListTile(
            dense: true,
            title: Text('${r.account.code}  ${r.account.name}${r.active ? '' : '  (inactive)'}'),
            subtitle: Text('Normal: ${r.account.normal}'),
            trailing: Text('৳${r.balance.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.bold, color: r.balance < 0 ? Colors.red : null)),
          ));
        }
        return ListView(children: items);
      },
    );
  }
}

class _OpeningStockTab extends StatefulWidget {
  const _OpeningStockTab();
  @override
  State<_OpeningStockTab> createState() => _OpeningStockTabState();
}

class _OpeningStockTabState extends State<_OpeningStockTab> {
  final _repo = GlOpeningRepository();
  final _asof = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
  final _ctl = {for (final k in ['stock', 'ar', 'cash', 'bank', 'ap']) k: TextEditingController()};
  final _physical = TextEditingController();
  final _reason = TextEditingController();
  OpeningSuggestion? _sug;
  StockBook? _book;
  String? _msg;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _suggest();
  }

  Future<void> _suggest() async {
    setState(() => _busy = true);
    try {
      final s = await _repo.suggest(_asof.text.trim());
      final b = await _repo.stockBook();
      if (!mounted) return;
      setState(() {
        _sug = s;
        _book = b;
        _ctl['stock']!.text = s.stock.toStringAsFixed(2);
        _ctl['ar']!.text = s.ar.toStringAsFixed(2);
        _ctl['cash']!.text = s.cash.toStringAsFixed(2);
        _ctl['bank']!.text = s.bank.toStringAsFixed(2);
        _ctl['ap']!.text = s.ap.toStringAsFixed(2);
        _physical.text = b.physical.toStringAsFixed(2);
      });
    } catch (e) {
      if (mounted) setState(() => _msg = 'ব্যর্থ: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _postOpening() async {
    final r = await _repo.postOpening(_asof.text.trim(), vals: {for (final e in _ctl.entries) e.key: double.tryParse(e.value.text) ?? 0});
    if (!mounted) return;
    setState(() => _msg = r.posted ? 'Opening journal #${r.journal} posted. Owner capital: ${r.equity.toStringAsFixed(2)}' : r.note);
    _suggest();
  }

  Future<void> _stockTake() async {
    final r = await _repo.stockTake(asof: _asof.text.trim(), physical: double.tryParse(_physical.text), reason: _reason.text.trim());
    if (!mounted) return;
    setState(() => _msg = r.posted ? 'Stock take journal #${r.journal} posted. Variance ${r.equity.toStringAsFixed(2)}' : r.note);
    _suggest();
  }

  Widget _f(String label, String key) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: TextField(
          key: ValueKey('open-$key'),
          controller: _ctl[key],
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final b = _book;
    return ListView(padding: const EdgeInsets.all(12), children: [
      const Text('Opening balances (one-time GL migration)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
      const SizedBox(height: 8),
      TextField(controller: _asof, decoration: InputDecoration(labelText: 'As of (yyyy-MM-dd)', border: const OutlineInputBorder(), suffixIcon: IconButton(icon: const Icon(Icons.refresh), onPressed: _suggest))),
      if (_sug != null)
        for (final n in _sug!.notes) Padding(padding: const EdgeInsets.only(top: 6), child: Text(n, style: const TextStyle(fontSize: 12, color: Colors.black54))),
      _f('Stock on hand (cost)', 'stock'),
      _f('Customer dues (receivable)', 'ar'),
      _f('Cash in drawer', 'cash'),
      _f('Bank / MFS', 'bank'),
      _f('Vendor dues (payable)', 'ap'),
      const SizedBox(height: 12),
      FilledButton(key: const ValueKey('open-post'), onPressed: _busy ? null : _postOpening, child: const Text('Post opening balances')),
      const Divider(height: 32),
      const Text('Stock take (book vs physical)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
      if (b != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Book (GL 1310): ${b.book.toStringAsFixed(2)}   Physical (FIFO): ${b.physical.toStringAsFixed(2)}   Variance: ${b.variance.toStringAsFixed(2)}')),
      const SizedBox(height: 8),
      TextField(key: const ValueKey('st-physical'), controller: _physical, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Counted physical value', border: OutlineInputBorder())),
      const SizedBox(height: 10),
      TextField(controller: _reason, decoration: const InputDecoration(labelText: 'Reason', border: OutlineInputBorder())),
      const SizedBox(height: 10),
      FilledButton(key: const ValueKey('st-post'), onPressed: _busy ? null : _stockTake, child: const Text('Book stock take')),
      if (_msg != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_msg!, style: const TextStyle(fontWeight: FontWeight.w600))),
    ]);
  }
}
