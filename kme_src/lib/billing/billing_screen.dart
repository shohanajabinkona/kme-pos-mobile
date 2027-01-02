import 'package:flutter/material.dart';
import '../printing/invoice_print_screen.dart';

import '../inventory/product_repository.dart';
import '../membership/membership_repository.dart';
import '../barcode/barcode_resolver.dart';
import '../common/draggable_fab.dart';
import '../barcode/scan_screen.dart';
import '../due/due_repository.dart';
import 'sale_repository.dart';
import 'store_credit_repository.dart';

class BillingScreen extends StatefulWidget {
  const BillingScreen({super.key});

  @override
  State<BillingScreen> createState() => _BillingScreenState();
}

class _BillingScreenState extends State<BillingScreen> {
  final _saleRepo = SaleRepository();
  final _storeCreditRepo = StoreCreditRepository();
  final _membershipRepo = MembershipRepository();
  final _dueRepo = DueRepository();
  final _cart = <CartLine>[];
  final _nameCtl = TextEditingController(text: 'Walking Customer');
  final _phoneCtl = TextEditingController();
  final _discountCtl = TextEditingController(text: '0');
  final _paidCtl = TextEditingController();
  final _tenderCtl = TextEditingController();
  List<DueInvoiceRow> _openDues = [];
  final Set<String> _selectedDueBills = <String>{};
  String _dueLookupKey = '';
  bool _dueLoading = false;
  String _paymentMethod = 'Cash';
  bool _applyVat = true; // kme.py's checkout-time "VAT/TAX সহ" vs "ছাড়া" toggle
  bool _splitTender = false;

  // Direct Sell: kme.py's isolated POS track (`_ds_mode`, source ~line
  // 9094). A Direct Sell bill skips stock/FIFO, store credit, membership
  // and GL auto-posting entirely -- its money only reaches the main books
  // later, via the Direct Sell Reconciliation screen. This is a mode
  // toggle, not a per-bill checkbox that resets itself: a cashier running
  // an all-day Direct Sell counter flips it on once.
  bool _directSell = false;
  String _paymentMethod2 = 'bKash';
  final _paidCtl2 = TextEditingController();
  bool _busy = false;

  // Store credit: looked up fresh whenever the phone field settles, same
  // "available balance for this phone" the desktop shows at checkout.
  double _scAvailable = 0;
  bool _useStoreCredit = false;
  final _scUseCtl = TextEditingController();
  String _scLookupPhone = '';

  // Membership: looked up the same way -- phone settles, auto-detect an
  // active member (kme.py's `_on_cphone_change` does the same, via
  // `kme_active_member_for_phone`). Applying one does NOT add a second
  // discount: it just writes the member's discount into the SAME
  // _discountCtl the bill already has (ported exactly from `_member_show`
  // pre-filling the one discount box kme.py's checkout screen has).
  MemberInfo? _foundMember;
  int _appliedMemberId = 0;
  String _appliedMemberPlan = '';

  Future<void> _refreshMembership() async {
    final phone = _phoneCtl.text.trim();
    final member = await _membershipRepo.activeMemberForPhone(phone);
    if (!mounted || _phoneCtl.text.trim() != phone) return;
    setState(() => _foundMember = _appliedMemberId == 0 ? member : null);
  }

  void _applyMembership(MemberInfo m) {
    final amount = m.pct > 0 ? double.parse((_subtotal * m.pct / 100).toStringAsFixed(2)) : m.amount;
    setState(() {
      _discountCtl.text = amount.toStringAsFixed(2);
      _appliedMemberId = m.id;
      _appliedMemberPlan = m.plan;
      _foundMember = null;
    });
  }

  void _clearMembership() {
    setState(() {
      _appliedMemberId = 0;
      _appliedMemberPlan = '';
    });
  }

  Future<void> _enrolMember() async {
    final plans = await _membershipRepo.listPlans(activeOnly: true);
    if (!mounted) return;
    final result = await showDialog<MemberInfo>(
      context: context,
      builder: (_) => _MemberQuickAddDialog(
        repo: _membershipRepo,
        plans: plans,
        initialName: _nameCtl.text.trim() == 'Walking Customer' ? '' : _nameCtl.text.trim(),
        initialPhone: _phoneCtl.text.trim(),
      ),
    );
    if (result != null) {
      if (_phoneCtl.text.trim().isEmpty) _phoneCtl.text = result.phone;
      if (_nameCtl.text.trim().isEmpty || _nameCtl.text.trim() == 'Walking Customer') _nameCtl.text = result.name;
      _applyMembership(result);
    }
  }

  Future<void> _refreshStoreCredit() async {
    final phone = _phoneCtl.text.trim();
    if (phone == _scLookupPhone) return;
    _scLookupPhone = phone;
    final bal = phone.isEmpty ? 0.0 : await _storeCreditRepo.availableBalance(phone);
    if (!mounted || _phoneCtl.text.trim() != phone) return; // phone changed again meanwhile
    setState(() {
      _scAvailable = bal;
      if (bal <= 0.001) {
        _useStoreCredit = false;
      } else if (_useStoreCredit && _scUseCtl.text.trim().isEmpty) {
        _scUseCtl.text = bal.toStringAsFixed(2);
      }
    });
    await _refreshMembership();
  }

  static const _paymentMethods = ['Cash', 'Bank', 'bKash', 'Nagad', 'Rocket', 'Card', 'Cheque'];

  double get _subtotal => _cart.fold(0, (s, l) => s + l.lineTotal);
  double get _discount => double.tryParse(_discountCtl.text) ?? 0;
  double get _total => (_subtotal - _discount).clamp(0, double.infinity);
  double get _selectedDueTotal => _openDues
      .where((row) => _selectedDueBills.contains(row.billNo))
      .fold(0, (sum, row) => sum + row.liveDue);

  List<DueAllocationRequest> get _selectedDues => _openDues
      .where((row) => _selectedDueBills.contains(row.billNo))
      .map((row) => DueAllocationRequest(row.billNo, row.liveDue))
      .toList();

  Future<void> _refreshDue() async {
    if (_directSell) {
      _dueLookupKey = '';
      _openDues = const [];
      _selectedDueBills.clear();
      if (mounted) setState(() {});
      return;
    }
    final phone = _phoneCtl.text.trim();
    final name = _nameCtl.text.trim();
    final key = '$phone|${name.toLowerCase()}';
    if (key == _dueLookupKey) return;
    _dueLookupKey = key;
    _selectedDueBills.clear();
    if (phone.isEmpty && (name.isEmpty || name == 'Walking Customer')) {
      _openDues = const [];
      if (mounted) setState(() => _dueLoading = false);
      return;
    }
    if (mounted) setState(() => _dueLoading = true);
    try {
      final rows = await _dueRepo.openInvoices(phone: phone, name: name);
      if (!mounted || key != _dueLookupKey) return;
      setState(() => _openDues = rows);
    } catch (_) {
      if (mounted && key == _dueLookupKey) setState(() => _openDues = const []);
    } finally {
      if (mounted && key == _dueLookupKey) setState(() => _dueLoading = false);
    }
  }

  Future<void> _addProduct() async {
    final product = await showDialog<Product>(
      context: context,
      builder: (_) => const _ProductPickerDialog(),
    );
    if (product == null) return;
    setState(() {
      final i = _cart.indexWhere((l) => l.product.code == product.code);
      if (i >= 0) {
        _cart[i].qty += 1;
      } else {
        _cart.add(CartLine(product, 1));
      }
    });
  }

  /// Camera scan: a product barcode adds 1 unit; a serial number adds that
  /// exact serial (qty follows the serial count). Keeps scanning until Done.
  Future<void> _scan() async {
    final resolver = BarcodeResolver();
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ScanScreen(
        title: 'Scan to bill',
        continuous: true,
        onCode: (code) async {
          final hit = await resolver.resolve(code);
          if (hit == null) return '❌ "$code" পাওয়া যায়নি';
          if (!mounted) return null;
          setState(() {
            final i = _cart.indexWhere((l) => l.product.code == hit.product.code);
            final line = i >= 0 ? _cart[i] : CartLine(hit.product, 0);
            if (i < 0) _cart.add(line);
            if (hit.serial != null) {
              if (line.serials.contains(hit.serial)) return;
              line.serials.add(hit.serial!);
              line.qty = line.serials.length.toDouble();
            } else {
              line.qty += 1;
            }
          });
          return '✅ ${hit.product.name}${hit.serial != null ? ' (SN ${hit.serial})' : ''}';
        },
      ),
    ));
  }

  Future<void> _billAction(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('ব্যর্থ: $e')));
    }
  }

  Future<void> _checkout() async {
    if (_cart.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Cart empty')));
      return;
    }
    setState(() => _busy = true);
    try {
      // When splitting, a blank 1st-tender box means "nothing typed yet"
      // (0), not "pay the full total" -- that default only makes sense
      // for a single-tender bill.
      final paid = _splitTender ? (double.tryParse(_paidCtl.text) ?? 0) : (double.tryParse(_paidCtl.text) ?? _total);
      final scRequested = (!_directSell && _useStoreCredit) ? (double.tryParse(_scUseCtl.text) ?? 0) : 0.0;
      final tenderText = _tenderCtl.text.trim();
      final tendered = tenderText.isEmpty ? null : double.tryParse(tenderText);
      if (tenderText.isNotEmpty && tendered == null) {
        throw ArgumentError('Invalid tendered cash amount');
      }
      final result = await _saleRepo.checkout(
        cart: _cart,
        customerName: _nameCtl.text,
        customerPhone: _phoneCtl.text,
        discount: _discount,
        paidAmount: paid,
        paymentMethod: _paymentMethod,
        createdBy: 'mobile',
        applyVat: _applyVat,
        paymentMethod2: _splitTender ? _paymentMethod2 : null,
        paidAmount2: _splitTender ? (double.tryParse(_paidCtl2.text) ?? 0) : null,
        storeCreditRequested: scRequested,
        memberId: _directSell ? 0 : _appliedMemberId,
        memberPlan: _directSell ? '' : _appliedMemberPlan,
        directSell: _directSell,
        selectedDues: _directSell ? const [] : _selectedDues,
        tenderedAmount: tendered,
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Bill saved'),
          content: Text(
            'Bill No: ${result.billNo}\n'
            'Total: ৳${result.total.toStringAsFixed(2)}\n'
            'Paid: ৳${result.paid.toStringAsFixed(2)}\n'
            'Due: ৳${result.due.toStringAsFixed(2)}'
            '${_applyVat ? '\nVAT: ৳${result.vatAmount.toStringAsFixed(2)}   AIT: ৳${result.aitAmount.toStringAsFixed(2)} (included in total)' : '\n(VAT/TAX exempted for this bill)'}'
            '${result.storeCreditUsed > 0.004 ? '\nStore credit used: ৳${result.storeCreditUsed.toStringAsFixed(2)}' : ''}'
            '${result.dueSettled > 0.004 ? '\nOld due receipt: ৳${result.dueSettled.toStringAsFixed(2)} (${result.dueReceiptNo})' : ''}'
            '${result.advanceCreated > 0.004 ? '\nExcess kept as new store credit: ৳${result.advanceCreated.toStringAsFixed(2)}' : ''}'
            '${result.change > 0.004 ? '\nChange: ৳${result.change.toStringAsFixed(2)}' : ''}',
          ),
          actions: [
            TextButton(key: const ValueKey('bill-print-a4'), onPressed: () => _billAction(() => invoicePrintA4(result.billNo)), child: const Text('Print A4')),
            TextButton(key: const ValueKey('bill-print-80'), onPressed: () => _billAction(() => invoicePrintThermal(result.billNo)), child: const Text('Print 80mm')),
            TextButton(key: const ValueKey('bill-save-pdf'), onPressed: () => _billAction(() => invoiceSharePdf(result.billNo)), child: const Text('Save PDF / WhatsApp')),
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK')),
          ],
        ),
      );
      setState(() {
        _cart.clear();
        _nameCtl.text = 'Walking Customer';
        _phoneCtl.clear();
        _discountCtl.text = '0';
        _paidCtl.clear();
        _paidCtl2.clear();
        _tenderCtl.clear();
        _openDues = const [];
        _selectedDueBills.clear();
        _dueLookupKey = '';
        _splitTender = false;
        _useStoreCredit = false;
        _scUseCtl.clear();
        _scAvailable = 0;
        _scLookupPhone = '';
        _appliedMemberId = 0;
        _appliedMemberPlan = '';
        _foundMember = null;
      });
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('ভুল হয়েছে: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Billing'), actions: [IconButton(icon: const Icon(Icons.qr_code_scanner), tooltip: 'Scan', onPressed: _scan)]),
      body: DraggableFab(onTap: _addProduct, label: 'Add item', icon: Icons.add_shopping_cart, child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  child: Column(
                    children: [
          _cart.isEmpty
                ? const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('কার্ট খালি -- "Add item" চাপুন')))
                : Column(children: [for (var i = 0; i < _cart.length; i++) Builder(builder: (context) {
                      final line = _cart[i];
                      return ListTile(
                        title: Text(line.product.name),
                        subtitle: Text('৳${line.product.price.toStringAsFixed(2)} × ${line.qty.toStringAsFixed(0)}'),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.remove),
                              onPressed: () => setState(() {
                                line.qty -= 1;
                                if (line.qty <= 0) _cart.removeAt(i);
                              }),
                            ),
                            Text(line.qty.toStringAsFixed(0)),
                            IconButton(
                              icon: const Icon(Icons.add),
                              onPressed: () => setState(() => line.qty += 1),
                            ),
                            Text('৳${line.lineTotal.toStringAsFixed(2)}'),
                          ],
                        ),
                      );
                    })]),

                      const Divider(height: 1),
                      Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Direct Sell mode'),
                  subtitle: Text(
                    _directSell
                        ? 'Skips stock, store credit, membership & GL -- reconcile later in Direct Sell Reconciliation.'
                        : 'Off: a normal stock-tracked bill.',
                    style: const TextStyle(fontSize: 11),
                  ),
                  value: _directSell,
                  onChanged: (v) {
                    setState(() {
                      _directSell = v;
                      if (v) {
                        _useStoreCredit = false;
                        _appliedMemberId = 0;
                        _appliedMemberPlan = '';
                        _foundMember = null;
                        _openDues = const [];
                        _selectedDueBills.clear();
                        _dueLookupKey = '';
                      } else {
                        _dueLookupKey = '';
                      }
                    });
                    if (!v) _refreshDue();
                  },
                ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _nameCtl,
                        decoration: const InputDecoration(labelText: 'Customer name'),
                        onChanged: (_) => _refreshDue(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _phoneCtl,
                        decoration: const InputDecoration(labelText: 'Phone'),
                        onChanged: (_) {
                          _refreshStoreCredit();
                          _refreshDue();
                        },
                      ),
                    ),
                  ],
                ),
                if (!_directSell && (_dueLoading || _openDues.isNotEmpty))
                  Card(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                          child: Text(
                            'Old due / invoices',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        if (_dueLoading) const LinearProgressIndicator(),
                        for (final row in _openDues)
                          CheckboxListTile(
                            key: ValueKey('checkout-due-${row.billNo}'),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                            dense: true,
                            value: _selectedDueBills.contains(row.billNo),
                            onChanged: (selected) => setState(() {
                              if (selected ?? false) {
                                _selectedDueBills.add(row.billNo);
                              } else {
                                _selectedDueBills.remove(row.billNo);
                              }
                            }),
                            title: Text(row.isOpening ? 'OPENING / UNLINKED DUE' : row.billNo),
                            subtitle: Text(
                              '${row.isOpening ? 'opening' : row.date} • Due ৳${row.liveDue.toStringAsFixed(2)}'
                              '${row.isOpening ? '' : ' • Bill ৳${row.total.toStringAsFixed(2)} • Paid ৳${row.paidAmount.toStringAsFixed(2)}'}',
                            ),
                          ),
                        if (_selectedDueTotal > 0.001)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                            child: Text(
                              'Selected old due: ৳${_selectedDueTotal.toStringAsFixed(2)}',
                              style: const TextStyle(fontWeight: FontWeight.bold),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (!_directSell && _scAvailable > 0.001)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            controlAffinity: ListTileControlAffinity.leading,
                            title: Text('Use store credit (available ৳${_scAvailable.toStringAsFixed(2)})'),
                            value: _useStoreCredit,
                            onChanged: (v) => setState(() {
                              _useStoreCredit = v ?? false;
                              if (_useStoreCredit && _scUseCtl.text.trim().isEmpty) {
                                _scUseCtl.text = _scAvailable.toStringAsFixed(2);
                              }
                            }),
                          ),
                        ),
                        if (_useStoreCredit)
                          SizedBox(
                            width: 110,
                            child: TextField(
                              controller: _scUseCtl,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'Amount'),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (!_directSell && _appliedMemberId == 0)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _enrolMember,
                      icon: const Icon(Icons.card_membership, size: 16),
                      label: const Text('Enrol as member'),
                      style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 28)),
                    ),
                  ),
                if (!_directSell && _appliedMemberId == 0 && _foundMember != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2, bottom: 2),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '⭐ Member found: ${_foundMember!.name} • ${_foundMember!.plan.isEmpty ? 'custom' : _foundMember!.plan} • '
                            '${_foundMember!.pct > 0 ? '${_foundMember!.pct.toStringAsFixed(0)}% off' : '৳${_foundMember!.amount.toStringAsFixed(0)} off'}',
                            style: const TextStyle(color: Color(0xFFB45309), fontWeight: FontWeight.bold, fontSize: 12),
                          ),
                        ),
                        TextButton(onPressed: () => _applyMembership(_foundMember!), child: const Text('Apply')),
                      ],
                    ),
                  ),
                if (!_directSell && _appliedMemberId != 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 2, bottom: 2),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '⭐ Membership applied (${_appliedMemberPlan.isEmpty ? 'custom' : _appliedMemberPlan}) -- discount box pre-filled, edit if needed',
                            style: const TextStyle(color: Color(0xFF047857), fontWeight: FontWeight.bold, fontSize: 12),
                          ),
                        ),
                        TextButton(onPressed: _clearMembership, child: const Text('Remove')),
                      ],
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _discountCtl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Discount'),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _paymentMethod,
                        decoration: InputDecoration(labelText: _splitTender ? 'Payment (1st tender)' : 'Payment'),
                        items: _paymentMethods.map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
                        onChanged: (v) => setState(() => _paymentMethod = v ?? 'Cash'),
                      ),
                    ),
                  ],
                ),
                TextField(
                  controller: _paidCtl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: _splitTender
                        ? '1st tender amount'
                        : 'Paid amount (blank = full current bill ৳${_total.toStringAsFixed(2)})',
                  ),
                ),
                TextField(
                  controller: _tenderCtl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Tendered cash (optional; change = tendered - 1st payment)',
                    hintText: 'Blank uses the 1st payment amount',
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Split payment across two methods'),
                  value: _splitTender,
                  onChanged: (v) => setState(() => _splitTender = v),
                ),
                if (_splitTender)
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: _paymentMethod2,
                          decoration: const InputDecoration(labelText: 'Payment (2nd tender)'),
                          items: _paymentMethods.map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
                          onChanged: (v) => setState(() => _paymentMethod2 = v ?? 'bKash'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _paidCtl2,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: '2nd tender amount'),
                        ),
                      ),
                    ],
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('VAT/TAX সহ (bill total already includes VAT+AIT)'),
                  value: _applyVat,
                  onChanged: (v) => setState(() => _applyVat = v),
                ),
              ],
            ),
          ),
                    ],
                  ),
                ),
              ),
              Material(
                elevation: 6,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    'Subtotal: ৳${_subtotal.toStringAsFixed(2)}   Total: ৳${_total.toStringAsFixed(2)}'
                    '${_selectedDueTotal > 0.001 ? '   Old due selected: ৳${_selectedDueTotal.toStringAsFixed(2)}' : ''}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _busy ? null : _checkout,
                    child: _busy ? const CircularProgressIndicator() : const Text('Checkout / Save Bill'),
                  ),
                ),
                ],
                  ),
                ),
              ),
            ],
          )),
    );
  }
}

class _ProductPickerDialog extends StatefulWidget {
  const _ProductPickerDialog();

  @override
  State<_ProductPickerDialog> createState() => _ProductPickerDialogState();
}

class _ProductPickerDialogState extends State<_ProductPickerDialog> {
  final _repo = ProductRepository();
  List<Product> _results = [];

  @override
  void initState() {
    super.initState();
    _repo.list().then((v) => setState(() => _results = v));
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
                autofocus: true,
                decoration: const InputDecoration(hintText: 'Search product…', prefixIcon: Icon(Icons.search)),
                onChanged: (v) async {
                  final r = await _repo.list(query: v);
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

/// Mirrors kme.py's checkout-screen "+ Add New" membership dialog
/// (`_member_quick_add`, source ~line 8577): name/phone + a plan picker,
/// creates the member and hands back a `MemberInfo` so Billing can apply
/// its discount immediately, same one-step "enrol and apply" flow.
class _MemberQuickAddDialog extends StatefulWidget {
  final MembershipRepository repo;
  final List<MembershipPlan> plans;
  final String initialName;
  final String initialPhone;
  const _MemberQuickAddDialog({required this.repo, required this.plans, required this.initialName, required this.initialPhone});

  @override
  State<_MemberQuickAddDialog> createState() => _MemberQuickAddDialogState();
}

class _MemberQuickAddDialogState extends State<_MemberQuickAddDialog> {
  late final _nameCtl = TextEditingController(text: widget.initialName);
  late final _phoneCtl = TextEditingController(text: widget.initialPhone);
  MembershipPlan? _plan;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.plans.isNotEmpty) _plan = widget.plans.first;
  }

  Future<void> _save() async {
    final name = _nameCtl.text.trim();
    final phone = _phoneCtl.text.trim();
    if (name.isEmpty || phone.isEmpty) {
      setState(() => _error = 'Name and Mobile are required.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final (ok, msg, memberId) = await widget.repo.addMember(
      name: name,
      phone: phone,
      planId: _plan?.id ?? 0,
      validDays: _plan?.validDays ?? 365,
      createdBy: 'mobile',
    );
    if (!mounted) return;
    if (!ok || memberId == 0) {
      setState(() {
        _busy = false;
        _error = msg;
      });
      return;
    }
    Navigator.pop(
      context,
      MemberInfo(
        id: memberId,
        code: '',
        name: name,
        phone: phone,
        plan: _plan?.name ?? '',
        pct: _plan?.discountPct ?? 0,
        amount: _plan?.discountAmount ?? 0,
        endDate: '',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add New Membership'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(controller: _nameCtl, decoration: const InputDecoration(labelText: 'Member Name *')),
          TextField(controller: _phoneCtl, decoration: const InputDecoration(labelText: 'Mobile *')),
          const SizedBox(height: 8),
          DropdownButtonFormField<MembershipPlan>(
            initialValue: _plan,
            decoration: const InputDecoration(labelText: 'Membership Plan *'),
            items: widget.plans
                .map((p) => DropdownMenuItem(value: p, child: Text('${p.name} (${p.discountPct.toStringAsFixed(0)}%)')))
                .toList(),
            onChanged: (v) => setState(() => _plan = v),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, style: const TextStyle(color: Colors.red)),
            ),
        ],
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _busy ? null : _save, child: const Text('Save & Apply')),
      ],
    );
  }
}
