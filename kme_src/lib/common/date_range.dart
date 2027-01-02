import 'package:flutter/material.dart';

String ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// From / To date filter for any search form. Empty = no date limit.
/// Keys: `<prefix>-from`, `<prefix>-to`, `<prefix>-clear`.
class DateRangeBar extends StatelessWidget {
  final String? from, to;
  final void Function(String? from, String? to) onChanged;
  final String prefix;
  const DateRangeBar({super.key, required this.from, required this.to, required this.onChanged, this.prefix = 'dr'});

  Future<void> _pick(BuildContext c, bool isFrom) async {
    final cur = DateTime.tryParse((isFrom ? from : to) ?? '') ?? DateTime.now();
    final d = await showDatePicker(context: c, initialDate: cur, firstDate: DateTime(2000), lastDate: DateTime(2100));
    if (d == null) return;
    final s = ymd(d);
    onChanged(isFrom ? s : from, isFrom ? to : s);
  }

  @override
  Widget build(BuildContext context) {
    Widget f(String label, String? v, bool isFrom) => Expanded(
          child: InkWell(
            key: Key('$prefix-${isFrom ? 'from' : 'to'}'),
            onTap: () => _pick(context, isFrom),
            child: InputDecorator(
              decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true, suffixIcon: const Icon(Icons.calendar_month, size: 18)),
              child: Text(v ?? 'সব তারিখ', style: TextStyle(fontSize: 13, color: v == null ? Colors.grey : null)),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
      child: Row(children: [
        f('From', from, true),
        const SizedBox(width: 6),
        f('To', to, false),
        IconButton(key: Key('$prefix-clear'), tooltip: 'তারিখ মুছুন', onPressed: (from == null && to == null) ? null : () => onChanged(null, null), icon: const Icon(Icons.clear)),
      ]),
    );
  }
}

/// SQL fragment `col BETWEEN ...` for an optional range; adds to [where]/[args].
void addDateRange(List<String> where, List<Object?> args, String col, String? from, String? to) {
  if (from != null && from.isNotEmpty) {
    where.add('substr($col,1,10) >= ?');
    args.add(from);
  }
  if (to != null && to.isNotEmpty) {
    where.add('substr($col,1,10) <= ?');
    args.add(to);
  }
}
