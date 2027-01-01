import 'package:flutter/material.dart';

import 'system_speed_repository.dart';

/// Real database maintenance and query-plan diagnostics for the Tools menu.
class SystemSpeedScreen extends StatefulWidget {
  final SystemSpeedRepository? repository;

  const SystemSpeedScreen({super.key, this.repository});

  @override
  State<SystemSpeedScreen> createState() => _SystemSpeedScreenState();
}

class _SystemSpeedScreenState extends State<SystemSpeedScreen> {
  late final SystemSpeedRepository _repository;
  SystemSpeedStats? _stats;
  List<QueryPlanInfo> _plans = const [];
  String? _message;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _repository = widget.repository ?? SystemSpeedRepository();
    _refresh(showErrors: false);
  }

  Future<void> _refresh({bool showErrors = true}) async {
    try {
      final stats = await _repository.stats();
      if (mounted) setState(() => _stats = stats);
    } catch (e) {
      if (showErrors && mounted) setState(() => _message = 'Stats পড়া যায়নি: $e');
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

  Future<void> _optimize() => _run(() async {
        final message = await _repository.optimize();
        await _refresh(showErrors: false);
        return message;
      });

  Future<void> _checkPlans() => _run(() async {
        final plans = await _repository.checkQueryPlans();
        if (mounted) setState(() => _plans = plans);
        return '${plans.length} query plan checked.';
      });

  Widget _action(String key, String label, VoidCallback onPressed) {
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        key: Key(key),
        onPressed: _busy ? null : onPressed,
        child: _busy
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(label),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final stats = _stats;
    return Scaffold(
      appBar: AppBar(title: const Text('System Speed & Auto-Optimize')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SelectableText(
                  stats == null
                      ? 'SQLite stats লোড হচ্ছে…'
                      : 'Database: ${stats.databasePath}\n'
                          'DB size: ${(stats.databaseBytes / 1024).toStringAsFixed(1)} KB\n'
                          'WAL size: ${(stats.walBytes / 1024).toStringAsFixed(1)} KB\n'
                          'Indexes: ${stats.indexCount}\n'
                          'Integrity: ${stats.integrity}',
                ),
              ),
            ),
            const SizedBox(height: 12),
            _action('optimize-now', 'Run Auto-Optimize Now', _optimize),
            const SizedBox(height: 8),
            _action('optimize-refresh', 'Refresh Stats', () => _refresh()),
            const SizedBox(height: 8),
            _action('optimize-plans', 'Check Query Plans', _checkPlans),
            if (_message != null) ...[
              const SizedBox(height: 12),
              SelectableText(_message!),
            ],
            if (_plans.isNotEmpty) ...[
              const SizedBox(height: 16),
              const Text('Query plans', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              ..._plans.map(
                (plan) => Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: SelectableText('${plan.label}\n${plan.detail}'),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            const Text(
              'Auto-Optimize manually runs SQLite optimize, ANALYZE, WAL checkpoint and incremental vacuum. '
              'এটি data delete করে না; backup আগে রাখুন।',
            ),
          ],
        ),
      ),
    );
  }
}
