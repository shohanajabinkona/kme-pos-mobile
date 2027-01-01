import '../common/draggable_fab.dart';
import 'package:flutter/material.dart';

import '../settings/auth_repository.dart';
import 'demo_stock_repository.dart';
import 'product_repository.dart';

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key});

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  final _repo = ProductRepository();
  List<Product> _products = [];
  String _query = '';

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final list = await _repo.list(query: _query);
      if (mounted) setState(() => _products = list);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('লোড করতে সমস্যা: $e')));
      }
    }
  }

  Future<bool> _askAdmin() async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Admin password 🔒'),
        content: TextField(controller: c, obscureText: true, autofocus: true, decoration: const InputDecoration(labelText: 'Admin password')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('OK')),
        ],
      ),
    );
    if (ok != true) return false;
    if (await AuthRepository().verify(c.text)) return true;
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('পাসওয়ার্ড ভুল')));
    return false;
  }

  Future<void> _menu(String v) async {
    final demo = DemoStockRepository();
    String msg;
    if (v == 'load') {
      final n = await demo.loadDemo();
      msg = '$n টি ডেমো আইটেম লোড হয়েছে';
    } else {
      if (!await _askAdmin()) return;
      final all = v == 'clear_all';
      if (!mounted) return;
      final sure = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(all ? 'সব প্রোডাক্ট ও স্টক মুছবেন?' : 'ডেমো আইটেম মুছবেন?'),
          content: Text(all
              ? 'সব প্রোডাক্ট ও ব্যাচ স্থায়ীভাবে মুছে যাবে। বিক্রির ইতিহাস আছে এমন পণ্য থেকে যাবে।'
              : 'অটো-লোড হওয়া ডেমো আইটেম (101-195) মুছবে। আপনার যোগ করা আইটেম থাকবে।'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('বাতিল')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('মুছুন')),
          ],
        ),
      );
      if (sure != true) return;
      final (removed, kept) = all ? await demo.clearAll() : await demo.clearDemo();
      msg = '$removed টি মুছেছে' + (kept > 0 ? ', $kept টি রাখা হয়েছে (বিক্রির ইতিহাস আছে)' : '');
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    _reload();
  }

  Future<void> _openEditor({Product? existing}) async {
    final result = await showDialog<Product>(
      context: context,
      builder: (_) => _ProductEditorDialog(existing: existing),
    );
    if (result != null) {
      try {
        await _repo.upsert(result);
        _reload();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('প্রোডাক্ট সেভ হয়নি: $e')));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Inventory / Stock'),
        actions: [
          PopupMenuButton<String>(
            onSelected: _menu,
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'load', child: Text('Load Demo Products')),
              PopupMenuItem(value: 'clear_demo', child: Text('Clear Demo Items 🔒')),
              PopupMenuItem(value: 'clear_all', child: Text('Clear ALL Stock 🔒')),
            ],
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: TextField(
              decoration: const InputDecoration(
                hintText: 'Search name/code…',
                prefixIcon: Icon(Icons.search),
                filled: true,
                border: OutlineInputBorder(borderSide: BorderSide.none),
              ),
              onChanged: (v) {
                _query = v;
                _reload();
              },
            ),
          ),
        ),
      ),
      body: DraggableFab(onTap: () => _openEditor(), label: 'Add item', icon: Icons.add, child: _products.isEmpty
          ? const Center(child: Text('কোনো প্রোডাক্ট নেই। + চেপে যোগ করুন।'))
          : ListView.separated(
              itemCount: _products.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final p = _products[i];
                final low = p.stock <= 0;
                return ListTile(
                  title: Text(p.name),
                  subtitle: Text('Code: ${p.code}  •  Price: ৳${p.price.toStringAsFixed(2)}'),
                  trailing: Text(
                    'Stock: ${p.stock.toStringAsFixed(0)}',
                    style: TextStyle(
                      color: low ? Colors.red : null,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  onTap: () => _openEditor(existing: p),
                );
              },
            )),
    );
  }
}

class _ProductEditorDialog extends StatefulWidget {
  final Product? existing;
  const _ProductEditorDialog({this.existing});

  @override
  State<_ProductEditorDialog> createState() => _ProductEditorDialogState();
}

class _ProductEditorDialogState extends State<_ProductEditorDialog> {
  late final _code = TextEditingController(text: widget.existing?.code ?? '');
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _price = TextEditingController(text: widget.existing?.price.toString() ?? '');
  late final _purchase = TextEditingController(text: widget.existing?.purchasePrice.toString() ?? '');
  late final _stock = TextEditingController(text: widget.existing?.stock.toString() ?? '0');

  @override
  Widget build(BuildContext context) {
    final editing = widget.existing != null;
    return AlertDialog(
      title: Text(editing ? 'Product edit' : 'New product'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _code,
              enabled: !editing,
              decoration: const InputDecoration(labelText: 'Code (unique)'),
            ),
            TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name')),
            TextField(
              controller: _price,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Sale price'),
            ),
            TextField(
              controller: _purchase,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Purchase price'),
            ),
            TextField(
              controller: _stock,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Stock qty'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            if (_code.text.trim().isEmpty || _name.text.trim().isEmpty) return;
            Navigator.pop(
              context,
              Product(
                code: _code.text.trim(),
                name: _name.text.trim(),
                price: double.tryParse(_price.text) ?? 0,
                purchasePrice: double.tryParse(_purchase.text) ?? 0,
                stock: double.tryParse(_stock.text) ?? 0,
              ),
            );
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
