import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/billing/checkout_settlement.dart';
import 'package:kme_pos_mobile/due/due_repository.dart';

DueInvoiceRow invoice(String bill, double due) => DueInvoiceRow(
      id: 1,
      billNo: bill,
      date: '2027-01-01',
      total: 100,
      paidAmount: 0,
      liveDue: due,
    );

DueInvoiceRow opening(double due) => DueInvoiceRow(
      id: 0,
      billNo: 'OPENING',
      date: 'opening',
      total: 0,
      paidAmount: 0,
      liveDue: due,
      isOpening: true,
    );

void main() {
  test('current bill, old invoices, opening, advance and change stay separate', () {
    final result = CheckoutSettlement.calculate(
      total: 100,
      customerName: 'Client',
      customerPhone: '01900000000',
      paidAmount: 200,
      paymentMethod: 'Cash',
      storeCreditRequested: 0,
      storeCreditAvailable: 0,
      openDueRows: [invoice('OLD-1', 40), invoice('OLD-2', 30), opening(20)],
      selectedDues: [
        const DueAllocationRequest('OLD-1', 40),
        const DueAllocationRequest('OLD-2', 30),
        const DueAllocationRequest('OPENING', 20),
      ],
      directSell: false,
      tenderedAmount: 220,
    );
    expect(result.salePaid, 100);
    expect(result.due, 0);
    expect(result.appliedDue, 90);
    expect(result.overpayLeftover, 10);
    expect(result.change, 20);
    expect(result.tendered, 220);
    expect(result.allocations.map((a) => a.billNo), ['OLD-1', 'OLD-2', 'OPENING']);
    expect(result.allocations.map((a) => a.amount), [40, 30, 20]);
  });

  test('old due is not taken before the current bill is covered', () {
    final result = CheckoutSettlement.calculate(
      total: 100,
      customerName: 'Client',
      customerPhone: '01900000000',
      paidAmount: 50,
      paymentMethod: 'Cash',
      storeCreditRequested: 0,
      storeCreditAvailable: 0,
      openDueRows: [invoice('OLD-1', 40)],
      selectedDues: [const DueAllocationRequest('OLD-1', 40)],
      directSell: false,
    );
    expect(result.salePaid, 50);
    expect(result.due, 50);
    expect(result.appliedDue, 0);
    expect(result.allocations, isEmpty);
  });

  test('split tender assigns old due and excess to the correct methods', () {
    final result = CheckoutSettlement.calculate(
      total: 100,
      customerName: 'Client',
      customerPhone: '01900000000',
      paidAmount: 80,
      paymentMethod: 'Cash',
      paidAmount2: 70,
      paymentMethod2: 'bKash',
      storeCreditRequested: 0,
      storeCreditAvailable: 0,
      openDueRows: [invoice('OLD-1', 40)],
      selectedDues: [const DueAllocationRequest('OLD-1', 40)],
      directSell: false,
    );
    expect(result.appliedDue, 40);
    expect(result.due1, 40);
    expect(result.due2, 0);
    expect(result.bill1, 40);
    expect(result.bill2, 60);
    expect(result.salePaid, 100);
    expect(result.overpayLeftover, 10);
    expect(result.duePaymentMethod, 'Cash');
  });

  test('store credit is part of the current bill, not old-due cash', () {
    final result = CheckoutSettlement.calculate(
      total: 100,
      customerName: 'Client',
      customerPhone: '01900000000',
      paidAmount: 130,
      paymentMethod: 'Cash',
      storeCreditRequested: 20,
      storeCreditAvailable: 20,
      openDueRows: [invoice('OLD-1', 40)],
      selectedDues: [const DueAllocationRequest('OLD-1', 40)],
      directSell: false,
    );
    expect(result.storeCreditUsed, 20);
    expect(result.appliedDue, 40);
    expect(result.salePaid, 100);
    expect(result.bill1, 80);
    expect(result.overpayLeftover, 10);
  });

  test('Direct Sell overpayment is change, not an advance credit', () {
    final result = CheckoutSettlement.calculate(
      total: 100,
      customerName: 'Direct Sell Client',
      customerPhone: '01900000000',
      paidAmount: 150,
      paymentMethod: 'Cash',
      storeCreditRequested: 0,
      storeCreditAvailable: 0,
      openDueRows: const [],
      selectedDues: const [],
      directSell: true,
      tenderedAmount: 150,
    );
    expect(result.amount1, 100);
    expect(result.salePaid, 100);
    expect(result.overpayLeftover, 0);
    expect(result.tendered, 150);
    expect(result.change, 50);
    expect(
      () => CheckoutSettlement.calculate(
        total: 100,
        customerName: 'Direct Sell Client',
        customerPhone: '01900000000',
        paidAmount: 100,
        paymentMethod: 'Cash',
        storeCreditRequested: 1,
        storeCreditAvailable: 10,
        openDueRows: const [],
        selectedDues: const [],
        directSell: true,
      ),
      throwsArgumentError,
    );
  });

  test('overpayment without a phone cannot create unusable store credit', () {
    expect(
      () => CheckoutSettlement.calculate(
        total: 100,
        customerName: 'Named Customer Without Phone',
        customerPhone: '',
        paidAmount: 130,
        paymentMethod: 'Cash',
        storeCreditRequested: 0,
        storeCreditAvailable: 0,
        openDueRows: const [],
        selectedDues: const [],
        directSell: false,
      ),
      throwsArgumentError,
    );
  });

  test('optional UI cap reproduces desktop tender limiting', () {
    final result = CheckoutSettlement.calculate(
      total: 100,
      customerName: 'Client',
      customerPhone: '01900000000',
      paidAmount: 150,
      paymentMethod: 'Cash',
      storeCreditRequested: 0,
      storeCreditAvailable: 0,
      openDueRows: [invoice('OLD-1', 40)],
      selectedDues: [const DueAllocationRequest('OLD-1', 40)],
      directSell: false,
      capTenders: true,
    );
    expect(result.amount1, 140);
    expect(result.appliedDue, 40);
    expect(result.overpayLeftover, 0);
    expect(result.salePaid, 100);
  });

  test('invalid selections and insufficient cash are refused', () {
    expect(
      () => CheckoutSettlement.calculate(
        total: 100,
        customerName: 'Client',
        customerPhone: '01900000000',
        paidAmount: 100,
        paymentMethod: 'Cash',
        storeCreditRequested: 0,
        storeCreditAvailable: 0,
        openDueRows: [invoice('OLD-1', 40)],
        selectedDues: [const DueAllocationRequest('MISSING', 40)],
        directSell: false,
      ),
      throwsArgumentError,
    );
    expect(
      () => CheckoutSettlement.calculate(
        total: 100,
        customerName: 'Client',
        customerPhone: '01900000000',
        paidAmount: 100,
        paymentMethod: 'Cash',
        storeCreditRequested: 0,
        storeCreditAvailable: 0,
        openDueRows: const [],
        selectedDues: const [],
        directSell: false,
        tenderedAmount: 99,
      ),
      throwsArgumentError,
    );
  });
}
