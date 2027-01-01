import 'package:flutter/material.dart';

import '../db/database_helper.dart';

/// Floating "Add" button the user can drag to any free spot. It starts at
/// the top-right (clear of lists and bottom bars) and remembers where it was
/// left (shared by every screen, for the running app).
class DraggableFab extends StatefulWidget {
  final Widget child;
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  const DraggableFab({super.key, required this.child, required this.onTap, this.label = 'Add item', this.icon = Icons.add});

  @override
  State<DraggableFab> createState() => _DraggableFabState();
}

class _DraggableFabState extends State<DraggableFab> {
  static Offset? _saved; // survives screen changes while the app runs
  static bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  /// Position is also kept in the database, so it is the same after the app restarts.
  Future<void> _restore() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final db = await DatabaseHelper.instance.database;
      final r = await db.query('meta', where: "key IN ('fab_x','fab_y')");
      final m = {for (final x in r) '${x['key']}': double.tryParse('${x['value']}')};
      if (m['fab_x'] != null && m['fab_y'] != null && _saved == null && mounted) {
        setState(() => _saved = Offset(m['fab_x']!, m['fab_y']!));
      }
    } catch (_) {}
  }

  Future<void> _persist() async {
    final p = _saved;
    if (p == null) return;
    try {
      final db = await DatabaseHelper.instance.database;
      await db.rawInsert("INSERT OR REPLACE INTO meta (key,value) VALUES ('fab_x', ?)", ['${p.dx}']);
      await db.rawInsert("INSERT OR REPLACE INTO meta (key,value) VALUES ('fab_y', ?)", ['${p.dy}']);
    } catch (_) {}
  }
  static const _w = 170.0, _h = 44.0; // _w = room kept for clamping

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final maxX = (box.maxWidth - _w).clamp(0.0, double.infinity);
      final maxY = (box.maxHeight - _h).clamp(0.0, double.infinity);
      final pos = _saved ?? Offset(maxX - 12, 8);
      final dx = pos.dx.clamp(0.0, maxX);
      final dy = pos.dy.clamp(0.0, maxY);
      return Stack(children: [
        Positioned.fill(child: Padding(padding: const EdgeInsets.only(top: _h + 14), child: widget.child)),
        Positioned(
          left: dx,
          top: dy,
          child: GestureDetector(
            onPanEnd: (_) => _persist(),
            onPanUpdate: (d) => setState(() => _saved = Offset((dx + d.delta.dx).clamp(0.0, maxX), (dy + d.delta.dy).clamp(0.0, maxY))),
            child: Material(
              elevation: 4,
              color: Theme.of(context).colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(22),
              child: InkWell(
                key: const ValueKey('draggable-fab'),
                borderRadius: BorderRadius.circular(22),
                onTap: widget.onTap,
                child: SizedBox(
                  height: _h,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.drag_indicator, size: 18),
                    Icon(widget.icon, size: 18),
                    const SizedBox(width: 6),
                    Text(widget.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                  ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      ]);
    });
  }
}
