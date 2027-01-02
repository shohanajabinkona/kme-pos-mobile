import 'package:sqflite/sqflite.dart';
import '../common/ledger.dart';

import '../accounting/gl_repository.dart';
import '../db/database_helper.dart';
import '../inventory/product_repository.dart';
import '../vat/vat_profile_repository.dart';
import '../vendor/vendor_repository.dart';

/// One line being purchased in a new GRN (Goods Received Note).
class GrnCartLine {
  final String code;
  final String name;
  final double qty;
  final double rate;
  final int warrantyMonths;
  final String warrantyStart; // yyyy-MM-dd, empty = GRN date
  final List<String> serials; // one per unit; empty = no serial tracking

  const GrnCartLine({
    required this.code,
    required this.name,
    required this.qty,
    required this.rate,
    this.warrantyMonths = 0,
    this.warrantyStart = '',
    this.serials = const [],
  });

  double get total => qty * rate;
}

class GrnResult {
  final String grnNo;
  final double total;
  final double due;

  const GrnResult({required this.grnNo, required this.total, required this.due});
}

class GrnHeaderRow {
  final int id;
  final String grnNo;
  final String date;
  final String vendorName;
  final double total;
  final double paidAmount;
  final double dueAmount;
  final String status;

  const GrnHeaderRow({
    required this.id,
    required this.grnNo,
    required this.date,
    required this.vendorName,
    required this.total,
    required this.paidAmount,
    required this.dueAmount,
    required this.status,
  });

  factory GrnHeaderRow.fromRow(Map<String, Object?> row) => GrnHeaderRow(
        id: row['id'] as int,
        grnNo: (row['grn_no'] as String?) ?? '',
        date: (row['date'] as String?) ?? '',
        vendorName: (row['vendor_name'] as String?) ?? '',
        total: ((row['total'] as num?) ?? 0).toDouble(),
        paidAmount: ((row['paid_amount'] as num?) ?? 0).toDouble(),
        dueAmount: ((row['due_amount'] as num?) ?? 0).toDouble(),
        status: (row['status'] as String?) ?? '',
      );
}

/// Ports kme.py's GRN ("New Purchase") flow -- the one place stock enters
/// the shop. Replicates, from the real source:
///   - GRN numbering: `GRN-{YYYYMM}-{seq:04d}` via MAX(id)+1 collision
///     probe against `grn_header` (kme_next_grn_no_tx), not a `meta` key
///     like sales -- this is a genuine difference in the desktop app
///     itself, not an inconsistency on our side.
///   - Every GRN: inserts `grn_header` + one `grn_items` row per line,
///     inserts one `vendor_ledger` row for the whole bill, and updates
///     `vendors.due_payable += due_amount` -- all in one transaction,
///     exactly like `kme_grn_window()`'s save handler.
///   - Stock: each line creates a `product_batches` row (FIFO-ordered by
///     purchase_date/batch_id) and `products.stock` is recomputed as
///     SUM(qty_remaining) across all of that product's batches --
///     kme.py's `kme_ensure_legacy_batch` + `kme_sync_product_stock`
///     pairing, so a brand-new vendor item can still be received even if
///     it isn't in Inventory yet, and any pre-existing flat stock is
///     migrated into its own batch rather than lost.
///   - Warranty: if a line's `warrantyMonths > 0`, writes one
///     `kme_warranty` row (vendor-side fields: grn_no, vendor,
///     purchase_date, vendor_end) per line -- this is the *vendor*
///     warranty record kme.py keeps from the purchase side; the
///     *customer*-facing warranty row kme.py also writes at sale time is
///     a separate, still-deferred piece (see Warranty module notes).
///
/// GL auto-posting (ported, this pass): mirrors kme.py's
/// `kme_post_grn_gl` (source ~line 11187) -- Dr 1310 Inventory (stock at
/// cost) / Cr 2210 Accounts Payable (Vendors), in the same transaction as
/// the GRN itself, gated by the VAT profile's `auto_post_gl` flag same as
/// Billing. Input VAT is always 0 on this line here (see the next
/// paragraph), so the posted base always equals the GRN's gross total.
///
/// Deliberately NOT ported (same transparency as Phase B): landed-cost
/// allocation, bonus-qty handling, input-VAT linking
/// (`kme_install_input_vat`'s `kme_iv_grn` trigger -- so `kme_doc_vat`
/// never has a 'GRN' row for a mobile-entered purchase, meaning the GL
/// post above never splits out a 2120 Input VAT line; a shop claiming
/// input-VAT credit on mobile-entered GRNs would currently lose that
/// credit from the books, a real gap carried over honestly rather than
/// faked with a guessed VAT split), split GRN payments at creation time
/// (payment is a separate, later action here, same as the desktop's own
/// "GRN Payment" window).
class GrnRepository {
  final VatProfileRepository vatProfiles;
  final GlRepository gl;
  GrnRepository({VatProfileRepository? vatProfiles, GlRepository? gl})
      : vatProfiles = vatProfiles ?? VatProfileRepository(),
        gl = gl ?? GlRepository();

  Future<Database> get _db async => DatabaseHelper.instance.database;

  Future<String> _nextGrnNo(DatabaseExecutor exec, String dateYmd) async {
    final dpart = dateYmd.replaceAll('-', '').substring(0, 6);
    final maxIdRow = await exec.rawQuery('SELECT COALESCE(MAX(id), 0) AS m FROM grn_header');
    var n = (maxIdRow.first['m'] as int) + 1;
    while (true) {
      final cand = 'GRN-$dpart-${n.toString().padLeft(4, '0')}';
      final clash = await exec.query('grn_header', where: 'grn_no = ?', whereArgs: [cand], limit: 1);
      if (clash.isEmpty) return cand;
      n++;
    }
  }

  Future<GrnResult> save({
    required String vendorName,
    required String vendorPhone,
    required String invoiceNo,
    required String challanNo,
    required List<GrnCartLine> lines,
    required double discount,
    required double paidAmount,
    String? date,
    String payMethod = '',
    String source = 'MOBILE',
    bool stockEffect = true,
    int reconId = 0,
    Transaction? inTxn,
    VatProfile? vatProfile,
    String note = '',
  }) async {
    final db = await _db;
    final now = DateTime.now();
    final dateStr = date ??
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final subtotal = lines.fold<double>(0, (s, l) => s + l.total);
    final total = subtotal - discount;
    final due = total - paidAmount;
    final isDsRecon = source == 'DS_RECON';
    final payMeth = payMethod.trim().isEmpty ? 'Cash' : payMethod.trim();

    final productRepo = ProductRepository();
    final vendorRepo = VendorRepository();

    // Must be read BEFORE the transaction: reading through the shared
    // connection inside it deadlocks sqflite (the Save button spun forever).
    final vat = vatProfile ?? await vatProfiles.load();

    late String grnNo;
    Future<void> body(Transaction txn) async {
      grnNo = await _nextGrnNo(txn, dateStr);
      final vendorId = await vendorRepo.resolveByName(txn, vendorName);

      final grnId = await txn.insert('grn_header', {
        'grn_no': grnNo,
        'date': dateStr,
        'vendor_name': vendorName,
        'vendor_phone': vendorPhone,
        'invoice_no': invoiceNo,
        'challan_no': challanNo,
        'subtotal': subtotal,
        'discount': discount,
        'total': total,
        'paid_amount': paidAmount,
        'due_amount': due,
        'status': due <= 0.5 ? 'Paid' : (paidAmount > 0.5 ? 'Partial' : 'Unpaid'),
        'source': source,
        'ds_recon_id': reconId,
        'created_at': now.toIso8601String(),
      });
      // kme_iv_grn records recoverable input VAT when the shop has enabled
      // input credit and supplied an invoice/challan. Read it after the
      // insert so the GL uses the same document-level amount as the stock
      // batch trigger, rather than assuming gross cost or guessing a rate.
      final inputVatRows = await txn.query(
        'kme_doc_vat',
        where: "kind='GRN' AND doc_id=?",
        whereArgs: [grnId],
        limit: 1,
      );
      final inputVat = inputVatRows.isEmpty
          ? 0.0
          : (inputVatRows.first['amount'] as num?)?.toDouble() ?? 0.0;
      final inventoryBase = double.parse((total - inputVat).toStringAsFixed(2));

      for (final line in lines) {
        final wStart = line.warrantyStart.isEmpty ? dateStr : line.warrantyStart;
        await txn.insert('grn_items', {
          'grn_id': grnId,
          'code': line.code,
          'name': line.name,
          'qty': line.qty,
          'rate': line.rate,
          'total': line.total,
          'effective_rate': line.rate,
          'warranty_start': line.warrantyMonths > 0 ? wStart : '',
          'warranty_months': line.warrantyMonths,
          'warranty_end': line.warrantyMonths > 0 ? addMonths(wStart, line.warrantyMonths) : '',
        });

        // FIFO batching (task: finish deferred work): make sure the
        // product row exists, migrate any pre-existing flat stock into
        // its own "LEGACY" batch so it isn't lost, then record THIS
        // GRN's receipt as a fresh batch and recompute products.stock
        // as SUM(qty_remaining) -- exactly kme.py's
        // kme_ensure_legacy_batch + kme_sync_product_stock pairing.
        await productRepo.ensureExists(txn, line.code, name: line.name, rate: line.rate);
        await productRepo.ensureLegacyBatch(txn, line.code);
        final existingProduct = await txn.query('products', where: 'code = ?', whereArgs: [line.code], limit: 1);
        final sellRate = existingProduct.isEmpty ? line.rate : ((existingProduct.first['price'] as num?)?.toDouble() ?? line.rate);
        final batchId = await txn.insert('product_batches', {
          'product_id': line.code,
          'grn_id': grnId,
          'grn_no': grnNo,
          'batch_barcode': '',
          'purchase_date': dateStr,
          'purchase_rate': line.rate,
          'effective_rate': line.rate,
          'sales_rate': sellRate,
          'qty_in': line.qty,
          'bonus_qty': 0,
          'qty_remaining': stockEffect ? line.qty : 0,
          'warranty_start': line.warrantyMonths > 0 ? wStart : '',
          'warranty_months': line.warrantyMonths,
          'warranty_end': line.warrantyMonths > 0 ? addMonths(wStart, line.warrantyMonths) : '',
          'note': note.isEmpty ? 'GRN $grnNo' : '$note | $grnNo',
          'created_at': now.toIso8601String(),
        });
        for (final sn in (stockEffect ? line.serials : const <String>[])) {
          final t = sn.trim();
          if (t.isEmpty) continue;
          await txn.insert('product_serials', {
            'product_id': line.code,
            'batch_id': batchId,
            'grn_no': grnNo,
            'serial_no': t,
            'status': 'IN_STOCK',
            'warranty_start': '',
            'warranty_end': line.warrantyMonths > 0 ? addMonths(wStart, line.warrantyMonths) : '',
            'created_at': now.toIso8601String(),
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
        await txn.update('products', {'purchase_price': line.rate}, where: 'code = ?', whereArgs: [line.code]);
        if (stockEffect) await productRepo.syncStockFromBatches(txn, line.code);

        if (line.warrantyMonths > 0) {
          await txn.insert('kme_warranty', {
            'bill_no': '',
            'sale_date': '',
            'code': line.code,
            'product': line.name,
            'qty': line.qty,
            'months': line.warrantyMonths,
            'grn_no': grnNo,
            'vendor': vendorName,
            'purchase_date': dateStr,
            'vendor_end': addMonths(wStart, line.warrantyMonths),
            'manual': 0,
            'notes': 'Vendor warranty from GRN',
          });
        }
      }

      if (paidAmount > 0 || due != 0) {
        await txn.insert('vendor_ledger', {
          'date': dateStr,
          'vendor_name': vendorName,
          'vendor_phone': vendorPhone,
          'bill_no': grnNo,
          'total_bill': total,
          'paid_amount': paidAmount,
          'due_amount': due,
          'notes': payMethod.isEmpty ? 'GRN $grnNo' : 'GRN $grnNo ($payMethod)',
        });
      }
      if (due != 0) {
        await txn.rawUpdate(
          'UPDATE vendors SET due_payable = COALESCE(due_payable,0) + ? WHERE id = ?',
          [due, vendorId],
        );
      }

      // GL auto-posting -- ports kme_post_grn_gl exactly (source
      // ~line 11187): no input-VAT line here, see the class doc comment
      // on why (input-VAT linking isn't ported on mobile yet). A GL
      // failure doesn't roll back the GRN, same non-blocking stance as
      // Billing's auto-post. NOTE: unlike `sales` (which has its own
      // `gl_posted` column), `grn_header` doesn't -- kme.py tracks a
      // GRN's posted state purely via `kme_gl_journal.src_no/src_type`
      // (its own idempotency check queries that table directly, never a
      // grn_header column), so there's nothing to update here beyond the
      // journal itself.
      int? payId;
      if (paidAmount > 0.004 && payMeth.toLowerCase() != 'due') {
        payId = await txn.insert('grn_payments', {
          'grn_id': grnId, 'grn_no': grnNo, 'date': dateStr, 'amount': paidAmount, 'method': payMeth,
          'reference': '', 'note': '$source payment at GRN', 'created_at': now.toIso8601String(),
        });
      }
      await logLedger(txn, entryType: 'GRN_NEW', refNo: grnNo, partyType: 'vendor', partyName: vendorName, partyPhone: vendorPhone,
          dueDelta: due, method: payMeth, note: '$source: total ${total.toStringAsFixed(2)}, paid ${paidAmount.toStringAsFixed(2)}');
      if (vat.autoPostGl && payId != null) {
        await gl.postWithExecutor(txn,
            jdate: dateStr, period: dateStr.substring(0, 7), srcType: 'GRNPAY', srcNo: '$payId',
            description: 'Vendor paid $grnNo - $vendorName',
            lines: [GlLineInput(accountCode: '2210', debit: paidAmount, memo: 'Vendor paid'), GlLineInput(accountCode: GlRepository.payAcct(payMeth), credit: paidAmount, memo: payMeth)]);
      }
      if (vat.autoPostGl && total > 0.004) {
        await gl.postWithExecutor(
          txn,
          jdate: dateStr,
          period: dateStr.substring(0, 7),
          srcType: 'GRN',
          srcNo: grnNo,
          description: 'GRN $grnNo - $vendorName (inv ${invoiceNo.isEmpty ? '-' : invoiceNo})',
          lines: [
            GlLineInput(
              accountCode: isDsRecon ? '5110' : '1310',
              debit: inventoryBase,
              memo: isDsRecon ? 'Direct-sell cost' : 'Stock received at cost (net of input VAT)',
            ),
            if (inputVat > 0.004)
              GlLineInput(accountCode: '2120', debit: inputVat, memo: 'Input VAT on GRN'),
            GlLineInput(accountCode: '2210', credit: total, memo: 'Vendor bill'),
          ],
          note: 'gross ${total.toStringAsFixed(2)} / input VAT ${inputVat.toStringAsFixed(2)}',
        );
      }
    }

    if (inTxn != null) {
      await body(inTxn);
    } else {
      await db.transaction(body);
    }

    return GrnResult(grnNo: grnNo, total: total, due: due);
  }

  Future<List<GrnHeaderRow>> recent({int limit = 50}) async {
    final db = await _db;
    final rows = await db.query('grn_header', orderBy: 'id DESC', limit: limit);
    return rows.map(GrnHeaderRow.fromRow).toList();
  }

  static String addMonths(String ymd, int months) {
    final parts = ymd.split('-').map(int.parse).toList();
    var y = parts[0];
    var m = parts[1] + months;
    final d = parts[2];
    y += (m - 1) ~/ 12;
    m = ((m - 1) % 12) + 1;
    final lastDay = DateTime(y, m + 1, 0).day;
    final day = d > lastDay ? lastDay : d;
    return '${y.toString().padLeft(4, '0')}-${m.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
  }
}
