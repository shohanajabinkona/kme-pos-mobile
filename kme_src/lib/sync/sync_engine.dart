import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';
import '../tools/tools_screens.dart' show CloudCfg, CloudSyncRepository;

/// Same wire protocol as the desktop `kme_cloud_sync.py` (v7.69): SQLite triggers
/// queue every insert/update/delete into `_sync_outbox`; a timer pushes the queue
/// to the server and pulls the other counters' changes. Stock, batch qty, customer
/// due and vendor payable travel as DELTAS so two counters never overwrite each other.
/// Each counter's AUTOINCREMENT ids start at device_no * 1e9, so offline records never collide.
typedef SyncHttp = Future<Map<String, dynamic>> Function(String method, String path, [Map<String, dynamic>? body]);

const kIdRange = 1000000000;

const kSkipTables = {
  'sys_security', 'kme_ledger_removed', 'kme_partitions', 'kme_webhook_log', 'kme_wa_log', 'kme_sms_log', 'cash_channel_daily', 'cogs_daily',
  'daily_summary_cache', 'daily_summary_rollup', 'monthly_summary_rollup', 'party_due_rollup', 'fin_daily', 'fin_snapshot', 'eod_drafts', 'eod_fix_logs', 'barcode_scans',
};
const kMetaSyncKeys = {
  'company_name', 'company_address', 'company_mobile', 'company_note', 'company_tagline', 'company_logo_v1', 'invoice_footer_text', 'invoice_terms',
  'input_vat_rate', 'low_stock_alert', 'admin_pass_salt', 'admin_password_hash',
};
const kMetaSyncPrefixes = ['company_', 'invoice_', 'receipt_', 'vat_', 'tax_', 'bin_', 'loyalty_', 'points_', 'pay_methods_list'];
const kCounterCols = {
  'products': ['stock'],
  'product_batches': ['qty_remaining'],
  'kme_wh_stock': ['qty'],
  'clients': ['due_amount'],
  'vendors': ['due_payable'],
  'amc_contracts': ['visits_done'],
};

class SyncTable {
  final String name;
  final List<String> cols, pk;
  final bool auto;
  const SyncTable(this.name, this.cols, this.pk, this.auto);
}

class SyncStatus {
  final String state; // off | online | offline | error
  final String lastError, lastOk;
  final int pushed, pulled, pending;
  final List<String> negStock;
  const SyncStatus({this.state = 'off', this.lastError = '', this.lastOk = '', this.pushed = 0, this.pulled = 0, this.pending = 0, this.negStock = const []});
  SyncStatus copy({String? state, String? lastError, String? lastOk, int? pushed, int? pulled, int? pending, List<String>? negStock}) => SyncStatus(
      state: state ?? this.state, lastError: lastError ?? this.lastError, lastOk: lastOk ?? this.lastOk, pushed: pushed ?? this.pushed,
      pulled: pulled ?? this.pulled, pending: pending ?? this.pending, negStock: negStock ?? this.negStock);
}

String _q(String n) => '"${n.replaceAll('"', '""')}"';

class CloudSyncEngine {
  CloudSyncEngine._();
  static final CloudSyncEngine instance = CloudSyncEngine._();
  CloudSyncEngine.forTest();

  final ValueNotifier<SyncStatus> status = ValueNotifier(const SyncStatus());
  Timer? _timer;
  bool _busy = false;
  Duration interval = const Duration(seconds: 10);

  static String _metaCond(String p) {
    final col = p.isEmpty ? '"key"' : '$p.key';
    String lit(String v) => "'${v.replaceAll("'", "''")}'";
    final keys = (kMetaSyncKeys.toList()..sort()).map(lit).join(',');
    final likes = kMetaSyncPrefixes.map((x) => "$col LIKE ${lit('${x.replaceAll('_', r'\_')}%')} ESCAPE '\\'").join(' OR ');
    return '($col IN ($keys) OR $likes)';
  }

  Future<List<SyncTable>> syncTables(DatabaseExecutor db) async {
    final out = <SyncTable>[];
    for (final r in await db.rawQuery("SELECT name, sql FROM sqlite_master WHERE type='table'")) {
      final t = '${r['name']}';
      final sql = '${r['sql'] ?? ''}';
      if (t.startsWith('fts_') || t.startsWith('sqlite_') || t.startsWith('_sync') || kSkipTables.contains(t) || sql.isEmpty) continue;
      if (sql.toUpperCase().contains('VIRTUAL')) continue;
      final info = await db.rawQuery('PRAGMA table_info(${_q(t)})');
      final pkRows = info.where((x) => ((x['pk'] as num?) ?? 0) > 0).toList()..sort((a, b) => (a['pk'] as num).compareTo(b['pk'] as num));
      if (pkRows.isEmpty) continue;
      out.add(SyncTable(t, [for (final x in info) '${x['name']}'], [for (final x in pkRows) '${x['name']}'], sql.toUpperCase().contains('AUTOINCREMENT')));
    }
    return out;
  }

  /// Creates queue tables + triggers (safe to run at every start) and claims this counter's id range.
  Future<void> install(Database db, int deviceNo) async {
    await db.transaction((c) async {
      await c.execute('CREATE TABLE IF NOT EXISTS _sync_outbox (seq INTEGER PRIMARY KEY AUTOINCREMENT, uid TEXT NOT NULL, tbl TEXT NOT NULL, pk TEXT NOT NULL, op TEXT NOT NULL, row TEXT, delta TEXT, ts TEXT)');
      await c.execute('CREATE TABLE IF NOT EXISTS _sync_state (k TEXT PRIMARY KEY, v TEXT)');
      await c.execute("INSERT OR IGNORE INTO _sync_state (k, v) VALUES ('applying','0')");
      await c.execute("INSERT OR IGNORE INTO _sync_state (k, v) VALUES ('pulled_seq','0')");
      await c.execute("UPDATE _sync_state SET v='0' WHERE k='applying'");
      for (final r in await c.rawQuery("SELECT name FROM sqlite_master WHERE type='trigger' AND name LIKE '\\_sync\\_trg\\_%' ESCAPE '\\'")) {
        await c.execute('DROP TRIGGER IF EXISTS ${_q('${r['name']}')}');
      }
      const when = "(SELECT v FROM _sync_state WHERE k='applying')='0'";
      const ts = "strftime('%Y-%m-%d %H:%M:%f','now','localtime')";
      const uid = 'lower(hex(randomblob(16)))';
      final tables = await syncTables(c);
      for (final t in tables) {
        final wh = t.name != 'meta' ? when : '$when AND {p}';
        String obj(String prefix) => 'json_object(${t.cols.map((x) => "'$x',$prefix.${_q(x)}").join(',')})';
        String pkj(String prefix) => 'json_array(${t.pk.map((x) => '$prefix.${_q(x)}').join(',')})';
        final cc = [for (final x in (kCounterCols[t.name] ?? const <String>[])) if (t.cols.contains(x)) x];
        final delta = cc.isEmpty ? 'NULL' : 'json_object(${cc.map((x) => "'$x',(COALESCE(NEW.${_q(x)},0)-COALESCE(OLD.${_q(x)},0))").join(',')})';
        final changed = t.cols.map((x) => 'NEW.${_q(x)} IS NOT OLD.${_q(x)}').join(' OR ');
        String w(String p) => wh.replaceAll('{p}', _metaCond(p));
        await c.execute("CREATE TRIGGER _sync_trg_${t.name}_i AFTER INSERT ON ${_q(t.name)} WHEN ${w('NEW')} BEGIN INSERT INTO _sync_outbox (uid,tbl,pk,op,row,ts) VALUES ($uid,'${t.name}',${pkj('NEW')},'I',${obj('NEW')},$ts); END");
        await c.execute("CREATE TRIGGER _sync_trg_${t.name}_u AFTER UPDATE ON ${_q(t.name)} WHEN ${w('NEW')} AND ($changed) BEGIN INSERT INTO _sync_outbox (uid,tbl,pk,op,row,delta,ts) VALUES ($uid,'${t.name}',${pkj('NEW')},'U',${obj('NEW')},$delta,$ts); END");
        await c.execute("CREATE TRIGGER _sync_trg_${t.name}_d AFTER DELETE ON ${_q(t.name)} WHEN ${w('OLD')} BEGIN INSERT INTO _sync_outbox (uid,tbl,pk,op,row,ts) VALUES ($uid,'${t.name}',${pkj('OLD')},'D',NULL,$ts); END");
      }
      if (deviceNo > 1) {
        final base = deviceNo * kIdRange;
        for (final t in tables.where((t) => t.auto)) {
          final r = await c.rawQuery('SELECT seq FROM sqlite_sequence WHERE name=?', [t.name]);
          if (r.isEmpty) {
            await c.rawInsert('INSERT INTO sqlite_sequence (name, seq) VALUES (?,?)', [t.name, base]);
          } else if (((r.first['seq'] as num?) ?? 0) < base) {
            await c.rawUpdate('UPDATE sqlite_sequence SET seq=? WHERE name=?', [base, t.name]);
          }
        }
      }
    });
  }

  Future<void> uninstall(Database db) async {
    await db.transaction((c) async {
      for (final r in await c.rawQuery("SELECT name FROM sqlite_master WHERE type='trigger' AND name LIKE '\\_sync\\_trg\\_%' ESCAPE '\\'")) {
        await c.execute('DROP TRIGGER IF EXISTS ${_q('${r['name']}')}');
      }
    });
  }

  /// FIRST counter only: queue every existing row once so the server (and later counters) get the full data.
  Future<int> snapshotToOutbox(Database db) async {
    var n = 0;
    await db.transaction((c) async {
      await c.execute("UPDATE _sync_state SET v='1' WHERE k='applying'");
      for (final t in await syncTables(c)) {
        final obj = 'json_object(${t.cols.map((x) => "'$x',${_q(x)}").join(',')})';
        final pkj = 'json_array(${t.pk.map(_q).join(',')})';
        final flt = t.name == 'meta' ? ' WHERE ${_metaCond('')}' : '';
        n += await c.rawUpdate(
            "INSERT INTO _sync_outbox (uid,tbl,pk,op,row,ts) SELECT 'snap-${t.name}-'||lower(hex(randomblob(8))),'${t.name}',$pkj,'I',$obj,strftime('%Y-%m-%d %H:%M:%f','now','localtime') FROM ${_q(t.name)}$flt");
      }
      await c.execute("UPDATE _sync_state SET v='0' WHERE k='applying'");
    });
    return n;
  }

  Future<int> pending(Database db) async => Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM _sync_outbox')) ?? 0;

  Future<int> pushOnce(Database db, SyncHttp http, {int batch = 500}) async {
    var sent = 0;
    while (true) {
      final rows = await db.rawQuery('SELECT seq, uid, tbl, pk, op, row, delta, ts FROM _sync_outbox ORDER BY seq LIMIT ?', [batch]);
      if (rows.isEmpty) break;
      final payload = [for (final r in rows) {'uid': r['uid'], 'tbl': r['tbl'], 'pk': r['pk'], 'op': r['op'], 'row': r['row'], 'delta': r['delta'], 'ts': r['ts']}];
      await http('POST', '/api/sync/push', {'changes': payload});
      await db.rawDelete('DELETE FROM _sync_outbox WHERE seq<=?', [rows.last['seq']]);
      sent += rows.length;
    }
    return sent;
  }

  Future<void> _apply(DatabaseExecutor c, Map ch, Map<String, SyncTable> meta) async {
    final tbl = '${ch['tbl']}', op = '${ch['op']}';
    final t = meta[tbl];
    if (t == null) return;
    final pkv = jsonDecode('${ch['pk']}') as List;
    final where = t.pk.map((k) => '${_q(k)}=?').join(' AND ');
    if (op == 'D') {
      await c.rawDelete('DELETE FROM ${_q(tbl)} WHERE $where', pkv);
      return;
    }
    final row = Map<String, dynamic>.from(jsonDecode('${ch['row'] ?? '{}'}') as Map);
    final delta = ch['delta'] == null ? <String, dynamic>{} : Map<String, dynamic>.from(jsonDecode('${ch['delta']}') as Map);
    final cc = [for (final x in (kCounterCols[tbl] ?? const <String>[])) if (t.cols.contains(x)) x];
    final exists = await c.rawQuery('SELECT 1 FROM ${_q(tbl)} WHERE $where', pkv);
    final use = {for (final e in row.entries) if (t.cols.contains(e.key)) e.key: e.value};
    if (exists.isEmpty) {
      final names = use.keys.toList();
      await c.rawInsert('INSERT OR REPLACE INTO ${_q(tbl)} (${names.map(_q).join(',')}) VALUES (${names.map((_) => '?').join(',')})', [for (final k in names) use[k]]);
      return;
    }
    final sets = <String>[], args = <Object?>[];
    for (final e in use.entries) {
      if (t.pk.contains(e.key)) continue;
      if (cc.contains(e.key)) {
        if (op == 'U' && delta.containsKey(e.key)) {
          sets.add('${_q(e.key)}=COALESCE(${_q(e.key)},0)+?');
          args.add((delta[e.key] as num).toDouble());
        }
        continue; // 'I' on an existing row: keep our own counter value
      }
      sets.add('${_q(e.key)}=?');
      args.add(e.value);
    }
    if (sets.isNotEmpty) await c.rawUpdate('UPDATE ${_q(tbl)} SET ${sets.join(', ')} WHERE $where', [...args, ...pkv]);
  }

  /// Returns (changes applied, tables touched).
  Future<(int, Set<String>)> pullOnce(Database db, SyncHttp http, {int limit = 1000}) async {
    var total = 0;
    final touched = <String>{};
    final meta = {for (final t in await syncTables(db)) t.name: t};
    var lastErr = '';
    while (true) {
      final since = int.parse('${(await db.rawQuery("SELECT v FROM _sync_state WHERE k='pulled_seq'")).first['v']}');
      final res = await http('GET', '/api/sync/pull?since=$since&limit=$limit');
      final chs = (res['changes'] as List?) ?? const [];
      await db.transaction((c) async {
        await c.execute("UPDATE _sync_state SET v='1' WHERE k='applying'");
        final guards = <Map<String, Object?>>[];
        if (chs.isNotEmpty) {
          // remote changes were validated where they happened; lift the local guards for this one transaction
          guards.addAll(await c.rawQuery("SELECT name, sql FROM sqlite_master WHERE type='trigger' AND name LIKE 'kme\\_guard\\_%' ESCAPE '\\'"));
          for (final g in guards) {
            await c.execute('DROP TRIGGER IF EXISTS ${_q('${g['name']}')}');
          }
        }
        for (final ch in chs) {
          try {
            await _apply(c, ch as Map, meta);
            touched.add('${ch['tbl']}');
          } catch (e) {
            lastErr = 'apply ${ch['tbl']}: $e';
          }
        }
        for (final g in guards) {
          await c.execute('${g['sql']}');
        }
        await c.rawUpdate("UPDATE _sync_state SET v=? WHERE k='pulled_seq'", ['${res['next'] ?? since}']);
        await c.execute("UPDATE _sync_state SET v='0' WHERE k='applying'");
      });
      total += chs.length;
      if (chs.length < limit) break;
    }
    if (lastErr.isNotEmpty) status.value = status.value.copy(lastError: lastErr);
    if (touched.contains('products')) {
      status.value = status.value.copy(negStock: [for (final r in await db.rawQuery('SELECT code, name, stock FROM products WHERE stock < -0.0001')) '${r['code']} ${r['name']} (${r['stock']})']);
    }
    return (total, touched);
  }

  SyncHttp _defaultHttp(CloudCfg cfg) {
    final repo = CloudSyncRepository();
    return (m, p, [b]) => repo.request(cfg, m, p, body: b);
  }

  /// One push+pull round. Returns (pushed, pulled).
  Future<(int, int)> syncNow({SyncHttp? http, Database? database}) async {
    final db = database ?? await DatabaseHelper.instance.database;
    final h = http ?? _defaultHttp(await CloudSyncRepository().load());
    final p = await pushOnce(db, h);
    final (n, _) = await pullOnce(db, h);
    final s = status.value;
    status.value = s.copy(pushed: s.pushed + p, pulled: s.pulled + n, lastOk: DateTime.now().toIso8601String().substring(0, 19).replaceFirst('T', ' '), lastError: '', pending: await pending(db));
    return (p, n);
  }

  Future<void> _tick() async {
    if (_busy) return;
    _busy = true;
    try {
      final cfg = await CloudSyncRepository().load();
      if (!(cfg.enabled && cfg.registered)) {
        status.value = status.value.copy(state: 'off');
        return;
      }
      await syncNow();
      status.value = status.value.copy(state: 'online');
    } on SocketException {
      status.value = status.value.copy(state: 'offline', lastError: 'সার্ভারের সাথে যোগাযোগ নেই (বিক্রি চলবে, পরে মিলবে)');
    } on TimeoutException {
      status.value = status.value.copy(state: 'offline', lastError: 'সার্ভারের সাথে যোগাযোগ নেই (বিক্রি চলবে, পরে মিলবে)');
    } on HandshakeException {
      status.value = status.value.copy(state: 'error', lastError: 'সার্ভারের HTTPS সার্টিফিকেট ঠিক নেই');
    } catch (e) {
      status.value = status.value.copy(state: 'error', lastError: '$e'.length > 200 ? '$e'.substring(0, 200) : '$e');
    } finally {
      try {
        status.value = status.value.copy(pending: await pending(await DatabaseHelper.instance.database));
      } catch (_) {}
      _busy = false;
    }
  }

  /// Called after the database is ready and when the person switches sync on. Does nothing unless configured + enabled.
  Future<bool> start() async {
    final cfg = await CloudSyncRepository().load();
    if (!(cfg.enabled && cfg.registered)) {
      stop();
      return false;
    }
    final db = await DatabaseHelper.instance.database;
    await install(db, int.tryParse(cfg.device) ?? 1);
    _timer?.cancel();
    _timer = Timer.periodic(interval, (_) => _tick());
    _tick();
    return true;
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    status.value = status.value.copy(state: 'off');
  }
}
