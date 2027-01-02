import 'package:flutter/material.dart';

import '../reports/report_center_screen.dart' show askAdminPassword;
import 'session.dart';
import 'staff_repository.dart';

InputDecoration _dec(String l) => InputDecoration(labelText: l, border: const OutlineInputBorder(), isDense: true);

/// Menu action: Switch Staff User.
Future<void> switchStaffUser(BuildContext context) async {
  final u = TextEditingController(), p = TextEditingController();
  String? err;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: const Text('🔄 Switch Staff User'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(key: const Key('sw-user'), controller: u, decoration: _dec('Username')),
            const SizedBox(height: 8),
            TextField(key: const Key('sw-pass'), controller: p, obscureText: true, decoration: InputDecoration(labelText: 'Password', border: const OutlineInputBorder(), isDense: true, errorText: err)),
          ]),
        ),
        actions: [
          TextButton(
            key: const Key('sw-admin'),
            onPressed: () async {
              Navigator.pop(ctx, false);
              if (await askAdminPassword(context)) KmeSession.instance.signOutToAdmin();
            },
            child: const Text('Admin হিসেবে'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            key: const Key('sw-ok'),
            onPressed: () async {
              final s = await StaffRepository().login(u.text, p.text);
              if (s == null) {
                set(() => err = 'Username বা পাসওয়ার্ড ভুল');
                return;
              }
              KmeSession.instance.signIn(s.username, s.fullName, s.role, s.perms);
              if (ctx.mounted) Navigator.pop(ctx, true);
            },
            child: const Text('Sign in'),
          ),
        ],
      ),
    ),
  );
  if (ok == true && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('এখন ইউজার: ${KmeSession.instance.username} (${KmeSession.instance.role})')));
  }
}

/// Menu action: Lock Admin Now.
Future<void> lockAdminNow(BuildContext context) async {
  KmeSession.instance.lockAdmin();
  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('🔒 Admin লক করা হয়েছে')));
}

class StaffUsersScreen extends StatefulWidget {
  const StaffUsersScreen({super.key});
  @override
  State<StaffUsersScreen> createState() => _StaffUsersScreenState();
}

class _StaffUsersScreenState extends State<StaffUsersScreen> {
  final _repo = StaffRepository();
  final _user = TextEditingController(), _name = TextEditingController(), _pass = TextEditingController();
  String _role = 'Cashier';
  bool _active = true;
  Map<String, bool> _perms = roleDefaultPerms('Cashier');
  List<StaffUser> _users = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await _repo.list();
    if (mounted) setState(() => _users = l);
  }

  void _msg(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  void _edit(StaffUser u) => setState(() {
        _user.text = u.username;
        _name.text = u.fullName;
        _pass.clear();
        _role = u.role;
        _active = u.active;
        _perms = Map.of(u.perms);
      });

  Future<void> _save() async {
    final e = await _repo.save(username: _user.text, fullName: _name.text, role: _role, password: _pass.text, perms: _perms, active: _active);
    if (e != null) return _msg(e);
    _msg('সেভ হয়েছে');
    _pass.clear();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('👥 Staff Users & Roles')),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        const Text(
          'নিয়ম: Manager ও Cashier সব সাধারণ মডিউল পায়। 🔒 চিহ্নিত অ্যাডমিন-অ্যাকশন Admin পাসওয়ার্ড ছাড়া পাবে না, যদি না এখানে টিক দেওয়া হয়।',
          style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic),
        ),
        const SizedBox(height: 8),
        TextField(key: const Key('st-user'), controller: _user, decoration: _dec('Username')),
        const SizedBox(height: 8),
        TextField(key: const Key('st-name'), controller: _name, decoration: _dec('Full name')),
        const SizedBox(height: 8),
        TextField(key: const Key('st-pass'), controller: _pass, obscureText: true, decoration: _dec('Password (নতুন/বদলাতে; এডিটে ফাঁকা = আগেরটাই)')),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          key: const Key('st-role'),
          value: _role,
          decoration: _dec('Role'),
          items: [for (final r in kStaffRoles) DropdownMenuItem(value: r, child: Text(r))],
          onChanged: (v) => setState(() {
            _role = v ?? _role;
            _perms = roleDefaultPerms(_role);
          }),
        ),
        SwitchListTile(key: const Key('st-active'), dense: true, title: const Text('Active'), value: _active, onChanged: (v) => setState(() => _active = v)),
        const Text('Form access', style: TextStyle(fontWeight: FontWeight.bold)),
        for (final p in kmePermissions)
          CheckboxListTile(
            key: Key('st-perm-${p.key}'),
            dense: true,
            title: Text(p.label, style: const TextStyle(fontSize: 13)),
            value: _role == 'Admin' ? true : (_perms[p.key] ?? false),
            onChanged: _role == 'Admin' ? null : (v) => setState(() => _perms[p.key] = v ?? false),
          ),
        const SizedBox(height: 8),
        FilledButton(key: const Key('st-save'), onPressed: _save, child: const Text('💾 Save User')),
        const Divider(height: 24),
        const Text('Users', style: TextStyle(fontWeight: FontWeight.bold)),
        for (final u in _users)
          ListTile(
            key: Key('st-row-${u.username}'),
            dense: true,
            title: Text('${u.username} · ${u.fullName}'),
            subtitle: Text('${u.role}${u.active ? '' : ' (inactive)'}'),
            trailing: const Icon(Icons.edit, size: 18),
            onTap: () => _edit(u),
          ),
        if (_users.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('এখনো কোনো স্টাফ ইউজার নেই।')),
      ]),
    );
  }
}
