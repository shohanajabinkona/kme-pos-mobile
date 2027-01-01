import 'package:flutter/material.dart';

import '../license/license_screen.dart';
import 'auth_repository.dart';
import 'backup_screen.dart';
import 'system_speed_screen.dart';

/// Settings hub. Every destination is a real screen and every screen scrolls.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.lock),
            title: const Text('Change Admin password'),
            subtitle: const Text('ডিফল্ট পাসওয়ার্ড এখান থেকে বদলান'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const ChangePasswordScreen()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.backup),
            title: const Text('Backup / Restore / Email'),
            subtitle: const Text('Verified SQLite backup, restore এবং share/export'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const BackupScreen()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.verified_user),
            title: const Text('License / Renew'),
            subtitle: const Text('Device ID ও নতুন License Key'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const LicenseScreen()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.speed),
            title: const Text('System Speed & Auto-Optimize'),
            subtitle: const Text('SQLite stats, optimize এবং query plans'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SystemSpeedScreen()),
            ),
          ),
        ],
      ),
    );
  }
}

class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _cur = TextEditingController();
  final _new = TextEditingController();
  final _new2 = TextEditingController();
  String? _err;
  bool _busy = false;

  @override
  void dispose() {
    _cur.dispose();
    _new.dispose();
    _new2.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_new.text != _new2.text) {
      setState(() => _err = 'নতুন পাসওয়ার্ড দুটো মেলেনি');
      return;
    }
    setState(() {
      _busy = true;
      _err = null;
    });
    final e = await AuthRepository().changePassword(_cur.text, _new.text);
    if (!mounted) return;
    setState(() => _busy = false);
    if (e != null) {
      setState(() => _err = e);
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('পাসওয়ার্ড বদলানো হয়েছে')));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Change Admin password')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(controller: _cur, obscureText: true, decoration: const InputDecoration(labelText: 'Current password')),
            TextField(controller: _new, obscureText: true, decoration: const InputDecoration(labelText: 'New password')),
            TextField(controller: _new2, obscureText: true, decoration: const InputDecoration(labelText: 'Confirm new password')),
            if (_err != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_err!, style: const TextStyle(color: Colors.red))),
            const SizedBox(height: 16),
            SizedBox(width: double.infinity, child: FilledButton(onPressed: _busy ? null : _save, child: const Text('Save'))),
          ],
        ),
      ),
    );
  }
}
