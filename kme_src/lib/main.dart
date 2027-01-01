import 'package:android_id/android_id.dart';
import 'package:flutter/material.dart';
import 'sync/sync_engine.dart';

import 'common/kme_theme.dart';
import 'db/database_helper.dart';
import 'home/home_shell.dart';
import 'license/kme8_license.dart';
import 'license/license_screen.dart';

void main() {
  runApp(const KmePosApp());
}

class KmePosApp extends StatelessWidget {
  const KmePosApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'KME POS',
      theme: kmeTheme(),
      home: const _StartupGate(),
    );
  }
}

/// Decides whether to show the license screen or the app, by
/// re-verifying the stored license EVERY launch (not just once at
/// activation) -- same behavior as kme.py, which calls
/// kme_verify_key_kme8() on every startup via _kme_db_guard(), so an
/// expired or device-mismatched key is caught immediately, not only
/// the first time it's entered.
class _StartupGate extends StatefulWidget {
  const _StartupGate();

  @override
  State<_StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends State<_StartupGate> {
  bool _loading = true;
  bool _licensed = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final db = await DatabaseHelper.instance.database;
    CloudSyncEngine.instance.start();
    final rows = await db.query('sys_security', where: 'id = 1', limit: 1);
    if (rows.isEmpty) {
      setState(() {
        _loading = false;
        _licensed = false;
      });
      return;
    }
    final storedKey = (rows.first['license_key'] as String?) ?? '';
    final androidId = ((await const AndroidId().getId()) ?? '').toUpperCase();
    final result = verifyKme8Key(storedKey, androidId);
    setState(() {
      _loading = false;
      _licensed = result.ok;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!_licensed) {
      return LicenseScreen(onLicensed: () => setState(() => _licensed = true));
    }
    return const HomeShell();
  }
}
