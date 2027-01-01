import 'package:flutter/material.dart';

import '../common/draggable_fab.dart';
import '../reports/report_center_screen.dart';
import 'eod_repository.dart';

InputDecoration _dec(String l) => InputDecoration(labelText: l, border: const OutlineInputBorder(), isDense: true);
String _f(double v) => v.toStringAsFixed(2);

class EodWizardScreen extends StatefulWidget {
  const EodWizardScreen({super.key});
  @override
  State<EodWizardScreen> createState() => _EodWizardScreenState();
}

class _EodWizardScreenState extends State<EodWizardScreen> with SingleTickerProviderStateMixin {
  final _repo = EodRepository();
  late final TabController _tab = TabController(length: 4, vsync: this);
  final _date = TextEditingController(text: EodRepository.today());
  final _thr = TextEditingController(text: '100');
  final _ovrReason = TextEditingController();
  String _track = 'STOCK_SELL';
  bool _noExp = false, _auto = true, _ovr = false;
  List<EodPreset> _presets = [];
  final Map<int, bool> _ck = {};
  final Map<int, TextEditingController> _amt = {};
  Map<String, EodChannel> _sys = {};
  final Map<String, TextEditingController> _act = {};
  List<EodFinding> _findings = [];
  EodClose? _closed;
  bool _ran = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final day = _date.text.trim();
    if (day.length < 10) return;
    final pres = await _repo.presets();
    final sys = await _repo.systemChannels(day, _track);
    final d = await _repo.loadDraft(day, _track);
    final cl = await _repo.closeRow(day, _track);
    for (final p in pres) {
      _ck.putIfAbsent(p.id, () => false);
      _amt.putIfAbsent(p.id, () => TextEditingController());
      _ck[p.id] = false;
      _amt[p.id]!.text = '';
    }
    final exp = (d['exp'] as Map?) ?? {};
    exp.forEach((k, v) {
      final id = int.tryParse('$k');
      if (id != null && _amt.containsKey(id) && v is List && v.length == 2) {
        _ck[id] = (v[0] ?? 0) == 1;
        _amt[id]!.text = '${v[1] ?? ''}';
      }
    });
    for (final ch in sys.keys) {
      _act.putIfAbsent(ch, () => TextEditingController());
      _act[ch]!.text = '';
    }
    ((d['act'] as Map?) ?? {}).forEach((k, v) {
      if (_act.containsKey('$k')) _act['$k']!.text = '$v';
    });
    if (!mounted) return;
    setState(() {
      _presets = pres;
      _sys = sys;
      _noExp = (d['noexp'] ?? 0) == 1;
      if (d['thr'] != null) _thr.text = '${d['thr']}';
      _auto = (d['auto'] ?? 1) == 1;
      _ovr = (d['ovr'] ?? 0) == 1;
      _ovrReason.text = '${d['ovr_reason'] ?? ''}';
      _closed = cl;
      _findings = [];
      _ran = false;
    });
  }

  Map<String, double> _actuals() {
    final m = <String, double>{};
    _act.forEach((ch, c) {
      final v = double.tryParse(c.text.trim());
      if (v != null) m[ch] = v;
    });
    return m;
  }

  Map<int, double> _presetAmts() {
    final m = <int, double>{};
    for (final p in _presets) {
      if (_ck[p.id] == true) {
        final v = double.tryParse(_amt[p.id]!.text.trim()) ?? 0;
        if (v > 0) m[p.id] = v;
      }
    }
    return m;
  }

  Future<void> _draft() async {
    await _repo.saveDraft(_date.text.trim(), _track, {
      'exp': {for (final p in _presets) '${p.id}': [(_ck[p.id] == true) ? 1 : 0, _amt[p.id]!.text]},
      'noexp': _noExp ? 1 : 0,
      'act': {for (final e in _act.entries) e.key: e.value.text},
      'thr': _thr.text,
      'auto': _auto ? 1 : 0,
      'ovr': _ovr ? 1 : 0,
      'ovr_reason': _ovrReason.text,
    });
  }

  void _msg(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  Future<void> _run() async {
    await _draft();
    final f = await _repo.autofix(_date.text.trim(), _track,
        actuals: _actuals(), threshold: double.tryParse(_thr.text.trim()) ?? 100, autoPost: _auto);
    final sys = await _repo.systemChannels(_date.text.trim(), _track);
    if (!mounted) return;
    setState(() {
      _findings = f;
      _sys = sys;
      _ran = true;
    });
  }

  Future<void> _postVar(EodFinding f) async {
    final ok = await _repo.postVariance(_date.text.trim(), _track, f.varChannel!, f.varAmount);
    _msg(ok ? 'ভ্যারিয়েন্স পোস্ট হয়েছে' : 'আগেই পোস্ট করা আছে');
    await _run();
  }

  Future<void> _close() async {
    if (!await askAdminPassword(context)) return;
    final r = await _repo.closeDay(
      day: _date.text.trim(), track: _track, presetAmounts: _presetAmts(), noExpense: _noExp, actuals: _actuals(),
      findings: _findings, override: _ovr, overrideReason: _ovrReason.text);
    if (!mounted) return;
    if (r != null) {
      _msg(r);
      return;
    }
    _msg('দিন বন্ধ 🔒 ${_date.text.trim()}');
    await _reload();
  }

  @override
  void dispose() {
    _tab.dispose();
    _date.dispose();
    _thr.dispose();
    _ovrReason.dispose();
    for (final c in _amt.values) {
      c.dispose();
    }
    for (final c in _act.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final closed = _closed != null;
    final tot = _presetAmts().values.fold<double>(0, (a, b) => a + b);
    var varTot = 0.0;
    _actuals().forEach((ch, v) => varTot += (v - (_sys[ch]?.net ?? 0)).abs());
    final ncrit = _findings.where((f) => f.sev == 'crit').length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('🌙 EOD Close Wizard'),
        bottom: TabBar(controller: _tab, isScrollable: true, tabs: const [
          Tab(text: '১) খরচ'), Tab(text: '২) ক্যাশ মিলান'), Tab(text: '৩) চেক'), Tab(text: '৪) লক'),
        ]),
      ),
      body: DraggableFab(
        label: 'Add item',
        icon: Icons.add,
        onTap: () => _tab.animateTo(0),
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('eod-date'), controller: _date, decoration: _dec('দিন (YYYY-MM-DD)'),
                  onSubmitted: (_) => _reload(),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    ChoiceChip(
                      key: const Key('eod-track-main'), label: const Text('Stock-Sell'), selected: _track == 'STOCK_SELL',
                      onSelected: (_) { _track = 'STOCK_SELL'; _reload(); },
                    ),
                    ChoiceChip(
                      key: const Key('eod-track-ds'), label: const Text('Direct Sell'), selected: _track == 'DIRECT_SELL',
                      onSelected: (_) { _track = 'DIRECT_SELL'; _reload(); },
                    ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(closed ? '🔒 CLOSED (by ${_closed!.by}) · variance ${_f(_closed!.variance)}' : '🟢 OPEN',
                  key: const Key('eod-status'), style: TextStyle(fontWeight: FontWeight.bold, color: closed ? const Color(0xFFC00000) : const Color(0xFF006600))),
            ),
          ),
          Expanded(
            child: TabBarView(controller: _tab, children: [
              _step1(closed, tot),
              _step2(closed),
              _step3(),
              _step4(closed, tot, varTot, ncrit),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _step1(bool closed, double tot) => ListView(padding: const EdgeInsets.all(12), children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('আজকের খরচ: ${_f(tot)}', style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton(
                  key: const Key('eod-noexp'),
                  onPressed: closed ? null : () async {
                    setState(() {
                      _noExp = true;
                      for (final p in _presets) { _ck[p.id] = false; _amt[p.id]!.text = ''; }
                    });
                    await _draft();
                  },
                  child: const Text('✅ আজ কোনো খরচ নেই'),
                ),
                IconButton(key: const Key('eod-presets'), tooltip: 'প্রিসেট ম্যানেজ', icon: const Icon(Icons.settings), onPressed: closed ? null : _managePresets),
              ],
            ),
          ],
        ),
        if (_noExp) const Padding(padding: EdgeInsets.only(top: 6), child: Text('"কোনো খরচ নেই" চিহ্নিত', style: TextStyle(color: Color(0xFF006600)))),
        const SizedBox(height: 6),
        for (final p in _presets)
          Row(children: [
            Checkbox(
              key: Key('eod-preset-${p.id}'), value: _ck[p.id] == true,
              onChanged: closed ? null : (v) async { setState(() { _ck[p.id] = v ?? false; _noExp = false; }); await _draft(); },
            ),
            Expanded(child: Text('${p.name}${p.required ? '  *' : ''}\n${p.group} · ${p.frequency}', style: const TextStyle(fontSize: 13))),
            SizedBox(
              width: 100,
              child: TextField(
                key: Key('eod-amt-${p.id}'), controller: _amt[p.id], enabled: !closed, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: _dec('Amount'),
                onChanged: (v) { setState(() { if ((double.tryParse(v) ?? 0) > 0) { _ck[p.id] = true; _noExp = false; } }); _draft(); },
              ),
            ),
          ]),
        if (_presets.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('কোনো প্রিসেট নেই — ⚙ থেকে যোগ করুন।')),
      ]);

  Future<void> _managePresets() async {
    final g = TextEditingController(), n = TextEditingController();
    var req = false;
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('⚙ Expense Presets'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final p in _presets)
                ListTile(
                  dense: true, title: Text(p.name), subtitle: Text(p.group),
                  trailing: Switch(
                    value: p.required,
                    onChanged: (_) async { await _repo.toggleRequired(p.id); _presets = await _repo.presets(); set(() {}); },
                  ),
                ),
              const Divider(),
              TextField(key: const Key('eodp-group'), controller: g, decoration: _dec('Group')),
              const SizedBox(height: 6),
              TextField(key: const Key('eodp-name'), controller: n, decoration: _dec('Expense name')),
              CheckboxListTile(dense: true, value: req, onChanged: (v) => set(() => req = v ?? false), title: const Text('Required at EOD')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close')),
            FilledButton(
              key: const Key('eodp-add'),
              onPressed: () async {
                try {
                  await _repo.addPreset(g.text, n.text, 'daily', req);
                  _presets = await _repo.presets();
                  n.clear();
                  set(() {});
                } catch (e) {
                  _msg('$e');
                }
              },
              child: const Text('➕ Add'),
            ),
          ],
        ),
      ),
    );
    await _reload();
  }

  Widget _step2(bool closed) => ListView(padding: const EdgeInsets.all(12), children: [
        const Text('হাতে গুনে প্রতিটি চ্যানেলের আসল টাকা বসান। ফাঁকা রাখলে ধরা হবে না।', style: TextStyle(fontStyle: FontStyle.italic)),
        const SizedBox(height: 8),
        for (final e in _sys.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    SizedBox(width: 70, child: Text(e.key, style: const TextStyle(fontWeight: FontWeight.bold))),
                    Text('In ${_f(e.value.inn)}\nOut ${_f(e.value.out)}', style: const TextStyle(fontSize: 12)),
                    Text('Net ${_f(e.value.net)}', key: Key('eod-net-${e.key}'), style: const TextStyle(fontWeight: FontWeight.bold)),
                  ],
                ),
                const SizedBox(height: 4),
                SizedBox(
                  width: 110,
                  child: TextField(
                    key: Key('eod-act-${e.key}'), controller: _act[e.key], enabled: !closed,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                    decoration: _dec('আসল'), onChanged: (_) { setState(() {}); _draft(); },
                  ),
                ),
              ],
            ),
          ),
      ]);

  Widget _step3() => ListView(padding: const EdgeInsets.all(12), children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: 110, child: TextField(key: const Key('eod-thr'), controller: _thr, decoration: _dec('Threshold'), keyboardType: TextInputType.number)),
            const SizedBox(height: 4),
            SwitchListTile(dense: true, title: const Text('Auto-post'), value: _auto, onChanged: (v) => setState(() => _auto = v)),
          ],
        ),
        const SizedBox(height: 6),
        FilledButton(key: const Key('eod-run'), onPressed: _run, child: const Text('🔍 চেক ও অটো-ফিক্স চালান')),
        const SizedBox(height: 8),
        if (_ran && _findings.isEmpty) const Text('কোনো সমস্যা নেই ✅'),
        for (final f in _findings)
          Card(
            color: f.sev == 'crit' ? const Color(0xFFFFEBEE) : f.sev == 'warn' ? const Color(0xFFFFF8E1) : const Color(0xFFE8F5E9),
            child: ListTile(
              title: Text(f.title, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text(f.why),
              trailing: f.varChannel == null ? null : TextButton(key: Key('eod-post-${f.varChannel}'), onPressed: () => _postVar(f), child: const Text('Post')),
            ),
          ),
      ]);

  Widget _step4(bool closed, double tot, double varTot, int ncrit) => ListView(padding: const EdgeInsets.all(12), children: [
        Text('দিন: ${_date.text.trim()} · ট্র্যাক: ${_track == 'DIRECT_SELL' ? 'Direct Sell' : 'Stock-Sell'}\n'
            'খরচ এন্ট্রি: ${_f(tot)}\nমোট ভ্যারিয়েন্স: ${_f(varTot)} · Critical: $ncrit',
            style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF003366))),
        CheckboxListTile(
          key: const Key('eod-ovr'), value: _ovr, onChanged: closed ? null : (v) { setState(() => _ovr = v ?? false); _draft(); },
          title: const Text('অ্যাডমিন ওভাররাইড (critical থাকলেও বন্ধ করব)'),
        ),
        TextField(key: const Key('eod-ovr-reason'), controller: _ovrReason, enabled: !closed, decoration: _dec('কারণ'), onChanged: (_) => _draft()),
        const SizedBox(height: 12),
        FilledButton(key: const Key('eod-close'), onPressed: closed ? null : _close, child: const Text('🔒 Day Close & Sign-Off')),
        if (closed)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text('এই দিন বন্ধ: ${_closed!.by} · override: ${_closed!.override.isEmpty ? '—' : _closed!.override}', style: const TextStyle(color: Color(0xFF006600))),
          ),
      ]);
}
