import 'dart:convert';

import '../accounts/accounts_repository.dart';
import '../common/ledger.dart';
import '../common/date_range.dart';
import '../common/party_due.dart';
import 'package:sqflite/sqflite.dart';

import '../accounting/gl_repository.dart';
import '../db/database_helper.dart';
import '../vat/vat_profile_repository.dart';

class DuePartyRow {
  final String partyKey;
  final String partyName;
  final String partyPhone;
  final double liveDue;
  const DuePartyRow(this.partyKey, this.partyName, this.partyPhone, this.liveDue);
}

/// A checkout request to apply money to one old invoice, or to OPENING for
/// the customer's unlinked opening balance.
class DueAllocationRequest {
  final String billNo;
  final double amount;
  const DueAllocationRequest(this.billNo, this.amount);
}

class DueInvoiceRow {
  final int id;
  final String billNo;
  final String date;
  final double total;
  final double paidAmount;
  final double liveDue;
  final bool isOpening;
  const DueInvoiceRow({
    required this.id,
    required this.billNo,
    required this.date,
    required this.total,
    required this.paidAmount,
    required this.liveDue,
    this.isOpening = false,
  });
}

/// Reads live due balances straight from `party_due_rollup` -- the
/// table kme.py itself treats as the source of truth for "how much does
/// this customer owe right now" (see kme_live_due_balance() on
/// desktop), which the Phase A triggers (trg_party_due_sales_ins/upd/del,
/// trg_party_due_cdc_*, trg_party_due_ret_*) already keep in sync on
/// every sale / collection / return -- so Phase B doesn't need its own
/// due-tracking logic, just read what the triggers already maintained.
///
/// SCOPE NOTE: opening-balance carry-forward (party_opening_balances,
/// kme_opening_remaining() on desktop) is not folded in here yet -- a
/// brand-new phone install has no opening balances to carry, and this
/// is called out so it isn't mistaken for an oversight once a real
/// migration/import feature exists.
class DueRepository {
  final GlRepository gl;
  final VatProfileRepository vatProfiles;

  DueRepository({GlRepository? gl, VatProfileRepository? vatProfiles})
      : gl = gl ?? GlRepository(),
        vatProfiles = vatProfiles ?? VatProfileRepository();

  Future<Database> get _db async => DatabaseHelper.instance.database;

  Future<List<DuePartyRow>> listWithDue({String? from, String? to, String q = ''}) async {
    final db = await _db;
    final extra = <String>[];
    final xa = <Object?>[];
    if ((from ?? '').isNotEmpty || (to ?? '').isNotEmpty) {
      final sw = <String>[], sa = <Object?>[];
      addDateRange(sw, sa, 'date', from, to);
      final cond = sw.join(' AND ');
      extra.add('(party_phone IN (SELECT customer_phone FROM sales WHERE $cond) OR party_phone IN (SELECT customer_phone FROM customer_due_collections WHERE $cond))');
      xa..addAll(sa)..addAll(sa);
    }
    if (q.trim().isNotEmpty) {
      extra.add('(party_name LIKE ? OR party_phone LIKE ?)');
      xa.addAll(['%${q.trim()}%', '%${q.trim()}%']);
    }
    final rows = await db.rawQuery('''
      SELECT party_key, party_name, party_phone,
             (invoice_due - collected_amt - due_discount - return_due_adj) AS live_due
      FROM party_due_rollup
      WHERE (invoice_due - collected_amt - due_discount - return_due_adj) > 0.5
      ${extra.isEmpty ? '' : 'AND ' + extra.join(' AND ')}
      ORDER BY live_due DESC
    ''', xa);
    return rows
        .map((r) => DuePartyRow(
              r['party_key'] as String,
              (r['party_name'] as String?) ?? '',
              (r['party_phone'] as String?) ?? '',
              (r['live_due'] as num).toDouble(),
            ))
        .toList();
  }

  /// Invoice-level open dues used by checkout and the Due Manager. Allocations
  /// are read from allocated_json rather than subtracting every collection
  /// from every invoice; unallocated collections remain party-level receipts.
  Future<List<DueInvoiceRow>> openInvoices({String phone = '', String name = ''}) async {
    return openInvoicesWithExecutor(await _db, phone: phone, name: name);
  }

  Future<List<DueInvoiceRow>> openInvoicesWithExecutor(
    DatabaseExecutor db, {
    String phone = '',
    String name = '',
  }) async {
    final normalizedPhone = kmeNormalizePhone(phone);
    final nameKey = name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
    if (normalizedPhone.isEmpty && (nameKey.isEmpty || nameKey == 'walking customer')) return const [];

    bool matches(String rawPhone, String rawName) {
      final candidatePhone = kmeNormalizePhone(rawPhone);
      final candidateName = rawName.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
      if (normalizedPhone.isNotEmpty) {
        if (candidatePhone == normalizedPhone) return true;
        return candidatePhone.isEmpty && nameKey.isNotEmpty && nameKey != 'walking customer' && candidateName == nameKey;
      }
      return nameKey.isNotEmpty && nameKey != 'walking customer' && candidateName == nameKey;
    }

    final sales = await db.rawQuery(
      "SELECT id,date,bill_no,total,paid_amount,due_amount,customer_phone,customer_name FROM sales "
      "WHERE COALESCE(sale_mode,'STOCK_SELL')='STOCK_SELL' AND COALESCE(status,'Completed')!='Cancelled' "
      'AND COALESCE(due_amount,0)>0.001 ORDER BY date,id',
    );
    final candidates = <Map<String, Object?>>[
      for (final row in sales)
        if (matches('${row['customer_phone'] ?? ''}', '${row['customer_name'] ?? ''}')) row,
    ];
    final billNumbers = candidates.map((r) => '${r['bill_no'] ?? ''}').toSet();
    final allocated = <String, double>{};
    final collections = await db.rawQuery(
      'SELECT customer_phone,customer_name,allocated_json FROM customer_due_collections',
    );
    for (final row in collections) {
      if (!matches('${row['customer_phone'] ?? ''}', '${row['customer_name'] ?? ''}')) continue;
      final raw = '${row['allocated_json'] ?? ''}'.trim();
      if (raw.isEmpty) continue;
      try {
        for (final item in jsonDecode(raw) as List) {
          if (item is! Map) continue;
          final bill = '${item['bill_no'] ?? ''}';
          if (billNumbers.contains(bill)) {
            allocated[bill] = (allocated[bill] ?? 0) + (item['applied'] is num ? (item['applied'] as num).toDouble() : 0.0);
          }
        }
      } catch (_) {
        // Ignore a malformed legacy allocation, as the desktop does.
      }
    }
    final returned = <String, double>{};
    final returns = await db.rawQuery('SELECT original_bill_no,adjust_due_amount FROM sales_returns');
    for (final row in returns) {
      final bill = '${row['original_bill_no'] ?? ''}';
      if (billNumbers.contains(bill)) {
        returned[bill] = (returned[bill] ?? 0) + ((row['adjust_due_amount'] as num?)?.toDouble() ?? 0);
      }
    }

    final result = <DueInvoiceRow>[];
    var invoiceOpenTotal = 0.0;
    for (final row in candidates) {
      final bill = '${row['bill_no'] ?? ''}';
      final live = ((row['due_amount'] as num?)?.toDouble() ?? 0)
          - (allocated[bill] ?? 0)
          - (returned[bill] ?? 0);
      if (live <= 0.001) continue;
      final rounded = double.parse(live.toStringAsFixed(2));
      invoiceOpenTotal += live;
      result.add(DueInvoiceRow(
        id: row['id'] as int,
        billNo: bill,
        date: '${row['date'] ?? ''}',
        total: (row['total'] as num?)?.toDouble() ?? 0,
        paidAmount: ((row['paid_amount'] as num?)?.toDouble() ?? 0) + (allocated[bill] ?? 0),
        liveDue: rounded,
      ));
    }

    // The desktop exposes any client-level balance not represented by an
    // invoice as a final OPENING / UNLINKED DUE selection.
    final clients = await db.query('clients', columns: ['name', 'phone', 'due_amount']);
    var clientDue = 0.0;
    for (final row in clients) {
      if (matches('${row['phone'] ?? ''}', '${row['name'] ?? ''}')) {
        clientDue += (row['due_amount'] as num?)?.toDouble() ?? 0;
      }
    }
    final opening = clientDue - invoiceOpenTotal;
    if (opening > 0.001) {
      result.add(DueInvoiceRow(
        id: 0,
        billNo: 'OPENING',
        date: 'opening',
        total: 0,
        paidAmount: 0,
        liveDue: double.parse(opening.toStringAsFixed(2)),
        isOpening: true,
      ));
    }
    return result;
  }

  /// Posts the desktop kme_post_due_gl journal for an already-created
  /// collection. Split tenders are parsed into their individual channels;
  /// any paid remainder that the free-text method cannot explain is treated
  /// as advance/store credit (1220), exactly as on desktop. The returned
  /// result must be checked by the caller so a rejected journal cannot be
  /// mistaken for a successful posting.
  Future<GlPostResult> postDueGlWithExecutor(
    DatabaseExecutor txn, {
    required String receiptNo,
    required String date,
    required String customerName,
    required double amountPaid,
    required String paymentMethod,
    required double dueDiscount,
    String createdBy = 'mobile',
    GlRepository? glRepository,
  }) {
    final paid = double.parse(amountPaid.toStringAsFixed(2));
    final discount = double.parse(dueDiscount.toStringAsFixed(2));
    final split = parseSplit(paymentMethod, paid);
    final lines = <GlLineInput>[];
    var parsedTotal = 0.0;
    for (final entry in split.entries) {
      final value = double.parse(entry.value.toStringAsFixed(2));
      if (value <= 0) continue;
      // Keep every positive parsed component in the residual calculation;
      // GlRepository applies the desktop's near-zero line cleanup later.
      parsedTotal = double.parse((parsedTotal + value).toStringAsFixed(2));
      lines.add(GlLineInput(
        accountCode: GlRepository.payAcct(entry.key),
        debit: value,
        memo: 'Due collected - ${entry.key}',
      ));
    }
    final residual = double.parse((paid - parsedTotal).toStringAsFixed(2));
    if (residual > 0.004) {
      lines.add(GlLineInput(
        accountCode: '1220',
        debit: residual,
        memo: 'Advance / store credit applied',
      ));
    }
    if (discount > 0.004) {
      lines.add(GlLineInput(
        accountCode: '5210',
        debit: discount,
        memo: 'Due settlement discount',
      ));
    }
    lines.add(GlLineInput(
      accountCode: '1210',
      credit: double.parse((paid + discount).toStringAsFixed(2)),
      memo: 'Customer due cleared',
    ));
    return (glRepository ?? gl).postWithExecutor(
      txn,
      jdate: date.substring(0, 10),
      period: date.substring(0, 7),
      srcType: 'DUE',
      srcNo: receiptNo,
      description: 'Due receipt $receiptNo - $customerName',
      lines: lines,
      createdBy: createdBy,
      note: 'collected ${paid.toStringAsFixed(2)} + waived ${discount.toStringAsFixed(2)}',
    );
  }

  /// Records a due collection -- inserts into customer_due_collections,
  /// the SAME table/flow the desktop Due Manager uses, so the Phase A
  /// trg_party_due_cdc_ins trigger updates party_due_rollup.collected_amt
  /// automatically; nothing else needs to touch the rollup directly.
  ///
  /// GL posting (added in the parity-audit pass): exact port of
  /// kme_post_due_gl (source ~line 11214) -- Dr the cash/bank control
  /// account for the payment method (kme_pay_acct), Dr 5210 (Discount
  /// Allowed) if a due_discount was waived, Cr 1210 (Accounts
  /// Receivable) for paid+discount. Runs inside the SAME transaction as
  /// the collection insert, same "never post half of it" guarantee as
  /// SaleRepository/GrnRepository, gated by the VAT profile's
  /// auto_post_gl flag just like the other two sources.
  Future<void> collect({
    required String customerName,
    required String customerPhone,
    required double amount,
    required String paymentMethod,
    String notes = '',
    double dueDiscount = 0,
    String createdBy = 'mobile',
  }) async {
    final db = await _db;
    final now = DateTime.now();
    final dateStr =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    final receiptNo = 'DUE-RCT-${now.millisecondsSinceEpoch}-${now.microsecondsSinceEpoch % 1000000}';
    final paid = double.parse(amount.toStringAsFixed(2));
    final disc = double.parse(dueDiscount.toStringAsFixed(2));
    final phone = kmeNormalizePhone(customerPhone);
    final name = customerName.trim();
    if (!amount.isFinite || !dueDiscount.isFinite || amount < 0 || dueDiscount < 0 || paid + disc <= 0) {
      throw ArgumentError('Valid non-negative amount and discount required');
    }
    if (phone.isEmpty && name.isEmpty) {
      throw ArgumentError('Customer name or phone is required');
    }
    final autoPostGl = (await vatProfiles.load()).autoPostGl;

    await db.transaction((txn) async {
      final openRows = await openInvoicesWithExecutor(txn, phone: phone, name: name);
      // Due Manager applies opening/unlinked due first, then invoices in
      // chronological order. Checkout uses the opposite display order but
      // allocates invoices before OPENING, as the desktop does there.
      final allocationRows = [
        ...openRows.where((r) => r.isOpening),
        ...openRows.where((r) => !r.isOpening),
      ];
      final live = allocationRows.fold<double>(0, (sum, r) => sum + r.liveDue);
      if (paid + disc > live + 0.01) {
        throw ArgumentError('Collection and discount exceed current due (${live.toStringAsFixed(2)})');
      }
      var remaining = double.parse((paid + disc).toStringAsFixed(2));
      final allocations = <DueAllocationRequest>[];
      for (final row in allocationRows) {
        if (remaining <= 0.001) break;
        final take = remaining < row.liveDue ? remaining : row.liveDue;
        if (take <= 0.001) continue;
        final rounded = double.parse(take.toStringAsFixed(2));
        allocations.add(DueAllocationRequest(row.billNo, rounded));
        remaining = double.parse((remaining - rounded).toStringAsFixed(2));
      }
      if (remaining > 0.01) {
        throw StateError('Due allocation does not reconcile; no collection saved');
      }

      await txn.insert('customer_due_collections', {
        'receipt_no': receiptNo,
        'date': dateStr,
        'customer_name': name,
        'customer_phone': phone,
        'amount_paid': paid,
        'payment_method': paymentMethod,
        'notes': notes,
        'due_discount': disc,
        'allocated_json': jsonEncode(allocations
            .map((a) => {'bill_no': a.billNo, 'applied': a.amount})
            .toList()),
        'created_by': createdBy,
      });

      final newLive = await kmeSyncClientDue(txn, phone: phone, name: name);
      await logLedger(
        txn,
        entryType: 'DUE_COLLECTION',
        refNo: receiptNo,
        partyType: 'customer',
        partyName: name,
        partyPhone: phone,
        credit: paid,
        dueDelta: -(paid + disc),
        dueDiscount: disc,
        method: paymentMethod,
        note: notes.isEmpty ? 'Due Collection' : notes,
        createdBy: createdBy,
        balanceAfter: newLive,
        meta: {
          'allocated_invoices': allocations
              .map((a) => {'bill_no': a.billNo, 'applied': a.amount})
              .toList(),
        },
      );

      if (autoPostGl) {
        final glResult = await postDueGlWithExecutor(
          txn,
          receiptNo: receiptNo,
          date: dateStr,
          customerName: name,
          amountPaid: paid,
          paymentMethod: paymentMethod,
          dueDiscount: disc,
          createdBy: createdBy,
        );
        if (!glResult.ok) {
          // A receipt without its journal is not a successful mobile
          // collection. Throwing here rolls back the receipt, ledger entry,
          // rollup changes, and any partial journal together.
          throw StateError('Due GL posting failed; collection rolled back: ${glResult.message}');
        }
      }
    });
  }
}
