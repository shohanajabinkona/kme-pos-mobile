import 'package:flutter/material.dart';

import 'reports_repository.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  final _repo = ReportsRepository();
  List<DailySalesRow> _daily = [];
  StockSummary? _stock;
  DueSummary? _due;
  List<Map<String, Object?>> _lowStock = [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final daily = await _repo.dailySales();
      final stock = await _repo.stockSummary();
      final due = await _repo.dueSummary();
      final low = await _repo.lowStock();
      if (mounted) {
        setState(() {
          _daily = daily;
          _stock = stock;
          _due = due;
          _lowStock = low;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Report লোড করতে সমস্যা: $e')));
      }
    }
  }

  Widget _summaryCard(String title, String value, {Color? color}) {
    return Expanded(
      child: Card(
        color: color,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 12, color: Colors.black54)),
              const SizedBox(height: 4),
              Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Reports')),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Row(
              children: [
                _summaryCard('কাস্টমার বাকি', '৳${(_due?.customerDueTotal ?? 0).toStringAsFixed(2)}'),
                const SizedBox(width: 8),
                _summaryCard('ভেন্ডর বাকি', '৳${(_due?.vendorDueTotal ?? 0).toStringAsFixed(2)}'),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _summaryCard('মোট প্রোডাক্ট', '${_stock?.productCount ?? 0}'),
                const SizedBox(width: 8),
                _summaryCard('স্টক ভ্যালু (cost)', '৳${(_stock?.totalStockValue ?? 0).toStringAsFixed(2)}'),
              ],
            ),
            const SizedBox(height: 16),
            const Text('দৈনিক বিক্রয় (গত ১৪ দিন)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            if (_daily.isEmpty)
              const Padding(padding: EdgeInsets.all(12), child: Text('কোনো বিক্রয় নেই'))
            else
              Card(
                child: Column(
                  children: _daily
                      .map((d) => ListTile(
                            dense: true,
                            title: Text(d.day),
                            subtitle: Text('${d.billCount} বিল'),
                            trailing: Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text('৳${d.total.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold)),
                                if (d.due > 0.01)
                                  Text('বাকি ৳${d.due.toStringAsFixed(2)}', style: const TextStyle(color: Colors.red, fontSize: 11)),
                              ],
                            ),
                          ))
                      .toList(),
                ),
              ),
            const SizedBox(height: 16),
            Text('কম স্টক (≤৫) — ${_lowStock.length} টা', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            if (_lowStock.isEmpty)
              const Padding(padding: EdgeInsets.all(12), child: Text('সব প্রোডাক্টের স্টক ঠিক আছে'))
            else
              Card(
                child: Column(
                  children: _lowStock
                      .map((p) => ListTile(
                            dense: true,
                            title: Text('${p['name']}'),
                            subtitle: Text('${p['code']}'),
                            trailing: Text('${p['stock']}', style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
                          ))
                      .toList(),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
