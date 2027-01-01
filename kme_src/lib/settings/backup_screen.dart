import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../reports/report_center_screen.dart' show askAdminPassword;
import '../staff/session.dart';
import '../sync/sync_engine.dart';
import 'backup_repository.dart';

typedef BackupFilePicker = Future<String?> Function();
typedef BackupSharer = Future<void> Function(String path);

/// Manual, verified SQLite backup/restore and Android share-sheet export.
/// No SMTP password or automatic email claim is hidden in this screen.
class BackupScreen extends StatefulWidget {
  final BackupRepository? repository;
  final BackupFilePicker? picker;
  final BackupSharer? sharer;
  final void Function()? exitApp;

  const BackupScreen({
    super.key,
    this.repository,
    this.picker,
    this.sharer,
    this.exitApp,
  });

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  late final BackupRepository _repository;
  List<BackupFileInfo> _backups = const [];
  String? _message;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _repository = widget.repository ?? BackupRepository();
    // path_provider is unavailable in some widget-test environments. A
    // quiet initial load keeps the real screen renderable; device actions
    // still surface any actual storage error.
    _refresh(showErrors: false);
  }

  Future<void> _refresh({bool showErrors = true}) async {
    try {
      final items = await _repository.listBackups();
      if (mounted) setState(() => _backups = items);
    } catch (e) {
      if (showErrors && mounted) {
        setState(() => _message = 'Backup folder পড়া যায়নি: $e');
      }
    }
  }

  Future<void> _run(Future<String> Function() action) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final message = await action();
      if (mounted) setState(() => _message = message);
    } catch (e) {
      if (mounted) setState(() => _message = 'ব্যর্থ: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _backupNow() => _run(() async {
        final path = await _repository.createBackup();
        await _refresh(showErrors: false);
        return 'Verified backup saved:\n$path';
      });

  Future<void> _share(String path) async {
    if (widget.sharer != null) {
      await widget.sharer!(path);
      return;
    }
    await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile(
            path,
            name: p.basename(path),
            mimeType: 'application/vnd.sqlite3',
          ),
        ],
      ),
    );
  }

  Future<void> _export(String? selectedPath) => _run(() async {
        final path = selectedPath ?? await _repository.createBackup();
        await _share(path);
        return 'Backup share sheet খোলা হয়েছে:\n$path\n\nইমেইল, Drive বা অন্য app বেছে file সেভ/শেয়ার করুন।';
      });

  Future<String?> _pickFile() async {
    if (widget.picker != null) return widget.picker!();
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['db', 'zip'],
    );
    if (files.isEmpty) return null;
    return files.first.path;
  }

  Future<void> _restore(String path) async {
    if (!KmeSession.instance.has('admin_settings_backup') &&
        !await askAdminPassword(context)) {
      return;
    }
    if (!context.mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm Restore'),
        content: SingleChildScrollView(
          child: Text(
            'এই backup restore করলে বর্তমান database বদলাবে।\n\n'
            'আগে separate safety copy হবে এবং restored file read-back test হবে।\n\n$path',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('confirm-restore'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    CloudSyncEngine.instance.stop();
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final result = await _repository.restoreFromFile(path);
      if (!mounted) return;
      setState(() {
        _message = 'Restore verified. Safety copy:\n${result.safetyCopyPath}';
        // The success dialog stays open until the user acknowledges it;
        // do not leave the underlying screen spinning while awaiting it.
        _busy = false;
      });
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Restore complete'),
          content: SingleChildScrollView(
            child: Text(
              'Backup-এর data SQLite read-back test-এ পাওয়া গেছে।\n\n'
              'Safety copy:\n${result.safetyCopyPath}\n\n'
              'এখন KME POS বন্ধ করে আবার চালু করুন।',
            ),
          ),
          actions: [
            FilledButton(
              key: const Key('restore-close-restart'),
              onPressed: () {
                Navigator.pop(dialogContext);
                if (widget.exitApp != null) {
                  widget.exitApp!();
                } else {
                  SystemNavigator.pop();
                }
              },
              child: const Text('Close & Restart'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _message = 'Restore ব্যর্থ: $e');
      // The repository rolls back to the previous DB on failure. Restart
      // sync only after that rollback has completed.
      unawaited(CloudSyncEngine.instance.start());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreFile() async {
    final path = await _pickFile();
    if (path == null || !mounted) return;
    await _restore(path);
  }

  Widget _button({
    required String key,
    required String label,
    required VoidCallback onPressed,
    bool filled = false,
  }) {
    final child = _busy
        ? const SizedBox(
            height: 20,
            width: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Text(label);
    return SizedBox(
      width: double.infinity,
      child: filled
          ? FilledButton(key: Key(key), onPressed: _busy ? null : onPressed, child: child)
          : OutlinedButton(key: Key(key), onPressed: _busy ? null : onPressed, child: child),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Backup / Restore / Email')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'DATA LOCATION',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    SelectableText(
                      'Live DB: Android app-private Documents/kme_pos.db\n'
                      'Backup: Android app-private Documents/kme_backups/\n\n'
                      'Actual Android path (সাধারণত /storage/emulated/0/Android/data/<package>/files/) '
                      'backup হওয়ার পরে এখানে দেখানো হবে। Android/data folder সরাসরি file manager-এ দেখা নাও যেতে পারে।',
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            _button(key: 'backup-now', label: 'Backup Now', onPressed: _backupNow, filled: true),
            const SizedBox(height: 8),
            _button(
              key: 'backup-export',
              label: 'Export / Email (latest backup)',
              onPressed: () => _export(null),
            ),
            const SizedBox(height: 8),
            _button(key: 'backup-refresh', label: 'Refresh saved backups', onPressed: () => _refresh()),
            if (_message != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.grey.shade400),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SelectableText(_message!, key: const Key('backup-message')),
              ),
            ],
            const SizedBox(height: 16),
            const Text(
              'Restore Selected (tap a file to restore)',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            if (_backups.isEmpty)
              const Text('এখনো saved backup তালিকা খালি। Backup Now চাপুন।'),
            ..._backups.map(
              (item) => Card(
                child: ListTile(
                  leading: const Icon(Icons.storage),
                  title: Text(item.name),
                  subtitle: Text(
                    '${item.path}\n${(item.sizeBytes / 1024).toStringAsFixed(1)} KB',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(Icons.restore),
                  onTap: _busy ? null : () => _restore(item.path),
                ),
              ),
            ),
            const SizedBox(height: 12),
            _button(
              key: 'backup-restore-file',
              label: 'Restore File (.db / .zip) 🔒',
              onPressed: _restoreFile,
            ),
            const SizedBox(height: 8),
            const Text(
              'Export/Email Android share sheet ব্যবহার করে। SMTP password সংরক্ষণ বা automatic email করা হয় না।',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}
