import '../common/draggable_fab.dart';
import '../common/date_range.dart';
import 'package:flutter/material.dart';

import '../inventory/product_repository.dart';
import 'repair_repository.dart';

class RepairScreen extends StatefulWidget {
  const RepairScreen({super.key});

  @override
  State<RepairScreen> createState() => _RepairScreenState();
}

const _statuses = ['All', 'Received', 'Diagnosis', 'Ready', 'Delivered', 'Cancelled'];

class _RepairScreenState extends State<RepairScreen> {
  final _repo = RepairRepository();
  final _searchCtl = TextEditingController();
  String? _from, _to;
  String _status = 'All';
  List<ServiceTicket> _tickets = [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final rows = await _repo.list(query: _searchCtl.text, status: _status, from: _from, to: _to);
    if (mounted) setState(() => _tickets = rows);
  }

  Future<void> _newTicket() async {
    final nameCtl = TextEditingController();
    final phoneCtl = TextEditingController();
    final productCtl = TextEditingController();
    final modelCtl = TextEditingController();
    final serialCtl = TextEditingController();
    final faultCtl = TextEditingController();
    final estPartsCtl = TextEditingController(text: '0');
    final estServiceCtl = TextEditingController(text: '0');
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('নতুন Repair Ticket'),
        content: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: nameCtl, decoration: const InputDecoration(labelText: 'Client name*')),
                TextField(controller: phoneCtl, decoration: const InputDecoration(labelText: 'Phone*')),
                TextField(controller: productCtl, decoration: const InputDecoration(labelText: 'Product*')),
                TextField(controller: modelCtl, decoration: const InputDecoration(labelText: 'Model')),
                TextField(controller: serialCtl, decoration: const InputDecoration(labelText: 'Serial')),
                TextField(controller: faultCtl, decoration: const InputDecoration(labelText: 'Fault description*'), maxLines: 2),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: estPartsCtl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Est. parts'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: estServiceCtl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Est. service'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('বাতিল')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('সেভ')),
        ],
      ),
    );
    if (ok != true) return;
    if (nameCtl.text.trim().isEmpty || phoneCtl.text.trim().isEmpty || productCtl.text.trim().isEmpty || faultCtl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Client name, phone, product, fault description আবশ্যক')));
      return;
    }
    final ticketNo = await _repo.createTicket(
      clientName: nameCtl.text.trim(),
      clientPhone: phoneCtl.text.trim(),
      productName: productCtl.text.trim(),
      model: modelCtl.text.trim(),
      serial: serialCtl.text.trim(),
      faultDesc: faultCtl.text.trim(),
      estParts: double.tryParse(estPartsCtl.text) ?? 0,
      estService: double.tryParse(estServiceCtl.text) ?? 0,
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Ticket তৈরি হয়েছে: $ticketNo')));
    }
    _reload();
  }

  Future<void> _openTicket(ServiceTicket t) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => _TicketDetailScreen(ticket: t, repo: _repo)));
    _reload();
  }

  Color _statusColor(String s) {
    switch (s) {
      case 'Delivered':
        return Colors.green;
      case 'Cancelled':
        return Colors.red;
      case 'Ready':
        return Colors.blue;
      case 'Diagnosis':
        return Colors.orange;
      default:
        return Colors.grey;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Repair / Service')),
      body: DraggableFab(onTap: _newTicket, label: 'New ticket', icon: Icons.add, child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              children: [
                TextField(
                  controller: _searchCtl,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Ticket no / phone / serial / নাম দিয়ে খুঁজুন...',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (_) => _reload(),
                ),
                DateRangeBar(prefix: 'rp', from: _from, to: _to, onChanged: (f, t) { setState(() { _from = f; _to = t; }); _reload(); }),
                const SizedBox(height: 8),
                SizedBox(
                  height: 36,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: _statuses
                        .map((s) => Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                label: Text(s),
                                selected: _status == s,
                                onSelected: (_) {
                                  setState(() => _status = s);
                                  _reload();
                                },
                              ),
                            ))
                        .toList(),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _tickets.isEmpty
                ? const Center(child: Text('কোনো ticket নেই'))
                : ListView.separated(
                    itemCount: _tickets.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final t = _tickets[i];
                      return ListTile(
                        title: Text('${t.ticketNo}  —  ${t.productName}'),
                        subtitle: Text('${t.clientName} (${t.clientPhone})'),
                        trailing: Chip(
                          label: Text(t.status),
                          backgroundColor: _statusColor(t.status).withValues(alpha: 0.15),
                          labelStyle: TextStyle(color: _statusColor(t.status)),
                        ),
                        onTap: () => _openTicket(t),
                      );
                    },
                  ),
          ),
        ],
      )),
    );
  }
}

class _TicketDetailScreen extends StatefulWidget {
  final ServiceTicket ticket;
  final RepairRepository repo;
  const _TicketDetailScreen({required this.ticket, required this.repo});

  @override
  State<_TicketDetailScreen> createState() => _TicketDetailScreenState();
}

class _TicketDetailScreenState extends State<_TicketDetailScreen> {
  late ServiceTicket _t = widget.ticket;
  final _diagnosisCtl = TextEditingController();
  final _technicianCtl = TextEditingController();
  final _partsCtl = TextEditingController();
  final _serviceCtl = TextEditingController();
  final _paidCtl = TextEditingController();
  String _status = '';
  List<Map<String, Object?>> _parts = [];

  @override
  void initState() {
    super.initState();
    _diagnosisCtl.text = _t.diagnosis;
    _technicianCtl.text = _t.technician;
    _partsCtl.text = _t.partsTotal.toStringAsFixed(2);
    _serviceCtl.text = _t.serviceCharge.toStringAsFixed(2);
    _paidCtl.text = _t.paidAmount.toStringAsFixed(2);
    _status = _t.status;
    _loadParts();
  }

  Future<void> _loadParts() async {
    final rows = await widget.repo.listParts(_t.id!);
    if (mounted) setState(() => _parts = rows);
  }

  bool get _hasStockParts => _parts.isNotEmpty;

  Future<void> _addPartFromStock() async {
    final productRepo = ProductRepository();
    final product = await showDialog<Product>(
      context: context,
      builder: (_) => _PartPickerDialog(productRepo: productRepo),
    );
    if (product == null || !mounted) return;
    final qtyCtl = TextEditingController(text: '1');
    final rateCtl = TextEditingController(text: product.price.toStringAsFixed(2));
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(product.name),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Stock available: ${product.stock.toStringAsFixed(0)}'),
            TextField(controller: qtyCtl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Qty')),
            TextField(controller: rateCtl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Rate (charge to customer)')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('বাতিল')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('যোগ করুন')),
        ],
      ),
    );
    if (ok != true) return;
    final qty = double.tryParse(qtyCtl.text) ?? 0;
    final rate = double.tryParse(rateCtl.text) ?? 0;
    if (qty <= 0) return;
    try {
      await widget.repo.addPart(ticketId: _t.id!, code: product.code, qty: qty, chargeRate: rate);
      await _loadParts();
      final rows = await widget.repo.list(query: _t.ticketNo);
      if (mounted && rows.isNotEmpty) {
        setState(() {
          _t = rows.first;
          _partsCtl.text = _t.partsTotal.toStringAsFixed(2);
        });
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _save() async {
    await widget.repo.updateWork(
      id: _t.id!,
      diagnosis: _diagnosisCtl.text.trim(),
      technician: _technicianCtl.text.trim(),
      status: _status,
      // Once any part has been drawn from stock, parts_total is derived
      // (SUM of service_parts.total) and must not be clobbered by this
      // free-text box -- only pass it through for a ticket that still
      // has no stock-tracked parts at all (a flat manually-entered parts
      // cost, same as before this pass).
      partsTotal: _hasStockParts ? null : (double.tryParse(_partsCtl.text) ?? 0),
      serviceCharge: double.tryParse(_serviceCtl.text) ?? 0,
      paidAmount: double.tryParse(_paidCtl.text) ?? 0,
    );
    final rows = await widget.repo.list(query: _t.ticketNo);
    if (mounted && rows.isNotEmpty) {
      setState(() {
        _t = rows.first;
        _partsCtl.text = _t.partsTotal.toStringAsFixed(2);
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('সেভ হয়েছে')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final finalAmount = (double.tryParse(_partsCtl.text) ?? 0) + (double.tryParse(_serviceCtl.text) ?? 0);
    final due = (finalAmount - (double.tryParse(_paidCtl.text) ?? 0)).clamp(0, double.infinity);
    return Scaffold(
      appBar: AppBar(title: Text(_t.ticketNo)),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Text('${_t.clientName}  •  ${_t.clientPhone}', style: const TextStyle(fontWeight: FontWeight.bold)),
          Text('${_t.productName} ${_t.model.isNotEmpty ? '(${_t.model})' : ''} ${_t.serial.isNotEmpty ? 'SN:${_t.serial}' : ''}'),
          const SizedBox(height: 8),
          Text('Fault: ${_t.faultDesc}'),
          const Divider(height: 24),
          DropdownButtonFormField<String>(
            initialValue: _status,
            decoration: const InputDecoration(labelText: 'Status'),
            items: const ['Received', 'Diagnosis', 'Ready', 'Delivered', 'Cancelled']
                .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                .toList(),
            onChanged: (v) => setState(() => _status = v ?? _status),
          ),
          TextField(controller: _diagnosisCtl, decoration: const InputDecoration(labelText: 'Diagnosis'), maxLines: 2),
          TextField(controller: _technicianCtl, decoration: const InputDecoration(labelText: 'Technician')),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              const Text('Parts used (from stock)', style: TextStyle(fontWeight: FontWeight.bold)),
              TextButton.icon(
                onPressed: _addPartFromStock,
                icon: const Icon(Icons.add_box),
                label: const Text('Add part'),
              ),
            ],
          ),
          if (_parts.isEmpty)
            const Padding(padding: EdgeInsets.symmetric(vertical: 4), child: Text('এখনো stock থেকে কোনো part যোগ করা হয়নি'))
          else
            ..._parts.map((p) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${p['name']}  x${(p['qty'] as num).toStringAsFixed(0)}'),
                  subtitle: Text('cost ৳${((p['cost_total'] as num?) ?? 0).toStringAsFixed(2)}'),
                  trailing: Text('৳${((p['total'] as num?) ?? 0).toStringAsFixed(2)}'),
                )),
          const Divider(),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _partsCtl,
                  enabled: !_hasStockParts,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: _hasStockParts ? 'Parts cost (from stock, auto)' : 'Parts cost (manual)',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _serviceCtl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Service charge'),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ),
          TextField(
            controller: _paidCtl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Paid amount'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          Text('Final: ৳${finalAmount.toStringAsFixed(2)}   Due: ৳${due.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 16),
          FilledButton(onPressed: _save, child: const Text('সেভ করুন')),
        ],
      ),
    );
  }
}

/// Same shape as Billing's product picker -- search Inventory, pick one,
/// get it back as a [Product] with its current stock/price so the
/// caller can show "stock available" before confirming qty/rate.
class _PartPickerDialog extends StatefulWidget {
  final ProductRepository productRepo;
  const _PartPickerDialog({required this.productRepo});

  @override
  State<_PartPickerDialog> createState() => _PartPickerDialogState();
}

class _PartPickerDialogState extends State<_PartPickerDialog> {
  List<Product> _results = [];

  @override
  void initState() {
    super.initState();
    widget.productRepo.list().then((v) => setState(() => _results = v));
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: SizedBox(
        width: 400,
        height: 500,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                key: const ValueKey('repair-part-search'),
                autofocus: true,
                decoration: const InputDecoration(hintText: 'Search part/product…', prefixIcon: Icon(Icons.search)),
                onChanged: (v) async {
                  final r = await widget.productRepo.list(query: v);
                  setState(() => _results = r);
                },
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: _results.length,
                itemBuilder: (context, i) {
                  final p = _results[i];
                  return ListTile(
                    title: Text(p.name),
                    subtitle: Text('৳${p.price.toStringAsFixed(2)}  •  Stock: ${p.stock.toStringAsFixed(0)}'),
                    onTap: () => Navigator.pop(context, p),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
