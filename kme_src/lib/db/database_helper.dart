import '../inventory/demo_stock_repository.dart';
import '../common/party_due.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../accounting/gl_seed_data.dart';
import '../expense/expense_seed_data.dart';

/// Opens/creates the KME POS SQLite database on the phone.
///
/// The schema in assets/schema.sql was extracted DIRECTLY from
/// kme_pos_2026_FINAL_v7_68.py's own source (via an AST walk, not
/// re-typed by hand): all 90 CREATE TABLE statements, all 117
/// ALTER TABLE ADD COLUMN migrations merged into their base table
/// (so a fresh phone DB starts at the final column set instead of
/// replaying years of incremental ALTERs), all 114 CREATE INDEX
/// statements, and the 9 party_due_rollup triggers with their
/// multi-statement BEGIN...END bodies kept fully intact.
///
/// This whole schema.sql was executed against a real sqlite3 database
/// (python3 sqlite3 module) during Phase A and round-trip tested --
/// not just assumed to compile -- including actually inserting a sale
/// and confirming the due-rollup trigger fires correctly. See the
/// Phase A build notes for the verification details.
///
/// Phase D added the per-table "invalid amount" / "can't delete
/// financial history" guard triggers and the transaction_ledger
/// delete-archive trigger (kme_install_amount_guards/
/// kme_install_delete_guards/kme_install_ledger_history, verbatim column
/// sets from KME_AMOUNT_GUARDS/KME_DELETE_GUARDS) -- generated as static
/// SQL (not kme.py's runtime PRAGMA introspection, since the mobile
/// schema is fixed) and verified against real SQLite: legitimate writes
/// from every phase still succeed, negative/absurd/text-garbage amounts
/// are rejected, and deleting a product/client/vendor with real history
/// is rejected. Still NOT ported: the VAT-auto-link triggers
/// (kme_install_input_vat), since those depend on Billing's VAT-on-bill
/// work (also Phase D, done separately).
class DatabaseHelper {
  DatabaseHelper._();
  static final DatabaseHelper instance = DatabaseHelper._();

  Database? _db;
  String? _databasePath;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final db = await _open();
    _db = db;
    return db;
  }

  /// The actual SQLite file used by this helper. On Android this is the
  /// app-private Documents directory returned by path_provider; tests can
  /// redirect it with [testPath].
  Future<String> get databasePath async {
    return _databasePath ??= testPath ??
        p.join((await getApplicationDocumentsDirectory()).path, 'kme_pos.db');
  }

  /// Close the shared connection before replacing the database during a
  /// restore. The next [database] access reopens [databasePath].
  Future<void> close() async {
    final db = _db;
    _db = null;
    if (db != null) await db.close();
  }

  /// Set by tests to use a throw-away database file.
  static String? testPath;

  Future<Database> _open() async {
    final dbPath = await databasePath;

    final db = await openDatabase(
      dbPath,
      version: 3,
      onConfigure: (db) async {
        // same WAL intent as the desktop app (kme.py opens connections
        // with WAL mode for concurrent reader/writer access)
        await db.rawQuery('PRAGMA journal_mode=WAL');
        await db.execute('PRAGMA synchronous=NORMAL'); // safe with WAL, faster on phones
        await db.execute('PRAGMA temp_store=MEMORY');
        await db.execute('PRAGMA cache_size=-32768'); // ~32 MB page cache (desktop uses 128 MB)
        await db.rawQuery('PRAGMA wal_autocheckpoint=1000');
        await db.rawQuery('PRAGMA busy_timeout=10000');
        await db.execute('PRAGMA automatic_index=ON');
        await db.execute('PRAGMA foreign_keys=ON');
      },
      onCreate: (db, version) async {
        await _executeSchema(db);
        await _seedGlAndVat(db);
        await _seedMembershipPlans(db);
        await _seedExpenseCategories(db);
        await DemoStockRepository.seedInto(db); // desktop-style starter stock (Clear Demo removes it)
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        // Reinstalling the schema's triggers is idempotent and also applies
        // the narrow EOD cash-over guard exception to existing v2 databases.
        if (oldVersion < 3) {
          await _repairDesktopObjects(db);
        }
        if (oldVersion < 2) {
          await db.insert(
            'meta',
            {'key': 'input_vat_rate', 'value': '0'},
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      },
    );
    try {
      await db.transaction((txn) => kmeReconcileAllClientDues(txn));
    } catch (_) {
      // Desktop startup reconciliation is best-effort. A malformed legacy
      // client must not prevent the rest of the mobile database opening.
    }
    return db;
  }

  static bool _isSearchObject(String statement) => RegExp(
        r'fts_(?:clients|grn|products|purchases|sales|service)|trg_fts_',
        caseSensitive: false,
      ).hasMatch(statement);

  static bool _isTriggerObject(String statement) => RegExp(
        r'^(?:DROP\s+TRIGGER\s+IF\s+EXISTS|CREATE\s+TRIGGER)',
        caseSensitive: false,
      ).hasMatch(statement);

  /// Executes the core schema in one batch, then installs optional FTS5
  /// objects separately. Some Android SQLite builds do not include FTS5;
  /// search is an enhancement there, while the financial schema must still
  /// open and work. Python schema validation covers the SQL itself.
  Future<void> _executeSchema(Database db) async {
    final schemaSql = await rootBundle.loadString('assets/schema.sql');
    final statements = _splitStatements(schemaSql)
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final batch = db.batch();
    for (final stmt in statements) {
      if (!_isSearchObject(stmt)) batch.execute(stmt);
    }
    await batch.commit(noResult: true);
    await _installSearchObjects(db, statements);
  }

  /// Upgrades older mobile databases without replaying table creation or
  /// seeds. Reinstalling trigger definitions is idempotent and also fixes
  /// historical financial rollup/guard omissions. FTS objects use the same
  /// optional installation path as a fresh install.
  Future<void> _repairDesktopObjects(Database db) async {
    final schemaSql = await rootBundle.loadString('assets/schema.sql');
    final statements = _splitStatements(schemaSql)
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final batch = db.batch();
    for (final stmt in statements) {
      if (_isTriggerObject(stmt) && !_isSearchObject(stmt)) batch.execute(stmt);
    }
    await batch.commit(noResult: true);
    await _installSearchObjects(db, statements);
  }

  Future<void> _installSearchObjects(Database db, List<String> statements) async {
    for (final stmt in statements) {
      if (!_isSearchObject(stmt)) continue;
      final virtual = RegExp(
        r'CREATE\s+VIRTUAL\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?(fts_\w+)',
        caseSensitive: false,
      ).firstMatch(stmt);
      if (virtual != null) {
        try {
          await db.execute(stmt);
        } catch (_) {
          // FTS5 is optional on the device SQLite build.
        }
        continue;
      }
      final upper = stmt.toUpperCase();
      if (upper.startsWith('DROP TRIGGER')) {
        try {
          await db.execute(stmt);
        } catch (_) {
          // Dropping an optional search trigger is best-effort as well.
        }
        continue;
      }
      if (!upper.startsWith('CREATE TRIGGER')) continue;
      final prefix = RegExp(r'trg_fts_(cli|grn|prod|pur|sales|srv)', caseSensitive: false)
          .firstMatch(stmt);
      if (prefix == null) continue;
      final table = switch (prefix.group(1)!.toLowerCase()) {
        'cli' => 'fts_clients',
        'grn' => 'fts_grn',
        'prod' => 'fts_products',
        'pur' => 'fts_purchases',
        'sales' => 'fts_sales',
        'srv' => 'fts_service',
        _ => '',
      };
      if (table.isEmpty) continue;
      final exists = await db.rawQuery(
        "SELECT 1 FROM sqlite_master WHERE type='table' AND name=? LIMIT 1",
        [table],
      );
      if (exists.isEmpty) continue;
      try {
        await db.execute(stmt);
      } catch (_) {
        // Keep the rest of the database usable if this optional index fails.
      }
    }
  }

  /// Mirrors kme.py's `kme_gl_seed()`: idempotently inserts the chart of
  /// accounts into `kme_gl_accounts` and the BD 2026-27 VAT/tax rate table
  /// into `kme_vat_rates` -- both copied verbatim from the desktop
  /// source's `KME_GL_CHART`/`KME_BD_RATES_2026` constants (see
  /// gl_seed_data.dart). Runs once, at DB creation, same as the desktop
  /// app running it on every startup (`INSERT ... WHERE NOT EXISTS`-style
  /// idempotency) -- here it only needs to run at onCreate since a fresh
  /// phone DB has nothing to migrate.
  Future<void> _seedGlAndVat(Database db) async {
    final batch = db.batch();
    for (final row in kGlChart) {
      batch.insert('kme_gl_accounts', {
        'code': row[0],
        'name': row[1],
        'aclass': row[2],
        'normal': row[3],
        'is_system': 1,
        'is_active': 1,
        'notes': row[4],
        'created_at': '',
      });
    }
    batch.insert(
      'meta',
      {'key': 'input_vat_rate', 'value': '0'},
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    for (final row in kVatRates2026) {
      batch.insert('kme_vat_rates', {
        'category': row[0],
        'kind': row[1],
        'rate_pct': double.parse(row[2]),
        'sro_ref': row[3],
        'effective_from': '2026-07-01',
        'is_active': 1,
        'notes': row[4],
      });
    }
    await batch.commit(noResult: true);
  }

  /// Mirrors kme.py's own first-run seed of `kme_membership_plans`
  /// (source ~line 4242-4249): Bronze/Silver/Gold, the exact same
  /// names/rates/validity the desktop app ships with on a fresh DB.
  Future<void> _seedMembershipPlans(Database db) async {
    final count = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM kme_membership_plans')) ?? 0;
    if (count > 0) return;
    final batch = db.batch();
    for (final row in const [
      ['Bronze', 2.0, 365, 'Entry tier - 2% off'],
      ['Silver', 5.0, 365, 'Regular - 5% off'],
      ['Gold', 10.0, 730, 'Premium - 10% off, 2 years'],
    ]) {
      batch.insert('kme_membership_plans', {
        'name': row[0],
        'discount_pct': row[1],
        'discount_amount': 0.0,
        'valid_days': row[2],
        'notes': row[3],
        'is_active': 1,
      });
    }
    await batch.commit(noResult: true);
  }

  /// Seeds `expense_categories` with the same category names kme.py's
  /// own first-run EOD-preset seed writes into that table (source
  /// ~line 4126-4138, `_eod_seed` list). Only the category names are
  /// carried over here, not the EOD-preset scheduling machinery itself
  /// (daily/weekly/monthly cadence, required-at-close flags) -- that is
  /// the audit's "EOD Close & cash count" gap, a separate, larger
  /// feature, not silently rolled into this pass.
  Future<void> _seedExpenseCategories(Database db) async {
    final count = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM expense_categories')) ?? 0;
    if (count > 0) return;
    final batch = db.batch();
    for (final name in kExpenseCategories) {
      batch.insert('expense_categories', {'name': name, 'monthly_budget': 0.0, 'active': 1});
    }
    await batch.commit(noResult: true);
  }

  /// Splits the schema.sql file into individual executable statements.
  /// Strips `-- ...` line comments first (sqflite/sqlite3 execute() takes
  /// one statement at a time, unlike Python's executescript()).
  ///
  /// IMPORTANT: this is NOT a naive split on ';' -- the 9 party_due_rollup
  /// triggers are each a single `CREATE TRIGGER ... BEGIN <stmt>; <stmt>;
  /// ... END;` statement containing several semicolons INSIDE their body,
  /// and several trigger bodies also use CASE ... END expressions. A
  /// plain `.split(';')` would shred those into broken fragments (this
  /// was caught during Phase A verification against a real SQLite
  /// database, not assumed). So this tracks BEGIN/CASE (depth+1) and
  /// END (depth-1) and only treats ';' as a statement boundary while
  /// depth == 0 -- the same algorithm used (and verified) when the
  /// schema.sql file itself was generated from kme.py.
  List<String> _splitStatements(String sql) {
    final noComments = sql
        .split('\n')
        .map((line) {
          final idx = line.indexOf('--');
          return idx >= 0 ? line.substring(0, idx) : line;
        })
        .join('\n');

    final tokenRe = RegExp(r'\bBEGIN\b|\bCASE\b|\bEND\b|;', caseSensitive: false);
    var depth = 0;
    var last = 0;
    final stmts = <String>[];
    for (final m in tokenRe.allMatches(noComments)) {
      final tok = m.group(0)!.toUpperCase();
      if (tok == ';') {
        if (depth == 0) {
          stmts.add(noComments.substring(last, m.start));
          last = m.end;
        }
      } else if (tok == 'BEGIN' || tok == 'CASE') {
        depth++;
      } else if (tok == 'END') {
        depth--;
      }
    }
    final tail = noComments.substring(last).trim();
    if (tail.isNotEmpty) stmts.add(tail);
    return stmts;
  }
}
