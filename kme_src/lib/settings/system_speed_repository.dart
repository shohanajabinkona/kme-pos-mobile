import 'dart:io';

import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';

class SystemSpeedStats {
  final String databasePath;
  final int databaseBytes;
  final int walBytes;
  final int indexCount;
  final String integrity;

  const SystemSpeedStats({
    required this.databasePath,
    required this.databaseBytes,
    required this.walBytes,
    required this.indexCount,
    required this.integrity,
  });
}

class QueryPlanInfo {
  final String label;
  final String detail;

  const QueryPlanInfo(this.label, this.detail);
}

/// Small, real SQLite maintenance surface used by System Speed screen.
class SystemSpeedRepository {
  SystemSpeedRepository({DatabaseHelper? databaseHelper})
      : _helper = databaseHelper ?? DatabaseHelper.instance;

  final DatabaseHelper _helper;

  Future<SystemSpeedStats> stats() async {
    final db = await _helper.database;
    final path = await _helper.databasePath;
    final dbFile = File(path);
    final walFile = File('$path-wal');
    final indexes = await db.rawQuery(
      "SELECT COUNT(*) AS n FROM sqlite_master WHERE type='index' AND name NOT LIKE 'sqlite_%'",
    );
    final integrity = await db.rawQuery('PRAGMA integrity_check');
    final databaseBytes = await dbFile.exists() ? await dbFile.length() : 0;
    final walBytes = await walFile.exists() ? await walFile.length() : 0;
    return SystemSpeedStats(
      databasePath: path,
      databaseBytes: databaseBytes,
      walBytes: walBytes,
      indexCount: Sqflite.firstIntValue(indexes) ?? 0,
      integrity: integrity.isEmpty ? 'unknown' : integrity.first.values.first.toString(),
    );
  }

  Future<String> optimize() async {
    final db = await _helper.database;
    await db.rawQuery('PRAGMA optimize');
    await db.execute('ANALYZE');
    final checkpoint = await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    final busy = checkpoint.isNotEmpty &&
        ((checkpoint.first.values.first as num?)?.toInt() ?? 1) != 0;
    await db.rawQuery('PRAGMA incremental_vacuum(250)');
    if (busy) {
      throw StateError('WAL checkpoint is busy; close other app instances and try again.');
    }
    return 'PRAGMA optimize, ANALYZE, WAL checkpoint and incremental vacuum completed.';
  }

  Future<List<QueryPlanInfo>> checkQueryPlans() async {
    final db = await _helper.database;
    const queries = [
      ('Sales by date', "SELECT * FROM sales WHERE date >= '2026-01-01'"),
      ('Products by code', "SELECT * FROM products WHERE code = 'Audit-Probe'"),
      ('Clients by phone', "SELECT * FROM clients WHERE phone = '01700000000'"),
    ];
    final result = <QueryPlanInfo>[];
    for (final query in queries) {
      final rows = await db.rawQuery('EXPLAIN QUERY PLAN ${query.$2}');
      result.add(QueryPlanInfo(
        query.$1,
        rows.isEmpty ? 'No plan returned' : rows.map((row) => row.values.last.toString()).join(' | '),
      ));
    }
    return result;
  }
}
