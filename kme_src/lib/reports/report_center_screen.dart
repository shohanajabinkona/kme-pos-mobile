import 'package:flutter/material.dart';

import '../settings/auth_repository.dart';
import 'report_catalog.dart';
import '../staff/session.dart';
import 'report_table_screen.dart';

Future<bool> askAdminPassword(BuildContext context) async {
  if (KmeSession.instance.adminUnlocked) return true;
  final c = TextEditingController();
  String? err;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: const Text('Admin password'),
        content: SingleChildScrollView(
          child: TextField(
            controller: c,
            obscureText: true,
            autofocus: true,
            decoration: InputDecoration(labelText: 'Password', errorText: err),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              if (await AuthRepository().verify(c.text)) {
                KmeSession.instance.unlockAdmin();
                if (ctx.mounted) Navigator.pop(ctx, true);
              } else {
                setS(() => err = 'পাসওয়ার্ড ভুল');
              }
            },
            child: const Text('OK'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}

/// Opens one catalog report by id (asks the admin password for locked ones).
Future<void> openReportById(BuildContext context, String id) async {
  final d = reportCatalog.firstWhere((r) => r.id == id);
  if (d.locked && !await askAdminPassword(context)) return;
  if (!context.mounted) return;
  final page = d.open != null ? d.open!() : ReportTableScreen(def: d);
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
}

/// Reports Center -- every report of the desktop Reports Center in one
/// scrolling list, grouped, with search. Tapping a report opens it;
/// reports marked with a lock ask for the admin password first.
class ReportCenterScreen extends StatefulWidget {
  const ReportCenterScreen({super.key});

  @override
  State<ReportCenterScreen> createState() => _ReportCenterScreenState();
}

class _ReportCenterScreenState extends State<ReportCenterScreen> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<bool> _askAdmin() => askAdminPassword(context);

  Future<void> _open(ReportDef d) async {
    if (d.locked && !await _askAdmin()) return;
    if (!mounted) return;
    final page = d.open != null ? d.open!() : ReportTableScreen(def: d);
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final q = _search.text.trim().toLowerCase();
    final list = reportCatalog.where((d) => q.isEmpty || d.title.toLowerCase().contains(q) || d.group.toLowerCase().contains(q)).toList();
    final items = <Widget>[];
    String? group;
    for (final d in list) {
      if (d.group != group) {
        group = d.group;
        items.add(Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
          child: Text(group, style: TextStyle(fontWeight: FontWeight.bold, color: Theme.of(context).colorScheme.primary)),
        ));
      }
      items.add(ListTile(
        key: ValueKey('report-${d.id}'),
        dense: true,
        leading: Text(d.icon, style: const TextStyle(fontSize: 20)),
        title: Text(d.title),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _open(d),
      ));
    }
    return Scaffold(
      appBar: AppBar(title: Text('Reports Center (${reportCatalog.length})')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              isDense: true,
              prefixIcon: Icon(Icons.search),
              hintText: 'Search reports',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        Expanded(child: ListView(children: items)),
      ]),
    );
  }
}
