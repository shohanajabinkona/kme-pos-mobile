import 'package:android_id/android_id.dart';
import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';
import 'kme8_license.dart';

/// First screen the app shows when there is no valid license stored yet.
/// Shows the phone's Android ID (the mobile equivalent of the desktop's
/// Machine ID -- real IMEI cannot be read by an ordinary app on Android
/// 10+ or at all on iOS, see the Phase A build notes for why) and a box
/// to paste the KME8-... key the developer generated for that ID with
/// kme_keygen.py.
class LicenseScreen extends StatefulWidget {
  final VoidCallback onLicensed;
  const LicenseScreen({super.key, required this.onLicensed});

  @override
  State<LicenseScreen> createState() => _LicenseScreenState();
}

class _LicenseScreenState extends State<LicenseScreen> {
  final _androidIdPlugin = const AndroidId();
  final _keyController = TextEditingController();

  String? _androidId;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadAndroidId();
  }

  Future<void> _loadAndroidId() async {
    try {
      final id = await _androidIdPlugin.getId();
      if (mounted) setState(() => _androidId = (id ?? '').toUpperCase());
    } catch (e) {
      if (mounted) setState(() => _androidId = '');
    }
  }

  Future<void> _verify() async {
    if (_androidId == null || _androidId!.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });

    final result = verifyKme8Key(_keyController.text, _androidId!);

    if (!result.ok) {
      setState(() {
        _busy = false;
        _error = result.message;
      });
      return;
    }

    // Persist into sys_security -- same table/columns the desktop app
    // uses (license_key, last_used_date, hw_hash), so this stays the
    // single source of truth rather than introducing a second,
    // parallel storage mechanism.
    try {
      final db = await DatabaseHelper.instance.database;
      await db.insert(
        'sys_security',
        {
          'id': 1,
          'license_key': _keyController.text.trim().toUpperCase(),
          'last_used_date': DateTime.now().toIso8601String().substring(0, 10),
          'hw_hash': _androidId,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (e) {
      setState(() {
        _busy = false;
        _error = 'License সেভ করা যায়নি: $e';
      });
      return;
    }

    setState(() => _busy = false);
    widget.onLicensed();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('KME POS — License')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'এই ডিভাইসের Device ID (desktop-এর Machine ID-র মতো) -- '
              'এটা ডেভেলপারকে পাঠান, উনি এর জন্য License Key বানিয়ে দেবেন:',
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                border: Border.all(color: Colors.grey),
                borderRadius: BorderRadius.circular(8),
              ),
              child: SelectableText(
                _androidId == null
                    ? 'লোড হচ্ছে…'
                    : (_androidId!.isEmpty
                        ? '(Android ID পাওয়া যায়নি -- emulator/কিছু ডিভাইসে এমন হতে পারে)'
                        : _androidId!),
                style: const TextStyle(fontSize: 18, fontFamily: 'monospace'),
              ),
            ),
            const SizedBox(height: 24),
            const Text('License Key:'),
            const SizedBox(height: 8),
            TextField(
              controller: _keyController,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'KME8-...',
              ),
              textCapitalization: TextCapitalization.characters,
              maxLines: 2,
            ),
            const SizedBox(height: 16),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(_error!, style: const TextStyle(color: Colors.red)),
              ),
            ElevatedButton(
              onPressed: _busy ? null : _verify,
              child: _busy
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Activate'),
            ),
          ],
        ),
      ),
    );
  }
}
