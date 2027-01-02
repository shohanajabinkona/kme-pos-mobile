import 'package:flutter/material.dart';

import '../amc/amc_repository.dart';
import '../common/draggable_fab.dart';
import '../reports/report_center_screen.dart' show askAdminPassword;
import 'service_settings_repository.dart';

// =====================================================================
// AMC Visits -- mark done (desktop kme_mark_visit_done)
// =====================================================================
class AmcVisitsScreen extends StatefulWidget {
  const AmcVisitsScreen({super.key});
  @override
  State<AmcVisitsScreen> createState() => _AmcVisitsScreenState();
}

class _AmcVisitsScreenState extends State<AmcVisitsScreen> {
  final _repo = AmcRepository();
  final _settings = ServiceSettingsRepository();
  List<AmcVisit> _visits = [];
  List<String> _techs = [];
  AmcVisit? _sel;
  final _tech = TextEditingController();
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final v = await _repo.listDueVisits();
    final t = await _settings.technicians();
    if (mounted) setState(() { _visits = v; _techs = t; _loaded = true; if (_sel != null && !v.any((x) => x.id == _sel!.id)) _sel = null; });
  }

  Future<void> _done() async {
    final s = _sel;
    if (s == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('একটি ভিজিট বাছুন।')));
      return;
    }
    await _repo.markVisitDone(s.id, _tech.text.trim());
    _tech.clear();
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Visit marked as done.')));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('✅ AMC Visits — mark done')),
      body: DraggableFab(
        onTap: _done, label: 'Mark Done', icon: Icons.check,
        child: ListView(padding: const EdgeInsets.only(bottom: 90), children: [
          if (_loaded && _visits.isEmpty)
            const Padding(padding: EdgeInsets.all(24), child: Text('No pending AMC visit right now.', key: Key('amcv-empty'))),
          if (_visits.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(children: [
                TextField(
                  key: const Key('amcv-tech'),
                  controller: _tech,
                  decoration: const InputDecoration(labelText: 'Technician name', border: OutlineInputBorder(), isDense: true),
                ),
                Wrap(spacing: 4, children: [for (final t in _techs) ActionChip(label: Text(t), onPressed: () => setState(() => _tech.text = t))]),
                const SizedBox(height: 8),
                SizedBox(width: double.infinity, child: FilledButton.icon(key: const Key('amcv-done'), onPressed: _done, icon: const Icon(Icons.check), label: const Text('✅ Mark Done'))),
              ]),
            ),
          for (final v in _visits)
            RadioListTile<int>(
              key: Key('amcv-${v.id}'),
              dense: true,
              value: v.id,
              groupValue: _sel?.id,
              onChanged: (_) => setState(() => _sel = v),
              title: Text('${v.contractNo}  •  ${v.clientName}'),
              subtitle: Text('Due ${v.dueDate.length >= 10 ? v.dueDate.substring(0, 10) : v.dueDate}\n${v.productName}\n${v.checklist}'),
              isThreeLine: true,
            ),
        ]),
      ),
    );
  }
}

// =====================================================================
// Service Settings (desktop kme_service_settings)
// =====================================================================
class ServiceSettingsScreen extends StatefulWidget {
  const ServiceSettingsScreen({super.key});
  @override
  State<ServiceSettingsScreen> createState() => _ServiceSettingsScreenState();
}

class _ServiceSettingsScreenState extends State<ServiceSettingsScreen> {
  final _repo = ServiceSettingsRepository();
  final _w = TextEditingController();
  final _s = TextEditingController();
  final _t = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final w = await _repo.warrantyMonths();
    final s = await _repo.slaDays();
    final t = await _repo.technicians();
    if (!mounted) return;
    setState(() { _w.text = '$w'; _s.text = '$s'; _t.text = t.join('\n'); });
  }

  Future<void> _save() async {
    final w = int.tryParse(_w.text.trim());
    final s = int.tryParse(_s.text.trim());
    if (w == null || s == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Numbers required.')));
      return;
    }
    if (!await askAdminPassword(context)) return;
    try {
      await _repo.save(warrantyMonths: w, slaDays: s, technicians: _t.text.split('\n'));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Service settings saved.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    InputDecoration d(String l) => InputDecoration(labelText: l, border: const OutlineInputBorder(), isDense: true);
    return Scaffold(
      appBar: AppBar(title: const Text('⚙️ Service Settings')),
      body: DraggableFab(
        onTap: _save, label: 'Save', icon: Icons.save,
        child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 90), children: [
          TextField(key: const Key('ss-warranty'), controller: _w, keyboardType: TextInputType.number, decoration: d('Default warranty (months)')),
          const SizedBox(height: 10),
          TextField(key: const Key('ss-sla'), controller: _s, keyboardType: TextInputType.number, decoration: d('SLA days (turnaround)')),
          const SizedBox(height: 10),
          TextField(key: const Key('ss-techs'), controller: _t, maxLines: 6, decoration: d('Technicians (one per line)')),
          const SizedBox(height: 12),
          FilledButton.icon(key: const Key('ss-save'), onPressed: _save, icon: const Icon(Icons.save), label: const Text('💾 Save 🔒')),
        ]),
      ),
    );
  }
}
