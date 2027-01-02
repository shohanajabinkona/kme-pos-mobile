import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Full-screen camera scanner. Pops with the scanned text. With
/// [continuous] true it stays open and calls [onCode] for each new code
/// (used for fast billing / GRN entry); otherwise it returns on first hit.
class ScanScreen extends StatefulWidget {
  final String title;
  final bool continuous;
  final Future<String?> Function(String code)? onCode; // returns a message to show

  const ScanScreen({super.key, this.title = 'Scan barcode', this.continuous = false, this.onCode});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final _ctl = MobileScannerController(detectionSpeed: DetectionSpeed.noDuplicates);
  final _manual = TextEditingController();
  String? _last;
  String? _msg;
  DateTime _lastAt = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> _handle(String code) async {
    code = code.trim();
    if (code.isEmpty) return;
    final now = DateTime.now();
    if (code == _last && now.difference(_lastAt).inMilliseconds < 1500) return;
    _last = code;
    _lastAt = now;
    if (!widget.continuous) {
      if (mounted) Navigator.of(context).pop(code);
      return;
    }
    final m = await widget.onCode?.call(code);
    if (mounted) setState(() => _msg = m ?? code);
  }

  @override
  void dispose() {
    _ctl.dispose();
    _manual.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [IconButton(icon: const Icon(Icons.flash_on), onPressed: () => _ctl.toggleTorch())],
      ),
      body: Column(children: [
        Expanded(
          child: MobileScanner(
            controller: _ctl,
            onDetect: (cap) {
              for (final b in cap.barcodes) {
                final v = b.rawValue;
                if (v != null) {
                  _handle(v);
                  break;
                }
              }
            },
          ),
        ),
        if (_msg != null)
          Container(width: double.infinity, color: Colors.green.shade50, padding: const EdgeInsets.all(10), child: Text(_msg!)),
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(children: [
            Expanded(child: TextField(controller: _manual, decoration: const InputDecoration(labelText: 'Manual code / serial'))),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () {
                _handle(_manual.text);
                _manual.clear();
              },
              child: const Text('OK'),
            ),
          ]),
        ),
        if (widget.continuous)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
          ),
      ]),
    );
  }
}
