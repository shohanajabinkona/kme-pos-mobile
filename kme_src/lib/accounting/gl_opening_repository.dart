import '../accounts/accounts_repository.dart';
import '../db/database_helper.dart';
import 'gl_repository.dart';

class OpeningSuggestion {
  final String asof;
  final double stock, cash, bank, ar, ap;
  final int batches, skipped;
  final List<String> notes;
  const OpeningSuggestion(this.asof, this.stock, this.cash, this.bank, this.ar, this.ap, this.batches, this.skipped, this.notes);
}

class StockBook {
  final double book, physical, variance;
  const StockBook(this.book, this.physical, this.variance);
}

class GlOpeningResult {
  final bool posted;
  final int journal;
  final String note;
  final double equity;
  const GlOpeningResult(this.posted, this.journal, this.note, {this.equity = 0});
}

/// Ports of desktop kme_gl_opening_suggest / kme_gl_opening / kme_gl_stock_book / kme_gl_stock_take.
class GlOpeningRepository {
  final GlRepository _gl = GlRepository();

  static double _d(Object? v) => v is num ? v.toDouble() : (double.tryParse('${v ?? ''}') ?? 0);
  static double _r2(double v) => double.parse(v.toStringAsFixed(2));

  /// Customer receivable after allocating collections FIFO per customer (kme_due_aging).
  Future<double> receivable(String asof) async {
    final db = await DatabaseHelper.instance.database;
    final bills = await db.rawQuery(
        "SELECT COALESCE(customer_phone,'') AS ph, COALESCE(customer_name,'Walking Customer') AS nm, due_amount FROM sales "
        "WHERE COALESCE(sale_mode,'STOCK_SELL')='STOCK_SELL' AND COALESCE(status,'Completed')!='Cancelled' "
        "AND COALESCE(due_amount,0)>0.004 AND substr(date,1,10)<=? ORDER BY customer_phone, date, id",
        [asof]);
    final colls = await db.rawQuery(
        "SELECT COALESCE(customer_phone,'') AS ph, COALESCE(customer_name,'') AS nm, amount_paid+COALESCE(due_discount,0) AS a "
        "FROM customer_due_collections WHERE substr(date,1,10)<=? ORDER BY date, id",
        [asof]);
    String key(Object? ph, Object? nm) {
      final p = '${ph ?? ''}'.trim();
      return p.isNotEmpty ? p : 'name:${'${nm ?? ''}'.trim().toLowerCase()}';
    }

    final pool = <String, double>{};
    for (final c in colls) {
      final k = key(c['ph'], c['nm']);
      pool[k] = _r2((pool[k] ?? 0) + _d(c['a']));
    }
    var total = 0.0;
    for (final b in bills) {
      final k = key(b['ph'], b['nm']);
      final avl = pool[k] ?? 0;
      final due = _r2(_d(b['due_amount']));
      final take = avl < due ? avl : due;
      pool[k] = _r2(avl - take);
      final open = _r2(due - take);
      if (open > 0.004) total += open;
    }
    return _r2(total);
  }

  Future<OpeningSuggestion> suggest(String asof) async {
    final db = await DatabaseHelper.instance.database;
    final notes = <String>[];
    var stock = 0.0;
    var batches = 0, skipped = 0;
    final r = await db.rawQuery(
        "SELECT COALESCE(SUM((b.qty_in + COALESCE(b.bonus_qty,0)) * COALESCE(NULLIF(b.effective_rate,0), b.purchase_rate, 0)),0) AS s, COUNT(*) AS n "
        "FROM product_batches b WHERE COALESCE(b.qty_in,0) < 5000 AND substr(COALESCE(b.purchase_date,''),1,10) <= ?",
        [asof]);
    stock = _r2(_d(r.first['s']));
    batches = _d(r.first['n']).toInt();
    skipped = _d((await db.rawQuery('SELECT COUNT(*) AS n FROM product_batches WHERE COALESCE(qty_in,0) >= 5000')).first['n']).toInt();
    if (skipped > 0) {
      notes.add('$skipped batch(es) hold the system-unlimited quantity (9999) and were excluded — enter your audited closing stock instead if it differs.');
    }
    final un = _d((await db.rawQuery(
            "SELECT COALESCE(SUM(MAX(0, stock) * purchase_price),0) AS s FROM products p WHERE stock!=0 "
            "AND NOT EXISTS(SELECT 1 FROM product_batches b WHERE b.product_id=p.code)"))
        .first['s']);
    if (un != 0) {
      stock = _r2(stock + un);
      notes.add('Unbatched legacy stock added at recorded purchase price: ৳ ${un.toStringAsFixed(2)}');
    }
    final ar = await receivable(asof);
    final ap = _r2(_d((await db.rawQuery("SELECT COALESCE(SUM(due_amount),0) AS s FROM grn_header WHERE substr(date,1,10)<=?", [asof])).first['s']));
    final rows = await AccountsRepository().movements('2000-01-01', asof);
    var cash = 0.0, bank = 0.0;
    for (final m in rows) {
      final net = m.inflow - m.outflow;
      if (m.channel == 'Cash') {
        cash += net;
      } else {
        bank += net;
      }
    }
    return OpeningSuggestion(asof, stock, _r2(cash), _r2(bank), ar, ap, batches, skipped, notes);
  }

  /// Explicit migration journal. Refuses to run twice.
  Future<GlOpeningResult> postOpening(String asof, {Map<String, double>? vals, String user = 'mobile'}) async {
    final db = await DatabaseHelper.instance.database;
    final n = _d((await db.rawQuery("SELECT COUNT(*) AS n FROM kme_gl_journal WHERE src_type='OPENING'")).first['n']);
    if (n > 0) return const GlOpeningResult(false, 0, 'Opening balances are already in the GL (one migration entry only).');
    final sug = await suggest(asof);
    final v = {'stock': sug.stock, 'ar': sug.ar, 'cash': sug.cash, 'bank': sug.bank, 'ap': sug.ap, ...?vals};
    final lines = <GlLineInput>[];
    for (final e in const [
      ['1310', 'stock', 'Opening stock on hand'],
      ['1210', 'ar', 'Opening customer dues'],
      ['1110', 'cash', 'Opening cash in drawer'],
      ['1120', 'bank', 'Opening bank / MFS balance'],
    ]) {
      final a = _r2(v[e[1]] ?? 0);
      if (a > 0.004) lines.add(GlLineInput(accountCode: e[0], debit: a, memo: '${e[2]} as of $asof'));
    }
    final ap = _r2(v['ap'] ?? 0);
    if (ap > 0.004) lines.add(GlLineInput(accountCode: '2210', credit: ap, memo: 'Opening vendor dues as of $asof'));
    final dr = _r2(lines.fold(0.0, (s, l) => s + l.debit));
    final plug = _r2(dr - lines.fold(0.0, (s, l) => s + l.credit));
    if (lines.isEmpty || plug.abs() <= 0.004) return const GlOpeningResult(false, 0, 'Nothing to open — enter at least one balance.');
    lines.add(GlLineInput(accountCode: '3110', credit: plug, memo: "Owner's capital introduced (balancing opening balances)"));
    final r = await _gl.post(
      jdate: asof,
      period: asof.substring(0, 7),
      srcType: 'OPENING',
      srcNo: 'OPENING-$asof',
      description: 'Opening balances as of $asof',
      lines: lines,
      createdBy: user,
      note: 'stock ${v['stock']} / AR ${v['ar']} / cash ${v['cash']} / bank ${v['bank']} / AP $ap / equity $plug',
    );
    if (r.ok) {
      await db.insert('audit_log', {'date': DateTime.now().toIso8601String(), 'action': 'GL_OPENING', 'detail': 'journal #${r.journalId} dated $asof equity $plug'});
    }
    return GlOpeningResult(r.ok, r.journalId, r.message, equity: plug);
  }

  Future<StockBook> stockBook() async {
    final db = await DatabaseHelper.instance.database;
    final book = _r2(await _gl.balance('1310'));
    var phys = _d((await db.rawQuery(
            "SELECT COALESCE(SUM(b.qty_remaining * COALESCE(NULLIF(b.effective_rate,0), b.purchase_rate, 0)),0) AS s "
            "FROM product_batches b WHERE COALESCE(b.qty_in,0) < 5000"))
        .first['s']);
    phys += _d((await db.rawQuery(
            "SELECT COALESCE(SUM(MAX(0, stock) * purchase_price),0) AS s FROM products p WHERE stock!=0 "
            "AND NOT EXISTS(SELECT 1 FROM product_batches b WHERE b.product_id=p.code)"))
        .first['s']);
    phys = _r2(phys);
    return StockBook(book, phys, _r2(phys - book));
  }

  /// Books the variance (physical vs GL inventory) against COGS 5110.
  Future<GlOpeningResult> stockTake({String asof = '', double? physical, String reason = '', String user = 'mobile'}) async {
    final day = asof.isEmpty ? DateTime.now().toIso8601String().substring(0, 10) : asof;
    final q = await stockBook();
    final ph = _r2(physical ?? q.physical);
    final variance = _r2(ph - q.book);
    if (variance.abs() <= 0.5) {
      return GlOpeningResult(false, 0, 'No variance (book ৳${q.book.toStringAsFixed(2)} vs physical ৳${ph.toStringAsFixed(2)}) — nothing to book.');
    }
    final lines = variance > 0
        ? [
            GlLineInput(accountCode: '1310', debit: variance, memo: 'Stock take: inventory counted higher than book'),
            GlLineInput(accountCode: '5110', credit: variance, memo: 'Stock take gain vs book ৳${q.book.toStringAsFixed(2)}'),
          ]
        : [
            GlLineInput(accountCode: '5110', debit: -variance, memo: 'Stock take: shrinkage to counted quantity'),
            GlLineInput(accountCode: '1310', credit: -variance, memo: 'Stock take loss vs book ৳${q.book.toStringAsFixed(2)}'),
          ];
    final r = await _gl.post(
      jdate: day,
      period: day.substring(0, 7),
      srcType: 'STOCK_TAKE',
      srcNo: 'STOCKTAKE-$day',
      description: 'Stock take: physical ৳${ph.toStringAsFixed(2)} vs book ৳${q.book.toStringAsFixed(2)} — ${reason.isEmpty ? 'periodend count' : reason}',
      lines: lines,
      createdBy: user,
      note: 'variance $variance',
    );
    if (r.ok) {
      final db = await DatabaseHelper.instance.database;
      await db.insert('audit_log', {'date': DateTime.now().toIso8601String(), 'action': 'STOCK_TAKE', 'detail': 'journal #${r.journalId} physical $ph book ${q.book} variance $variance'});
    }
    return GlOpeningResult(r.ok, r.journalId, r.message, equity: variance);
  }
}
