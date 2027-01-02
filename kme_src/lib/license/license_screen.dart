import 'package:android_id/android_id.dart';
import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';
import 'kme8_license.dart';

/// License activation and renewal screen.
///
/// The startup gate uses the same screen when a stored key is expired or
/// invalid. From Tools → License / Renew it pops back after a successful
/// renewal; the startup gate instead receives [onLicensed].
class LicenseScreen extends StatefulWidget {
  final VoidCallback? onLicensed;
  final Kme8LicenseVerifier? verifier;
  final Future<String?> Function()? deviceIdProvider;
  final String? initialMessage;

  const LicenseScreen({
    super.key,
    this.onLicensed,
    this.verifier,
    this.deviceIdProvider,
    this.initialMessage,
  });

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
    _error = widget.initialMessage;
    _loadAndroidId();
  }

  @override
  void dispose() {
    _keyController.dispose();
    super.dispose();
  }

  Future<void> _loadAndroidId() async {
    try {
      final id = widget.deviceIdProvider != null
          ? await widget.deviceIdProvider!()
          : await _androidIdPlugin.getId();
      if (mounted) setState(() => _androidId = (id ?? '').toUpperCase());
    } catch (_) {
      if (mounted) setState(() => _androidId = '');
    }
  }

  Future<void> _verify() async {
    if (_androidId == null || _androidId!.isEmpty) {
      setState(() => _error = 'Device ID লোড হয়নি। আবার চেষ্টা করুন।');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });

    final result = widget.verifier != null
        ? widget.verifier!(_keyController.text, _androidId!)
        : verifyKme8Key(_keyController.text, _androidId!);

    if (!result.ok) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = result.message;
        });
      }
      return;
    }

    // Persist into sys_security -- the same table/columns the desktop app
    // uses, so the stored key remains the single source of truth.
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
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'License সেভ করা যায়নি: $e';
        });
      }
      return;
    }

    if (!mounted) return;
    setState(() => _busy = false);
    if (widget.onLicensed != null) {
      widget.onLicensed!();
    } else {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('KME POS — License / Renew')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'মেয়াদ শেষ বা invalid License থাকলে home screen খোলে না। '
                'এই screen থেকে নতুন Key দিয়ে Renew করুন।',
              ),
              const SizedBox(height: 16),
              const Text(
                'এই ডিভাইসের Device ID (desktop-এর Machine ID-র মতো) — '
                'এটা ডেভেলপারকে পাঠান, উনি এর জন্য License Key বানিয়ে দেবেন:',
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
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
                  style: const TextStyle(fontSize: 15, fontFamily: 'monospace'),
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
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _busy ? null : _verify,
                  child: _busy
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Activate / Renew'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
