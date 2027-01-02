// Cloud sync engine against an in-memory fake of the KME cloud server (same
// push/pull rules as pkg_server/kme_cloud_server.py): deltas, deletes, shared
// settings only, id ranges, offline retry, and trigger install on the REAL schema.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/purchase/grn_repository.dart';
import 'package:kme_pos_mobile/sync/sync_engine.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class FakeServer {
  final List<Map<String, dynamic>> log = [];
  final Set<String> uids = {};
  bool down = false;
  SyncHttp client(int dev) => (method, path, [body]) async {
        if (down) throw const SocketException('offline');
        if (path.startsWith('/api/sync/push')) {
          var got = 0;
          for (final ch in (body!['changes'] as List)) {
            if (!uids.add('${ch['uid']}')) continue;
            log.add({...Map<String, dynamic>.from(ch as Map), 'seq': log.length + 1, 'dev': dev});
            got++;
          }
          return {'accepted': got, 'server_seq': log.length};
        }
        final q = Uri.parse(path).queryParameters;
        final since = int.parse(q['since']!), limit = int.parse(q['limit']!);
        final rows = log.where((c) => (c['seq'] as int) > since && c['dev'] != dev).take(limit).toList();
        final top = log.length;
        var next = rows.isEmpty ? top : rows.last['seq'] as int;
        if (rows.isNotEmpty && !log.any((c) => (c['seq'] as int) > next && c['dev'] != dev)) next = top;
        return {'changes': rows, 'next': next, 'head': top};
      };
}

Future<Database> mini(String path) async {
  final db = await databaseFactoryFfi.openDatabase(path);
  await db.execute('CREATE TABLE products (code TEXT PRIMARY KEY, name TEXT, stock REAL DEFAULT 0)');
  await db.execute('CREATE TABLE clients (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, due_amount REAL DEFAULT 0)');
  await db.execute('CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT)');
  await db.execute('CREATE TABLE sys_security (id INTEGER PRIMARY KEY, license_key TEXT)');
  return db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmesy');
  DatabaseHelper.testPath = '${tmp.path}/real.db';

  test('two counters through a fake server', () async {
    final problems = <String>[];
    void check(bool ok, String w) {
      if (!ok) problems.add(w);
      print('${ok ? "OK  " : "FAIL"} $w');
    }

    final eng = CloudSyncEngine.forTest();
    final srv = FakeServer();
    final a = await mini('${tmp.path}/a.db'), b = await mini('${tmp.path}/b.db');
    await eng.install(a, 1);
    await eng.install(b, 2);
    final ha = srv.client(1), hb = srv.client(2);
    Future<void> sync(Database d, SyncHttp h) async {
      await eng.pushOnce(d, h);
      await eng.pullOnce(d, h);
    }

    Future<num> stock(Database d, String c) async => (await d.rawQuery('SELECT stock FROM products WHERE code=?', [c])).first['stock'] as num;

    await a.insert('products', {'code': 'P1', 'name': 'Widget', 'stock': 10});
    check(await eng.pending(a) == 1, 'insert queued in A outbox');
    await sync(a, ha);
    check(await eng.pending(a) == 0, 'A outbox empty after push');
    await sync(b, hb);
    check(await stock(b, 'P1') == 10, 'B received product P1 stock 10');
    check(await eng.pending(b) == 0, 'B pull did not re-queue what it applied');

    // concurrent sales: deltas, not overwrites
    await a.rawUpdate("UPDATE products SET stock=stock-3 WHERE code='P1'");
    await b.rawUpdate("UPDATE products SET stock=stock-2 WHERE code='P1'");
    await sync(a, ha);
    await sync(b, hb);
    await sync(a, ha);
    check(await stock(a, 'P1') == 5 && await stock(b, 'P1') == 5, 'both counters sold at once: 10-3-2 = 5 on both');

    // name change is a normal (non-counter) column: last write wins
    await b.rawUpdate("UPDATE products SET name='Widget Pro' WHERE code='P1'");
    await sync(b, hb);
    await sync(a, ha);
    check((await a.rawQuery("SELECT name FROM products WHERE code='P1'")).first['name'] == 'Widget Pro', 'name update reached A');

    // id ranges
    final id = await b.insert('clients', {'name': 'Rahim', 'due_amount': 100});
    check(id > 2 * kIdRange, 'counter 2 ids start above 2e9 (got $id)');
    await sync(b, hb);
    await sync(a, ha);
    check((await a.rawQuery('SELECT due_amount d FROM clients WHERE id=?', [id])).first['d'] == 100, 'client created on B appears on A with the same id');
    await a.rawUpdate('UPDATE clients SET due_amount=due_amount+50 WHERE id=?', [id]);
    await b.rawUpdate('UPDATE clients SET due_amount=due_amount+25 WHERE id=?', [id]);
    await sync(a, ha);
    await sync(b, hb);
    await sync(a, ha);
    check((await a.rawQuery('SELECT due_amount d FROM clients WHERE id=?', [id])).first['d'] == 175 && (await b.rawQuery('SELECT due_amount d FROM clients WHERE id=?', [id])).first['d'] == 175, 'customer due moves by deltas: 100+50+25 = 175 both');

    // delete
    await a.delete('products', where: 'code=?', whereArgs: ['P1']);
    await sync(a, ha);
    await sync(b, hb);
    check((await b.query('products')).isEmpty, 'delete on A removed it on B');

    // meta: shared settings only
    await a.insert('meta', {'key': 'company_name', 'value': 'KME'});
    await a.insert('meta', {'key': 'printer_name', 'value': 'HP'});
    await a.insert('meta', {'key': 'cloud_token', 'value': 'SECRET'});
    await sync(a, ha);
    await sync(b, hb);
    final mk = (await b.query('meta')).map((e) => e['key']).toSet();
    check(mk.contains('company_name') && !mk.contains('printer_name') && !mk.contains('cloud_token'), 'only shared settings sync (company_name yes; printer, cloud_token never)');

    // local-only tables are not tracked
    await a.insert('sys_security', {'id': 1, 'license_key': 'LIC'});
    check(await eng.pending(a) == 0, 'licence table is never queued');

    // offline: nothing lost, retry works, no duplicates
    await a.insert('products', {'code': 'P2', 'name': 'Offline Item', 'stock': 4});
    srv.down = true;
    var failed = false;
    try { await eng.pushOnce(a, ha); } on SocketException { failed = true; }
    check(failed && await eng.pending(a) == 1, 'offline push fails and keeps the change queued');
    srv.down = false;
    await sync(a, ha);
    await sync(a, ha); // a second push must not duplicate
    await sync(b, hb);
    check(await stock(b, 'P2') == 4 && srv.log.where((c) => c['pk'] == '["P2"]').length == 1, 'after reconnect B has P2 once');

    // snapshot for the first counter
    final n = await eng.snapshotToOutbox(a);
    check(n >= 2 && await eng.pending(a) == n, 'snapshot queued $n existing rows');
    await eng.uninstall(a);
    await a.insert('products', {'code': 'P9', 'name': 'x', 'stock': 1});
    check(await eng.pending(a) == n, 'after uninstall nothing new is queued');
    expect(problems, isEmpty, reason: problems.join('; '));
  });

  test('triggers install on the REAL schema and queue a real GRN', () async {
    final problems = <String>[];
    void check(bool ok, String w) {
      if (!ok) problems.add(w);
      print('${ok ? "OK  " : "FAIL"} $w');
    }

    final db = await DatabaseHelper.instance.database;
    final eng = CloudSyncEngine.forTest();
    await eng.install(db, 3);
    final tables = await eng.syncTables(db);
    check(tables.length > 40, 'real schema: ${tables.length} tables tracked');
    final trg = Sqflite.firstIntValue(await db.rawQuery("SELECT COUNT(*) FROM sqlite_master WHERE type='trigger' AND name LIKE '\\_sync\\_trg\\_%' ESCAPE '\\'"))!;
    check(trg == tables.length * 3, 'three triggers per table ($trg)');
    check(Sqflite.firstIntValue(await db.rawQuery("SELECT COUNT(*) FROM sqlite_sequence WHERE name='grn_header' AND seq>=3000000000")) == 1, 'counter 3 claimed id range for grn_header');
    final before = await eng.pending(db);
    await GrnRepository().save(
      vendorName: 'SyncV', vendorPhone: '', invoiceNo: 'S1', challanNo: '',
      lines: const [GrnCartLine(code: 'SY-1', name: 'Sync Item', qty: 5, rate: 10)],
      discount: 0, paidAmount: 20, payMethod: 'Cash',
    );
    final after = await eng.pending(db);
    check(after > before + 5, 'a GRN queued ${after - before} changes');
    final tb = (await db.rawQuery("SELECT DISTINCT tbl FROM _sync_outbox")).map((e) => e['tbl']).toSet();
    check(tb.containsAll({'grn_header', 'grn_items', 'product_batches', 'grn_payments', 'vendors'}), 'GRN, items, batch, payment and vendor changes queued: $tb');
    final d = (await db.rawQuery("SELECT delta FROM _sync_outbox WHERE tbl='products' AND op='U' AND delta IS NOT NULL ORDER BY seq DESC LIMIT 1"));
    check(d.isNotEmpty && '${d.first['delta']}'.contains('stock'), 'product stock change carries a delta');
    expect(problems, isEmpty, reason: problems.join('; '));
    await db.close();
  });
}
