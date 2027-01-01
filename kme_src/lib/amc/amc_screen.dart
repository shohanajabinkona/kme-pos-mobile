import '../common/draggable_fab.dart';
import 'package:flutter/material.dart';

import 'amc_repository.dart';

/// Ports kme.py's AMC Contracts module into two tabs: the contract list
/// (with a "+ New Contract" form mirroring `kme_amc_window`) and the
/// "Due Visits" list (mirroring `kme_mark_visit_done`). Receiving a
/// payment against an existing contract (`kme_amc_receive`) is reachable
/// by tapping a contract.
class AmcScreen extends StatefulWidget {
  const AmcScreen({super.key});

  @override
  State<AmcScreen> createState() => _AmcScreenState();
}

class _AmcScreenState extends State<AmcScreen> with SingleTickerProviderStateMixin {
  final _repo = AmcRepository();
  late final TabController _tab = TabController(length: 2, vsync: this);
  List<AmcContract> _contracts = [];
  List<AmcVisit> _dueVisits = [];
  bool _loading = true;

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final contracts = await _repo.listContracts();
    final visits = await _repo.listDueVisits();
    if (!mounted) return;
    setState(() {
      _contracts = contracts;
      _dueVisits = visits;
      _loading = false;
    });
  }

  Future<void> _newContract() async {
    final saved = await showDialog<bool>(context: context, builder: (_) => _AmcContractDialog(repo: _repo));
    if (saved == true) _refresh();
  }

  Future<void> _markDone(AmcVisit v) async {
    final tech = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final ctl = TextEditingController();
        return AlertDialog(
          title: Text('Visit for ${v.contractNo}'),
          content: TextField(controller: ctl, decoration: const InputDecoration(labelText: 'Technician name')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: const Text('Mark Done')),
          ],
        );
      },
    );
    if (tech == null) return;
    await _repo.markVisitDone(v.id, tech);
    _refresh();
  }

  Future<void> _receivePayment(AmcContract c) async {
    final remaining = c.amount - c.paidAmount;
    final ctl = TextEditingController(text: remaining.toStringAsFixed(2));
    String method = 'Cash';
    final amount = await showDialog<double>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text('Receive payment -- ${c.contractNo}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Remaining: ৳${remaining.toStringAsFixed(2)}'),
              TextField(
                controller: ctl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Amount'),
              ),
              DropdownButtonFormField<String>(
                initialValue: method,
                items: const ['Cash', 'Bank', 'bKash', 'Nagad', 'Rocket', 'Card', 'Cheque']
                    .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                    .toList(),
                onChanged: (v) => setD(() => method = v ?? 'Cash'),
                decoration: const InputDecoration(labelText: 'Method'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, double.tryParse(ctl.text) ?? 0), child: const Text('Receive')),
          ],
        ),
      ),
    );
    if (amount == null || amount <= 0) return;
    try {
      await _repo.receivePayment(contractNo: c.contractNo, amount: amount, method: method, createdBy: 'mobile');
      _refresh();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('AMC Contracts'),
        bottom: TabBar(controller: _tab, tabs: const [Tab(text: 'Contracts'), Tab(text: 'Due Visits')]),
      ),
      body: DraggableFab(onTap: _newContract, label: 'New Contract', icon: Icons.add, child: _loading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tab,
              children: [
                _contracts.isEmpty
                    ? const Center(child: Text('কোনো AMC চুক্তি নেই'))
                    : RefreshIndicator(
                        onRefresh: _refresh,
                        child: ListView.separated(
                          itemCount: _contracts.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (context, i) {
                            final c = _contracts[i];
                            return ListTile(
                              title: Text('${c.contractNo} -- ${c.clientName}'),
                              subtitle: Text(
                                '${c.productName}  •  till ${c.endDate}  •  ${c.visitsDone}/${c.visitsTotal} visits\n'
                                '৳${c.paidAmount.toStringAsFixed(2)} / ৳${c.amount.toStringAsFixed(2)} received',
                              ),
                              isThreeLine: true,
                              trailing: c.paidAmount < c.amount - 0.004
                                  ? TextButton(onPressed: () => _receivePayment(c), child: const Text('Receive'))
                                  : const Icon(Icons.check_circle, color: Colors.green),
                            );
                          },
                        ),
                      ),
                _dueVisits.isEmpty
                    ? const Center(child: Text('কোনো pending visit নেই'))
                    : RefreshIndicator(
                        onRefresh: _refresh,
                        child: ListView.separated(
                          itemCount: _dueVisits.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (context, i) {
                            final v = _dueVisits[i];
                            return ListTile(
                              title: Text('${v.dueDate}  •  ${v.contractNo}'),
                              subtitle: Text('${v.clientName} -- ${v.productName}\n${v.checklist}'),
                              isThreeLine: true,
                              trailing: FilledButton(onPressed: () => _markDone(v), child: const Text('Done')),
                            );
                          },
                        ),
                      ),
              ],
            )),
    );
  }
}

class _AmcContractDialog extends StatefulWidget {
  final AmcRepository repo;
  const _AmcContractDialog({required this.repo});

  @override
  State<_AmcContractDialog> createState() => _AmcContractDialogState();
}

class _AmcContractDialogState extends State<_AmcContractDialog> {
  final _nameCtl = TextEditingController();
  final _phoneCtl = TextEditingController();
  final _productCtl = TextEditingController();
  final _serialCtl = TextEditingController();
  final _visitsCtl = TextEditingController(text: '4');
  final _amountCtl = TextEditingController(text: '0');
  final _paidCtl = TextEditingController(text: '0');
  final _checklistCtl = TextEditingController(text: 'Cleaning, Voltage check, Firmware update, Performance test');
  String _frequency = 'Monthly';
  String _method = 'Cash';
  late DateTime _start = DateTime.now();
  late DateTime _end = DateTime(_start.year + 1, _start.month, _start.day);
  bool _busy = false;
  String? _error;

  Future<void> _pickDate(bool isStart) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: isStart ? _start : _end,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked != null) setState(() => isStart ? _start = picked : _end = picked);
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.repo.createContract(
        clientName: _nameCtl.text,
        clientPhone: _phoneCtl.text,
        clientAddress: '',
        productName: _productCtl.text,
        model: '',
        serial: _serialCtl.text,
        startDate: _start,
        endDate: _end,
        frequency: _frequency,
        visitsTotal: int.tryParse(_visitsCtl.text) ?? 4,
        amount: double.tryParse(_amountCtl.text) ?? 0,
        paidAmount: double.tryParse(_paidCtl.text) ?? 0,
        checklist: _checklistCtl.text,
        notes: '',
        paymentMethod: _method,
        createdBy: 'mobile',
      );
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      setState(() {
        _busy = false;
        _error = '$e';
      });
    }
  }

  String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New AMC / Maintenance Contract'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: _nameCtl, decoration: const InputDecoration(labelText: 'Client name *')),
              TextField(controller: _phoneCtl, decoration: const InputDecoration(labelText: 'Phone')),
              TextField(controller: _productCtl, decoration: const InputDecoration(labelText: 'Product')),
              TextField(controller: _serialCtl, decoration: const InputDecoration(labelText: 'Serial / IMEI')),
              Row(
                children: [
                  Expanded(child: TextButton(onPressed: () => _pickDate(true), child: Text('Start: ${_ymd(_start)}'))),
                  Expanded(child: TextButton(onPressed: () => _pickDate(false), child: Text('End: ${_ymd(_end)}'))),
                ],
              ),
              DropdownButtonFormField<String>(
                initialValue: _frequency,
                decoration: const InputDecoration(labelText: 'Frequency'),
                items: AmcRepository.frequencies.map((f) => DropdownMenuItem(value: f, child: Text(f))).toList(),
                onChanged: (v) => setState(() => _frequency = v ?? 'Monthly'),
              ),
              TextField(
                controller: _visitsCtl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Total visits'),
              ),
              TextField(
                controller: _amountCtl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Contract amount'),
              ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _paidCtl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Paid now'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _method,
                      decoration: const InputDecoration(labelText: 'Method'),
                      items: const ['Cash', 'Bank', 'bKash', 'Nagad', 'Rocket', 'Card', 'Cheque']
                          .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                          .toList(),
                      onChanged: (v) => setState(() => _method = v ?? 'Cash'),
                    ),
                  ),
                ],
              ),
              TextField(controller: _checklistCtl, decoration: const InputDecoration(labelText: 'Checklist')),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!, style: const TextStyle(color: Colors.red)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _busy ? null : _save, child: const Text('Save')),
      ],
    );
  }
}
