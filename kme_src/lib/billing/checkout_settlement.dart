import '../accounts/accounts_repository.dart';
import '../due/due_repository.dart';

double _round2(double value) => double.parse(value.toStringAsFixed(2));
double _max0(double value) => value < 0 ? 0 : value;
double _min(double a, double b) => a < b ? a : b;

String _amountText(double value) {
  final fixed = _round2(value).toStringAsFixed(2);
  final parts = fixed.split('.');
  final whole = parts[0];
  final groups = <String>[];
  for (var end = whole.length; end > 0; end -= 3) {
    groups.insert(0, whole.substring(end > 3 ? end - 3 : 0, end));
  }
  return '${groups.join(',')}.${parts[1]}';
}

/// The money split performed by desktop checkout._calc/finalize_sale.
///
/// `selectedDues[].amount` is a per-invoice cap. Passing the row's full
/// `liveDue` reproduces the desktop's checkbox selection exactly. The current
/// bill is covered first; only the remaining tender can settle old dues.
class CheckoutSettlement {
  final double amount1;
  final double amount2;
  final double cashPaid;
  final double storeCreditUsed;
  final double selectedDueTotal;
  final double appliedDue;
  final double overpayLeftover;
  final double salePaid;
  final double due;
  final double due1;
  final double due2;
  final double bill1;
  final double bill2;
  final double tendered;
  final double change;
  final String salePaymentMethod;
  final String duePaymentMethod;
  final List<DueAllocationRequest> allocations;

  const CheckoutSettlement({
    required this.amount1,
    required this.amount2,
    required this.cashPaid,
    required this.storeCreditUsed,
    required this.selectedDueTotal,
    required this.appliedDue,
    required this.overpayLeftover,
    required this.salePaid,
    required this.due,
    required this.due1,
    required this.due2,
    required this.bill1,
    required this.bill2,
    required this.tendered,
    required this.change,
    required this.salePaymentMethod,
    required this.duePaymentMethod,
    required this.allocations,
  });

  factory CheckoutSettlement.calculate({
    required double total,
    required String customerName,
    required String customerPhone,
    required double paidAmount,
    required String paymentMethod,
    double? paidAmount2,
    String? paymentMethod2,
    required double storeCreditRequested,
    required double storeCreditAvailable,
    required List<DueInvoiceRow> openDueRows,
    required List<DueAllocationRequest> selectedDues,
    required bool directSell,
    double? tenderedAmount,
    bool capTenders = false,
  }) {
    final values = <double>[
      total,
      paidAmount,
      paidAmount2 ?? 0,
      storeCreditRequested,
      storeCreditAvailable,
      tenderedAmount ?? 0,
    ];
    if (values.any((v) => !v.isFinite) || total < 0 || paidAmount < 0 || (paidAmount2 ?? 0) < 0 || storeCreditRequested < 0 || (tenderedAmount ?? 0) < 0) {
      throw ArgumentError('Checkout amounts must be finite, non-negative numbers.');
    }
    if (directSell && selectedDues.isNotEmpty) {
      throw ArgumentError('Old-due settlement is not available on Direct Sell bills.');
    }
    if (directSell && storeCreditRequested > 0.001) {
      throw ArgumentError('Store Credit cannot be used on Direct Sell bills.');
    }

    final name = customerName.trim().isEmpty ? 'Walking Customer' : customerName.trim();
    final phone = customerPhone.trim();
    final scUse = directSell
        ? 0.0
        : _round2(_min(_min(storeCreditRequested, storeCreditAvailable), total));
    final hasSecond = paymentMethod2 != null &&
        paymentMethod2 != 'None' &&
        (paidAmount2 ?? 0) > 0.001;

    final caps = <String, double>{};
    for (final request in selectedDues) {
      if (request.billNo.trim().isEmpty || !request.amount.isFinite || request.amount <= 0) {
        throw ArgumentError('Invalid old-due allocation.');
      }
      if (caps.containsKey(request.billNo)) {
        throw ArgumentError('Duplicate old-due allocation for ${request.billNo}.');
      }
      DueInvoiceRow? selectedRow;
      for (final row in openDueRows) {
        if (row.billNo == request.billNo) {
          selectedRow = row;
          break;
        }
      }
      final row = selectedRow;
      if (row == null) throw ArgumentError('Selected due ${request.billNo} is no longer open.');
      final cap = _round2(_min(request.amount, row.liveDue));
      if (cap <= 0.001) throw ArgumentError('Selected due ${request.billNo} has no live balance.');
      caps[request.billNo] = cap;
    }
    final selectedInvoiceTotal = _round2(openDueRows
        .where((r) => !r.isOpening && caps.containsKey(r.billNo))
        .fold<double>(0, (sum, r) => sum + caps[r.billNo]!));
    final selectedOpeningTotal = _round2(openDueRows
        .where((r) => r.isOpening && caps.containsKey(r.billNo))
        .fold<double>(0, (sum, r) => sum + caps[r.billNo]!));
    final selectedDueTotal = _round2(selectedInvoiceTotal + selectedOpeningTotal);

    // Normal checkout accepts raw amounts so excess can become advance credit.
    // The desktop UI can request its _calc cap (Amount 2 first, then Amount 1)
    // when it wants to enforce the on-screen payable limit instead. Direct Sell
    // always uses that cap because its excess is change, not store credit.
    final remCap = _max0(total - scUse) + selectedDueTotal;
    final rawAmount2 = hasSecond ? paidAmount2! : 0.0;
    // Direct Sell has no old-due settlement or advance-credit track. Its
    // desktop _calc caps both tender boxes at the current bill, leaving any
    // physical cash above that amount as change. Normal checkout retains the
    // APK's explicit raw-overpayment advance path unless capTenders is requested.
    final cap = capTenders || directSell;
    final amount2 = cap ? _round2(_min(rawAmount2, remCap)) : _round2(rawAmount2);
    final amount1 = cap
        ? _round2(_min(paidAmount, _max0(remCap - amount2)))
        : _round2(paidAmount);
    final cashPaid = _round2(amount1 + amount2);
    final paidTotal = _round2(cashPaid + scUse);
    final appliedDue = directSell || selectedDueTotal <= 0.001
        ? 0.0
        : _round2(_min(_max0(paidTotal - total), selectedDueTotal));
    final overpayLeftover = directSell
        ? 0.0
        : _round2(_max0(paidTotal - total - appliedDue));
    final salePaid = _round2(paidTotal - appliedDue - overpayLeftover);
    final currentBillDue = _max0(total - paidTotal);
    final openingApplied = _max0(appliedDue - selectedInvoiceTotal);
    final openingCarry = _round2(_max0(selectedOpeningTotal - openingApplied));
    final due = _round2(currentBillDue + openingCarry);

    final due1 = _round2(_min(appliedDue, amount1));
    final due2 = _round2(_max0(appliedDue - due1));
    final bill2 = _round2(_max0(amount2 - due2 - overpayLeftover));
    final leftoverAfterSecond = _max0(overpayLeftover - _max0(amount2 - due2));
    final bill1 = _round2(_max0(amount1 - due1 - leftoverAfterSecond));

    final tendered = _round2(tenderedAmount ?? amount1);
    if (normalizeChannel(paymentMethod) == 'Cash' && amount1 > 0.001 && tendered + 0.001 < amount1) {
      throw ArgumentError('Tendered cash is less than the first payment amount.');
    }
    final change = normalizeChannel(paymentMethod) == 'Cash' && amount1 > 0.001
        ? _round2(_max0(tendered - amount1))
        : 0.0;

    if (overpayLeftover > 0.001 && phone.isEmpty) {
      // Store credit is looked up and redeemed by phone only. A named
      // customer without a phone would otherwise create an Open credit
      // that can never be used on a later bill.
      throw ArgumentError('Extra amount entered but no mobile number selected -- pick a client with a phone or use the exact amount.');
    }
    if (due > 0.001 && (name == 'Walking Customer' || phone.isEmpty)) {
      throw ArgumentError('Customer name and mobile number are required for a due sale.');
    }

    final method1 = paymentMethod.trim().isEmpty ? 'Cash' : paymentMethod.trim();
    final method2 = paymentMethod2?.trim() ?? '';
    final initialParts = <String>[
      if (amount1 > 0.001 || (amount2 <= 0.001 && scUse <= 0.001))
        (amount2 > 0.001 || scUse > 0.001)
            ? '$method1 (${_amountText(amount1)})'
            : method1,
      if (hasSecond && amount2 > 0.001) '$method2 (${_amountText(amount2)})',
      if (scUse > 0.001) 'StoreCredit (${_amountText(scUse)})',
    ];
    var salePaymentMethod = initialParts.isEmpty ? method1 : initialParts.join(' + ');
    if (appliedDue > 0.001) {
      final billParts = <(String, double)>[
        if (method1 != 'None' && bill1 > 0.001) (method1, bill1),
        if (method2 != 'None' && bill2 > 0.001) (method2, bill2),
      ];
      if (billParts.length + (scUse > 0.001 ? 1 : 0) > 1 || scUse > 0.001) {
        salePaymentMethod = [
          for (final part in billParts) '${part.$1} (${_amountText(part.$2)})',
          if (scUse > 0.001) 'StoreCredit (${_amountText(scUse)})',
        ].join(' + ');
      } else if (billParts.isNotEmpty) {
        salePaymentMethod = billParts.first.$1;
      }
    }
    final dueParts = <(String, double)>[
      if (method1 != 'None' && due1 > 0.001) (method1, due1),
      if (method2 != 'None' && due2 > 0.001) (method2, due2),
    ];
    final duePaymentMethod = dueParts.length > 1
        ? dueParts.map((p) => '${p.$1} (${_amountText(p.$2)})').join(' + ')
        : (dueParts.isEmpty ? method1 : dueParts.first.$1);

    final allocations = <DueAllocationRequest>[];
    var remaining = appliedDue;
    for (final row in openDueRows) {
      if (remaining <= 0.001) break;
      final cap = caps[row.billNo];
      if (cap == null) continue;
      final take = _round2(_min(remaining, cap));
      if (take <= 0.001) continue;
      allocations.add(DueAllocationRequest(row.billNo, take));
      remaining = _round2(remaining - take);
    }
    if (remaining > 0.01) {
      throw StateError('Due allocation does not reconcile; no sale was saved.');
    }

    return CheckoutSettlement(
      amount1: amount1,
      amount2: amount2,
      cashPaid: cashPaid,
      storeCreditUsed: scUse,
      selectedDueTotal: selectedDueTotal,
      appliedDue: appliedDue,
      overpayLeftover: overpayLeftover,
      salePaid: salePaid,
      due: due,
      due1: due1,
      due2: due2,
      bill1: bill1,
      bill2: bill2,
      tendered: tendered,
      change: change,
      salePaymentMethod: salePaymentMethod,
      duePaymentMethod: duePaymentMethod,
      allocations: allocations,
    );
  }
}
