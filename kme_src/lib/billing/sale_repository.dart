import 'dart:convert';

import '../common/ledger.dart';
import '../common/party_due.dart';
import 'checkout_settlement.dart';
import '../purchase/grn_repository.dart';
import 'package:sqflite/sqflite.dart';

import '../accounting/gl_repository.dart';
import '../db/database_helper.dart';
import '../due/due_repository.dart';
import '../inventory/product_repository.dart';
import '../membership/membership_repository.dart';
import '../vat/vat_profile_repository.dart';
import 'store_credit_repository.dart';

class CartLine {
  final Product product;
  double qty;
  /// Serial numbers picked/scanned for this line (empty = sold without serials).
  final List<String> serials = [];
  CartLine(this.product, this.qty);

  double get lineTotal => product.price * qty;
}

class SaleResult {
  final String billNo;
  final double total;
  final double paid;
  final double due;
  final double vatAmount;
  final double aitAmount;
  final double storeCreditUsed;
  final double advanceCreated;
  final double dueSettled;
  final String dueReceiptNo;
  final double tendered;
  final double change;
  const SaleResult(
    this.billNo,
    this.total,
    this.paid,
    this.due, {
    this.vatAmount = 0,
    this.aitAmount = 0,
    this.storeCreditUsed = 0,
    this.advanceCreated = 0,
    this.dueSettled = 0,
    this.dueReceiptNo = '',
    this.tendered = 0,
    this.change = 0,
  });
}

/// Saves a sale using the SAME bill numbering scheme as kme.py's
/// generate_bill(): `INV-{YYYYMMDD}-{seq:04d}` with the per-day counter
/// kept in the `meta` table under key `seq:sale:{YYYYMMDD}` -- the exact
/// key format the desktop app uses, so bill numbers stay globally
/// consistent if this phone's data is ever merged with a desktop DB.
///
/// Stock is drawn via FIFO batch allocation (`kme_fifo_allocate` ported
/// in ProductRepository): each cart line may split across more than one
/// `sales_details` row if it spans more than one batch, each carrying
/// that batch's own real purchase cost as `cost_price` (accurate COGS)
/// and `batch_id`/`expiry_date` for traceability -- exactly as kme.py's
/// own generate_bill() records per-batch sale lines.
///
/// VAT/AIT: every bill is run through the shop's standing VAT election
/// (`VatProfileRepository` -- ported from kme.py's `kme_vat_profile()`),
/// exactly mirroring finalize_sale's tax hook (source ~line 9349-9377):
/// the bill total is treated as VAT-INCLUSIVE (NBR Rule 40(1)(g)), so
/// `vat_base = total/(1+rate/100)` and `vat_amount = total - vat_base`
/// (never `total * rate/100`), and AIT is charged on that pre-tax base
/// when the profile has it enabled. `applyVat: false` reproduces the
/// desktop's checkout-time "VAT/TAX ছাড়া" (without) toggle for a single
/// bill (mode becomes EXEMPT, no VAT or AIT charged, same as kme.py's
/// `KME_VAT_WITHOUT` branch).
///
/// Split-tender: `paymentMethod`/`paidAmount` is the bill's first (or
/// only) tender; an optional second tender (`paymentMethod2`/
/// `paidAmount2`) covers paying one bill across two methods (e.g. part
/// Cash, part bKash) -- ported from generate_bill's `m1`/`p1`/`m2`/`p2`
/// (source ~line 9061-9073): `sales.payment_method` is written as the
/// SAME human-readable composite kme.py builds, `"Cash (৳600.00) +
/// bKash (৳475.00)"`, and `paid_amount` is the sum of both tenders --
/// kme.py itself only ever records ONE ledger credit line for the
/// combined total (`kme_log_ledger('SALE', ..., method=pmethod, ...)`,
/// source ~line 9325), it does not split the ledger per tender either,
/// so this matches the real behavior exactly, not a simplification of it.
///
/// GL auto-posting: when the VAT profile's `auto_post_gl` is on (the
/// default), every sale posts its own balanced journal in the SAME
/// transaction -- payment/due debits, 4110 revenue credit (net of VAT),
/// 2110 VAT credit, and 5110/1310 COGS/inventory-relief lines from the
/// real FIFO cost just allocated above -- exact account mapping as
/// kme.py's `kme_post_sale_gl` (source ~line 11023). A GL failure (should
/// only happen if the chart of accounts itself is corrupted) does NOT
/// roll back the sale -- `sales_details`/stock/VAT stay the source of
/// truth either way, with `gl_posted` simply left at 0.
///
/// Store credit: `storeCreditRequested` redeems against this customer's
/// Open balance by phone (`StoreCreditRepository`, FIFO by `id ASC`),
/// clamped to `min(requested, available, total)` -- ports finalize_sale's
/// `sc_use` clamp (source ~line 8838). Any overpayment left over once
/// tenders + redeemed credit exceed the bill total is turned into a NEW
/// `ADV-{billNo}` Open credit (`createAdvance`) rather than discarded as
/// unbooked "change" -- ports the `_leftover` branch (source
/// ~line 9253-9290). For a Walking Customer with no phone, an overpayment
/// has nowhere to go, so (matching kme.py exactly) checkout() throws
/// instead of silently dropping it. The GL journal carries this as a
/// 1220 (Advance from Customers) debit when credit is redeemed and a 1220
/// credit when a new advance is created, keeping every bill's journal
/// balanced either way.
///
/// Membership: `memberId`/`memberPlan` are set by the caller (Billing UI)
/// AFTER it has already folded the member's discount into the ordinary
/// `discount` argument -- a membership is never a second discount
/// stacked on top, exactly as kme.py's checkout screen works (picking a
/// member just pre-fills the SAME discount box). `checkout()` only
/// records which member/plan produced that discount (`sales.member_id`/
/// `member_plan`/`discount_pct`, for the audit trail and Member Discount
/// report) and bumps that member's `uses_count`/`total_discount`
/// (`MembershipRepository.recordUsage`) -- exact port of
/// `kme_record_member_usage` (source ~line 10669), run in this same
/// transaction.
///
/// Direct Sell: `directSell: true` ports kme.py's isolated POS mode
/// (`_ds_mode`, source ~line 9094 onward) -- same cart/VAT/split-tender
/// machinery as an ordinary bill, but it never touches stock (no FIFO
/// allocation, no `sales_details` rows, no batch consumption -- source
/// ~line 9111/9210's `[] if _ds_mode else ...`), never redeems or
/// creates store credit (blocked outright if requested, matching the
/// desktop's own warning-and-refuse, source ~line 9095-9096; any
/// overpayment is just change, not a new advance, source ~line 9172/9281
/// both `0.0 if _ds_mode else ...`), never bumps a membership's usage
/// counters, never auto-posts to the GL (kme.py's `kme_post_sale_gl`
/// explicitly refuses a DIRECT_SELL bill, source ~line 11034-11035), and
/// never touches the `clients` master (source ~line 9237). The ONLY
/// trace it leaves is its own `sales` row with `sale_mode='DIRECT_SELL'`
/// -- it enters the main books later, in bulk, only through
/// `DirectSellReconciliationRepository.post()` (GL account 1230, Direct
/// Sell Clearing), exactly as kme.py's own "Reconciliation Post is the
/// only path" design intends.
///
/// SCOPE NOTE (same honesty as earlier phases): this still doesn't port
/// old-due settlement at checkout, serial-number *selection*
/// (product_serials rows are not yet written/consumed -- only the
/// aggregate per-batch qty/cost is tracked for an ordinary bill),
/// quotation conversion, FX tender, or buyer-BIN capture. A normal
/// bill's sale_mode is always written as 'STOCK_SELL' so the
/// party_due_rollup trigger (ported in Phase A) picks it up correctly.
class SaleRepository {
  final ProductRepository products;
  final VatProfileRepository vatProfiles;
  final GlRepository gl;
  final StoreCreditRepository storeCredits;
  final MembershipRepository membership;
  final DueRepository dueRepository;
  SaleRepository({
    ProductRepository? products,
    VatProfileRepository? vatProfiles,
    GlRepository? gl,
    StoreCreditRepository? storeCredits,
    MembershipRepository? membership,
    DueRepository? dueRepository,
  })  : products = products ?? ProductRepository(),
        vatProfiles = vatProfiles ?? VatProfileRepository(),
        gl = gl ?? GlRepository(),
        storeCredits = storeCredits ?? StoreCreditRepository(),
        membership = membership ?? MembershipRepository(),
        dueRepository = dueRepository ?? DueRepository();

  Future<Database> get _db async => DatabaseHelper.instance.database;

  Future<SaleResult> checkout({
    required List<CartLine> cart,
    required String customerName,
    required String customerPhone,
    required double discount,
    required double paidAmount,
    required String paymentMethod,
    required String createdBy,
    bool applyVat = true,
    String? paymentMethod2,
    double? paidAmount2,
    double storeCreditRequested = 0,
    int memberId = 0,
    String memberPlan = '',
    bool directSell = false,
    List<DueAllocationRequest> selectedDues = const [],
    double? tenderedAmount,
    bool capTenders = false,
  }) async {
    if (cart.isEmpty) {
      throw ArgumentError('Cart is empty');
    }
    if (directSell && storeCreditRequested > 0.001) {
      // Exact port of kme.py's own guard (source ~line 9095-9096): Direct
      // Sell is an isolated track with no link to the main store-credit
      // ledger, so it blocks rather than silently ignoring the request.
      throw ArgumentError('Store Credit cannot be used on Direct Sell bills.');
    }
    final db = await _db;
    final now = DateTime.now();
    final dateStr =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    final dayKey = dateStr.substring(0, 10).replaceAll('-', '');

    final subtotal = cart.fold<double>(0, (s, l) => s + l.lineTotal);
    final total = (subtotal - discount).clamp(0, double.infinity).toDouble();
    final itemsCount = cart.fold<int>(0, (s, l) => s + l.qty.round());
    final details = cart.map((l) => '${l.product.name} (x${l.qty.toStringAsFixed(0)})').join(', ');
    final name = customerName.trim().isEmpty ? 'Walking Customer' : customerName.trim();
    final phone = customerPhone.trim();

    // Read the available credit before the write transaction. The
    // redemption itself revalidates the balance inside that transaction.
    final scAvailable = (directSell || phone.isEmpty) ? 0.0 : await storeCredits.availableBalance(phone);

    // VAT/AIT: same shop-wide election + checkout-time override kme.py's
    // finalize_sale uses, applied to the bill's final (post-discount)
    // total as a VAT-INCLUSIVE figure -- see the class doc comment.
    final vatProfile = await vatProfiles.load();
    final (vatMode, vatRate) = VatProfileRepository.resolveBillMode(vatProfile, applyVat: applyVat);
    final (vatBase, vatAmt) = VatProfileRepository.billTaxSplit(total, vatRate, vatMode);
    final aitAmt = vatMode == VatMode.exempt ? 0.0 : VatProfileRepository.aitAmount(vatBase, vatProfile);

    late String billNo;
    late CheckoutSettlement settlement;
    var dueReceiptNo = '';

    await db.transaction((txn) async {
      // Re-read live invoice dues inside the write transaction. The checkout
      // panel is only a selection hint; a concurrent collection must not be
      // allowed to make this allocation exceed the current live balance.
      final openDueRows = directSell
          ? const <DueInvoiceRow>[]
          : await dueRepository.openInvoicesWithExecutor(txn, phone: phone, name: name);
      settlement = CheckoutSettlement.calculate(
        total: total,
        customerName: name,
        customerPhone: phone,
        paidAmount: paidAmount,
        paymentMethod: paymentMethod,
        paidAmount2: paidAmount2,
        paymentMethod2: paymentMethod2,
        storeCreditRequested: storeCreditRequested,
        storeCreditAvailable: scAvailable,
        openDueRows: openDueRows,
        selectedDues: selectedDues,
        directSell: directSell,
        tenderedAmount: tenderedAmount,
        capTenders: capTenders,
      );

      // per-day sequence, same meta key scheme as the desktop app
      final seqRow = await txn.query('meta', where: 'key = ?', whereArgs: ['seq:sale:$dayKey']);
      final seq = (seqRow.isEmpty ? 0 : int.tryParse(seqRow.first['value'] as String? ?? '0') ?? 0) + 1;
      await txn.insert(
        'meta',
        {'key': 'seq:sale:$dayKey', 'value': seq.toString()},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      billNo = 'INV-$dayKey-${seq.toString().padLeft(4, '0')}';

      final saleId = await txn.insert('sales', {
        'bill_no': billNo,
        'date': dateStr,
        'customer_name': name,
        'customer_phone': phone,
        'items_count': itemsCount,
        'details': details,
        'subtotal': subtotal,
        'discount': discount,
        'total': total,
        'paid_amount': settlement.salePaid,
        'due_amount': settlement.due,
        'payment_method': settlement.salePaymentMethod,
        'tendered_amount': settlement.tendered,
        'change_amount': settlement.change,
        'net_due_live': settlement.due,
        'status': 'Completed',
        'sale_mode': directSell ? 'DIRECT_SELL' : 'STOCK_SELL',
        'created_by': createdBy,
        'vat_mode': vatMode,
        'vat_rate_used': vatRate,
        'vat_base': vatBase,
        'vat_amount': vatAmt,
        'tax_amount': aitAmt,
        'member_id': memberId,
        'member_plan': memberPlan,
        'discount_pct': subtotal > 0.004 ? double.parse((discount / subtotal * 100).toStringAsFixed(2)) : 0.0,
      });
      // v7.58.15 parity: logs this bill's usage against the member AFTER
      // the sale row exists (so bill_no is final), bumping uses_count and
      // total_discount -- exact port of kme_record_member_usage, run
      // inside this same transaction (same stronger-guarantee pattern as
      // store credit/GL above). A membership never adds a SECOND discount
      // on top of `discount` -- selecting one in the UI pre-fills this
      // same field, so `discount` here already IS the member's discount
      // when one was applied; see MembershipRepository's class doc.
      if (memberId > 0 && !directSell) {
        await membership.recordUsage(
          txn,
          memberId: memberId,
          billNo: billNo,
          subtotal: subtotal,
          discountGiven: discount,
          planName: memberPlan,
        );
      }

      // Direct Sell is isolated from stock on purpose -- kme.py's own
      // finalize_sale skips the ENTIRE FIFO/batch/sales_details loop for
      // it (source ~line 9111/9210: `for itm, allocs in ([] if _ds_mode
      // else zip(cart, allocations_plan))`), because the whole point of
      // the mode is selling goods the stock system never tracked. A
      // Direct Sell bill therefore writes no `sales_details` rows and
      // leaves every product's stock/batches untouched.
      var cogsTotal = 0.0;
      if (directSell) {
        // Desktop also writes the bill's item lines for a Direct Sell bill
        // (non-stock: no batch, no stock change) so returns and the
        // reconciliation can see what was sold; cost = product purchase price.
        for (final line in cart) {
          await txn.insert('sales_details', {
            'sale_id': saleId,
            'bill_no': billNo,
            'product_id': line.product.code,
            'batch_id': 0,
            'name': line.product.name,
            'qty': line.qty,
            'unit_price': line.product.price,
            'cost_price': line.product.purchasePrice,
            'discount': 0,
            'line_total': line.product.price * line.qty,
            'created_at': dateStr,
          });
        }
      }
      if (!directSell) {
        final touchedCodes = <String>{};
        for (final line in cart) {
          await products.ensureLegacyBatch(txn, line.product.code);
          final (allocs, shortfall) = await products.fifoAllocate(txn, line.product.code, line.qty);
          if (shortfall > 0.0001) {
            throw InsufficientStockException(line.product.name, shortfall);
          }
          for (final a in allocs) {
            await txn.insert('sales_details', {
              'sale_id': saleId,
              'bill_no': billNo,
              'product_id': line.product.code,
              'batch_id': a.batchId,
              'name': line.product.name,
              'qty': a.qty,
              'unit_price': line.product.price,
              'cost_price': a.purchaseRate,
              'discount': 0,
              'line_total': line.product.price * a.qty,
              'expiry_date': a.expiryDate,
              'created_at': dateStr,
            });
            await products.consumeBatch(txn, a.batchId, a.qty);
            // Customer warranty: starts on the SALE date and runs for the
            // same number of months the shop got from the vendor. The
            // vendor-side dates (purchase date + months) stay as they are
            // in `vendor_end`, so both clocks are tracked separately.
            final bt = await txn.rawQuery(
                'SELECT b.warranty_months AS m, b.warranty_end AS vend, b.purchase_date AS pdate, b.grn_no AS grn, '
                "COALESCE(h.vendor_name,'') AS vendor FROM product_batches b LEFT JOIN grn_header h ON h.id=b.grn_id WHERE b.batch_id=?",
                [a.batchId]);
            final months = bt.isEmpty ? 0 : ((bt.first['m'] as num?)?.toInt() ?? 0);
            if (months > 0) {
              final saleDay = dateStr.substring(0, 10);
              await txn.insert('kme_warranty', {
                'bill_no': billNo,
                'sale_date': saleDay,
                'code': line.product.code,
                'product': line.product.name,
                'qty': a.qty,
                'customer': name,
                'phone': phone,
                'months': months,
                'start_date': saleDay,
                'end_date': GrnRepository.addMonths(saleDay, months),
                'batch_id': a.batchId,
                'grn_no': (bt.first['grn'] as String?) ?? '',
                'vendor': (bt.first['vendor'] as String?) ?? '',
                'purchase_date': (bt.first['pdate'] as String?) ?? '',
                'vendor_end': (bt.first['vend'] as String?) ?? '',
                'sale_mode': 'Normal',
                'manual': 0,
                'notes': 'Customer warranty from sale date',
              });
            }
            cogsTotal += a.qty * a.purchaseRate;
          }
          // Serial-wise sale: the chosen serials leave stock (IN_STOCK -> SOLD).
          for (final sn in line.serials) {
            final sr = await txn.query('product_serials', where: 'serial_no=? AND status=?', whereArgs: [sn, 'IN_STOCK'], limit: 1);
            if (sr.isEmpty) throw ArgumentError('Serial $sn is not in stock');
            final bid = sr.first['batch_id'] as int?;
            var months = 0;
            if (bid != null) {
              final bb = await txn.query('product_batches', columns: ['warranty_months'], where: 'batch_id=?', whereArgs: [bid], limit: 1);
              months = bb.isEmpty ? 0 : ((bb.first['warranty_months'] as num?)?.toInt() ?? 0);
            }
            final day = dateStr.substring(0, 10);
            await txn.update(
              'product_serials',
              {
                'status': 'SOLD',
                'sale_bill_no': billNo,
                'warranty_start': months > 0 ? day : '',
                'warranty_end': months > 0 ? GrnRepository.addMonths(day, months) : '',
              },
              where: 'serial_no=?',
              whereArgs: [sn],
            );
            await txn.update('kme_warranty', {'serial': sn},
                where: "bill_no=? AND code=? AND (serial IS NULL OR serial='') AND id=(SELECT MIN(id) FROM kme_warranty WHERE bill_no=? AND code=? AND (serial IS NULL OR serial=''))",
                whereArgs: [billNo, line.product.code, billNo, line.product.code]);
          }
          touchedCodes.add(line.product.code);
        }
        for (final code in touchedCodes) {
          await products.syncStockFromBatches(txn, code);
        }
      }

      // Store credit: redeem FIFO against this phone's Open balance (if
      // any was requested/available), then convert any overpayment
      // beyond the bill into a brand-new advance credit for next time --
      // both exact ports of finalize_sale's own logic (source
      // ~line 9253-9288), done inside this same transaction so a sale,
      // its credit redemption and any new advance all commit together.
      if (settlement.storeCreditUsed > 0.001) {
        await storeCredits.redeem(txn, phone: phone, amount: settlement.storeCreditUsed, billNo: billNo);
      }
      if (settlement.overpayLeftover > 0.001) {
        await storeCredits.createAdvance(txn, customerName: name, phone: phone, amount: settlement.overpayLeftover, billNo: billNo);
      }

      // Old-due money is a separate receipt, not part of this bill's
      // paid_amount. allocated_json is what makes each old invoice's live
      // due decrease exactly once; sales.due_amount remains immutable.
      if (settlement.appliedDue > 0.001) {
        dueReceiptNo = 'DUE-RCT-${now.millisecondsSinceEpoch}-$saleId';
        final allocationJson = jsonEncode(settlement.allocations
            .map((a) => {'bill_no': a.billNo, 'applied': a.amount})
            .toList());
        await txn.insert('customer_due_collections', {
          'receipt_no': dueReceiptNo,
          'date': dateStr,
          'customer_name': name,
          'customer_phone': phone,
          'amount_paid': settlement.appliedDue,
          'payment_method': settlement.duePaymentMethod,
          'notes': 'Checkout settlement with $billNo',
          'due_discount': 0.0,
          'allocated_json': allocationJson,
          'created_by': createdBy,
        });
      }

      // GL auto-posting -- ports kme_post_sale_gl's account mapping
      // exactly (source ~line 11023), gated by the VAT profile's own
      // auto_post_gl flag, same as finalize_sale. Unlike the desktop
      // (which posts the GL in a separate best-effort step AFTER the
      // sale has already committed, so a GL failure never blocks a
      // sale), this runs inside the SAME transaction as the sale itself
      // -- a stronger guarantee (sale and its journal always agree) that
      // a single-device mobile app can afford, since there's no risk of
      // a slow/contended GL post holding up a cashier at the counter the
      // way it might on the desktop's shared multi-till database.
      // Direct Sell never auto-posts here -- kme.py's own `kme_post_sale_gl`
      // explicitly refuses a DIRECT_SELL bill ("Direct Sell bill posts
      // only through Reconciliation.", source ~line 11034-11035): it
      // enters the main books only later, in bulk, through
      // DirectSellReconciliationRepository.post() (account 1230).
      if (!directSell && vatProfile.autoPostGl) {
        // Only the current bill's receipt belongs to the SALE journal.
        // Old-due cash is posted by its own DUE journal below; excess is an
        // advance credit, not an additional sale receipt.
        final payLines = <GlLineInput>[
          if (settlement.bill1 > 0.004)
            GlLineInput(accountCode: GlRepository.payAcct(paymentMethod), debit: settlement.bill1, memo: 'Payment - $paymentMethod'),
          if (settlement.bill2 > 0.004 && paymentMethod2 != null)
            GlLineInput(accountCode: GlRepository.payAcct(paymentMethod2), debit: settlement.bill2, memo: 'Payment - $paymentMethod2'),
          if (settlement.storeCreditUsed > 0.004)
            GlLineInput(accountCode: '1220', debit: settlement.storeCreditUsed, memo: 'Store credit redeemed'),
        ];
        final glLines = <GlLineInput>[
          ...payLines,
          if (settlement.due > 0.004) GlLineInput(accountCode: '1210', debit: settlement.due, memo: 'Customer due'),
          GlLineInput(accountCode: '4110', credit: vatBase, memo: 'Sales revenue (net of VAT)'),
          if (vatAmt > 0.004) GlLineInput(accountCode: '2110', credit: vatAmt, memo: 'VAT collected ($vatMode)'),
          if (cogsTotal > 0.004) GlLineInput(accountCode: '5110', debit: double.parse(cogsTotal.toStringAsFixed(2)), memo: 'Cost of goods sold (FIFO)'),
          if (cogsTotal > 0.004) GlLineInput(accountCode: '1310', credit: double.parse(cogsTotal.toStringAsFixed(2)), memo: 'Inventory relieved'),
        ];
        final glResult = await gl.postWithExecutor(
          txn,
          jdate: dateStr.substring(0, 10),
          period: dateStr.substring(0, 7),
          srcType: 'SALE',
          srcNo: billNo,
          description: 'Sale $billNo - $name',
          lines: glLines,
          createdBy: createdBy,
          note: 'gross ${total.toStringAsFixed(2)} / VAT ${vatAmt.toStringAsFixed(2)}',
        );
        if (glResult.ok) {
          await txn.update('sales', {'gl_posted': 1}, where: 'id = ?', whereArgs: [saleId]);
        }
        if (settlement.appliedDue > 0.004) {
          final dueGlLines = <GlLineInput>[
            if (settlement.due1 > 0.004)
              GlLineInput(accountCode: GlRepository.payAcct(paymentMethod), debit: settlement.due1, memo: 'Due collected - $paymentMethod'),
            if (settlement.due2 > 0.004 && paymentMethod2 != null)
              GlLineInput(accountCode: GlRepository.payAcct(paymentMethod2), debit: settlement.due2, memo: 'Due collected - $paymentMethod2'),
            GlLineInput(accountCode: '1210', credit: settlement.appliedDue, memo: 'Customer due cleared'),
          ];
          await gl.postWithExecutor(
            txn,
            jdate: dateStr.substring(0, 10),
            period: dateStr.substring(0, 7),
            srcType: 'DUE',
            srcNo: dueReceiptNo,
            description: 'Due receipt $dueReceiptNo - $name',
            lines: dueGlLines,
            createdBy: createdBy,
            note: 'Checkout settlement with $billNo',
          );
        }
        // A failed GL post (should only happen if the chart of accounts
        // itself was somehow corrupted) does NOT roll back the sale --
        // sales_details/stock/VAT are the source of truth either way,
        // and gl_posted simply stays 0 so it's visible as unposted.
      }

      if (!directSell) {
        // Create a missing phone client, then synchronize the cached balance
        // from the same rollup used by Due Manager and reports. Direct Sell
        // deliberately never touches the main client master.
        if (phone.isNotEmpty) {
          final normalizedPhone = kmeNormalizePhone(phone);
          final existing = await txn.query(
            'clients',
            where: 'phone IN (?,?)',
            whereArgs: [phone, normalizedPhone],
            limit: 1,
          );
          if (existing.isEmpty) {
            await txn.insert('clients', {
              'name': name,
              'phone': phone,
              'due_amount': 0,
              'notes': 'Auto-created from Sale',
            });
          }
        }
        var newLive = 0.0;
        if (phone.isNotEmpty || (name.isNotEmpty && name != 'Walking Customer')) {
          newLive = await kmeSyncClientDue(txn, phone: phone, name: name);
        }
        final allocationMeta = settlement.allocations
            .map((a) => {'bill_no': a.billNo, 'applied': a.amount})
            .toList();
        await logLedger(
          txn,
          entryType: 'SALE',
          refNo: billNo,
          partyType: 'customer',
          partyName: name,
          partyPhone: phone,
          debit: total,
          credit: settlement.salePaid,
          dueDelta: settlement.due,
          method: settlement.salePaymentMethod,
          note: details,
          createdBy: createdBy,
          balanceAfter: newLive,
          meta: {
            'sale_id': saleId,
            'split': {
              'm1': paymentMethod,
              'p1': settlement.bill1,
              'm2': paymentMethod2 ?? 'None',
              'p2': settlement.bill2,
              'store_credit': settlement.storeCreditUsed,
            },
            'due_settlement': settlement.appliedDue,
            'due_receipt': dueReceiptNo,
          },
        );
        if (settlement.appliedDue > 0.001) {
          await logLedger(
            txn,
            entryType: 'DUE_COLLECTION',
            refNo: dueReceiptNo,
            partyType: 'customer',
            partyName: name,
            partyPhone: phone,
            credit: settlement.appliedDue,
            dueDelta: -settlement.appliedDue,
            method: settlement.duePaymentMethod,
            note: 'Checkout settlement with $billNo',
            createdBy: createdBy,
            balanceAfter: newLive,
            meta: {
              'allocated_invoices': allocationMeta,
              'via': 'POS_CHECKOUT',
              'sale_bill': billNo,
            },
          );
        }
      }
    });

    return SaleResult(
      billNo,
      total,
      settlement.salePaid,
      settlement.due,
      vatAmount: vatAmt,
      aitAmount: aitAmt,
      storeCreditUsed: settlement.storeCreditUsed,
      advanceCreated: settlement.overpayLeftover,
      dueSettled: settlement.appliedDue,
      dueReceiptNo: dueReceiptNo,
      tendered: settlement.tendered,
      change: settlement.change,
    );
  }
}
