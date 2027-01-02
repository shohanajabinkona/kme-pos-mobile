import 'dart:async';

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
  final Kme8LicenseVerifier? licenseVerifier;
  final Future<String?> Function()? deviceIdProvider;

  const KmePosApp({
    super.key,
    this.licenseVerifier,
    this.deviceIdProvider,
  });

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'KME POS',
      theme: kmeTheme(),
      home: _StartupGate(
        licenseVerifier: licenseVerifier,
        deviceIdProvider: deviceIdProvider,
      ),
    );
  }
}

/// Decides whether to show the license screen or the app, by re-verifying
/// the stored license on every launch and periodically while the app is open.
/// An expired key never leaves the business screens accessible.
class _StartupGate extends StatefulWidget {
  final Kme8LicenseVerifier? licenseVerifier;
  final Future<String?> Function()? deviceIdProvider;

  const _StartupGate({this.licenseVerifier, this.deviceIdProvider});

  @override
  State<_StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends State<_StartupGate> {
  bool _loading = true;
  bool _licensed = false;
  String? _message;
  Timer? _licenseTimer;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    _licenseTimer?.cancel();
    super.dispose();
  }

  Future<void> _startSync() async {
    try {
      await CloudSyncEngine.instance.start();
    } catch (_) {
      // Licensing and local POS must remain usable if sync is unavailable.
    }
  }

  void _scheduleLicenseCheck() {
    _licenseTimer?.cancel();
    // Hourly checks cover a license expiring at local midnight without
    // needing a background service or precise alarm permission.
    _licenseTimer = Timer.periodic(const Duration(hours: 1), (_) => _check());
  }

  Future<void> _check() async {
    try {
      final db = await DatabaseHelper.instance.database;
      if (!mounted) return;
      final rows = await db.query('sys_security', where: 'id = 1', limit: 1);
      if (!mounted) return;
      if (rows.isEmpty) {
        _licenseTimer?.cancel();
        _licenseTimer = null;
        CloudSyncEngine.instance.stop();
        setState(() {
          _loading = false;
          _licensed = false;
          _message = null;
        });
        return;
      }
      final storedKey = (rows.first['license_key'] as String?) ?? '';
      final androidId = (widget.deviceIdProvider != null
              ? await widget.deviceIdProvider!()
              : await const AndroidId().getId()) ??
          '';
      if (!mounted) return;
      final id = androidId.toUpperCase();
      final result = id.isEmpty
          ? const Kme8Result(false, 'Device ID পাওয়া যায়নি। License/Renew screen থেকে নতুন Key নিন।')
          : (widget.licenseVerifier != null
              ? widget.licenseVerifier!(storedKey, id)
              : verifyKme8Key(storedKey, id));
      if (!mounted) return;
      if (result.ok) {
        setState(() {
          _loading = false;
          _licensed = true;
          _message = null;
        });
        unawaited(_startSync());
        _scheduleLicenseCheck();
      } else {
        _licenseTimer?.cancel();
        _licenseTimer = null;
        CloudSyncEngine.instance.stop();
        setState(() {
          _loading = false;
          _licensed = false;
          _message = result.message;
        });
      }
    } catch (e) {
      if (!mounted) return;
      _licenseTimer?.cancel();
      _licenseTimer = null;
      CloudSyncEngine.instance.stop();
      setState(() {
        _loading = false;
        _licensed = false;
        _message = 'License check failed: $e';
      });
    }
  }

  void _onLicensed() {
    if (!mounted) return;
    setState(() {
      _loading = false;
      _licensed = true;
      _message = null;
    });
    unawaited(_startSync());
    _scheduleLicenseCheck();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!_licensed) {
      return LicenseScreen(
        onLicensed: _onLicensed,
        verifier: widget.licenseVerifier,
        deviceIdProvider: widget.deviceIdProvider,
        initialMessage: _message,
      );
    }
    return const HomeShell();
  }
}
