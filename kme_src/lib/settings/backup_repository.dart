import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';

/// A user-facing backup/restore error. The UI shows this text directly;
/// unexpected SQLite/plugin errors are wrapped with the same prefix.
class BackupException implements Exception {
  final String message;
  const BackupException(this.message);

  @override
  String toString() => message;
}

class BackupFileInfo {
  final String path;
  final int sizeBytes;
  final DateTime modified;

  const BackupFileInfo(this.path, this.sizeBytes, this.modified);

  String get name => p.basename(path);
}

class RestoreResult {
  final String databasePath;
  final String safetyCopyPath;

  const RestoreResult(this.databasePath, this.safetyCopyPath);
}

/// SQLite backup and restore operations for the phone database.
///
/// A live SQLite database must not be copied with [File.copy] while its WAL
/// is active. These operations use SQLite's `VACUUM INTO` online snapshot
/// operation, validate the resulting file in a second connection, and only
/// then publish it. Restore also takes a separate pre-restore snapshot and
/// reopens the replacement database before reporting success.
class BackupRepository {
  BackupRepository({
    DatabaseHelper? databaseHelper,
    DatabaseFactory? databaseFactory,
    String? backupDirectory,
  })  : _helper = databaseHelper ?? DatabaseHelper.instance,
        _factory = databaseFactory,
        _backupDirectory = backupDirectory;

  final DatabaseHelper _helper;
  final DatabaseFactory? _factory;
  final String? _backupDirectory;

  DatabaseFactory get _dbFactory => _factory ?? databaseFactory;

  Future<String> get liveDatabasePath => _helper.databasePath;

  Future<String> get defaultBackupDirectory async {
    if (_backupDirectory != null) return _backupDirectory;
    final documents = await getApplicationDocumentsDirectory();
    return p.join(documents.path, 'kme_backups');
  }

  static String _stamp(DateTime value) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${value.year}${two(value.month)}${two(value.day)}_'
        '${two(value.hour)}${two(value.minute)}${two(value.second)}_'
        '${value.microsecondsSinceEpoch % 1000000}';
  }

  static String _sqlString(String value) => "'${value.replaceAll("'", "''")}'";

  static String _identifier(String value) => '"${value.replaceAll('"', '""')}"';

  Future<void> _deleteIfExists(String path) async {
    final file = File(path);
    if (await file.exists()) await file.delete();
  }

  Future<void> _cleanup(String path) async {
    for (final suffix in ['', '-wal', '-shm', '-journal']) {
      try {
        await _deleteIfExists(path + suffix);
      } catch (_) {
        // Cleanup is best-effort; the original operation error is more useful.
      }
    }
  }

  Future<void> _vacuumInto(Database source, String destination) async {
    await _deleteIfExists(destination);
    // VACUUM INTO creates a consistent, standalone SQLite file, including
    // committed WAL contents. It cannot overwrite an existing destination.
    await source.rawQuery('VACUUM INTO ${_sqlString(destination)}');
  }

  static const Map<String, Set<String>> _requiredSchema = {
    'products': {'code', 'name', 'price', 'purchase_price', 'stock'},
    'sales': {'id', 'bill_no', 'date', 'total', 'paid_amount', 'due_amount'},
    'meta': {'key', 'value'},
    'sys_security': {'id', 'license_key'},
  };

  /// Validate a standalone file without changing it. In particular, this
  /// opens the file read-only and performs real queries, not just a size or
  /// file-extension check.
  Future<Map<String, int>> inspectDatabase(String path) async {
    final file = File(path);
    if (!await file.exists() || await file.length() == 0) {
      throw const BackupException('Database file is missing or empty.');
    }
    Database? db;
    try {
      db = await _dbFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(readOnly: true),
      );
      final integrity = await db.rawQuery('PRAGMA integrity_check');
      final integrityValues = integrity.map((row) => row.values.first.toString()).toList();
      if (integrityValues.length != 1 || integrityValues.single != 'ok') {
        throw const BackupException('Database integrity check failed.');
      }
      for (final entry in _requiredSchema.entries) {
        final table = entry.key;
        final columns = await db.rawQuery('PRAGMA table_info(${ _identifier(table) })');
        final actual = columns.map((row) => row['name'].toString()).toSet();
        final missing = entry.value.difference(actual);
        if (missing.isNotEmpty) {
          throw BackupException('Not a compatible KME database: $table '
              '(missing ${missing.join(', ')}).');
        }
      }
      final counts = <String, int>{};
      for (final table in _requiredSchema.keys) {
        final rows = await db.rawQuery('SELECT COUNT(*) AS n FROM ${ _identifier(table) }');
        counts[table] = Sqflite.firstIntValue(rows) ?? 0;
      }
      return counts;
    } on BackupException {
      rethrow;
    } catch (e) {
      throw BackupException('Database could not be read: $e');
    } finally {
      if (db != null) await db.close();
    }
  }

  Future<void> _validateOpenDatabase(Database db) async {
    final integrity = await db.rawQuery('PRAGMA integrity_check');
    final values = integrity.map((row) => row.values.first.toString()).toList();
    if (values.length != 1 || values.single != 'ok') {
      throw const BackupException('Restored database integrity check failed.');
    }
    for (final entry in _requiredSchema.entries) {
      final columns = await db.rawQuery('PRAGMA table_info(${ _identifier(entry.key) })');
      final actual = columns.map((row) => row['name'].toString()).toSet();
      if (entry.value.difference(actual).isNotEmpty) {
        throw BackupException('Restored database is missing required columns in ${entry.key}.');
      }
      // A real read-back query is intentional: a file can exist and still be
      // unusable because of a damaged schema or an incorrect replace.
      await db.rawQuery('SELECT COUNT(*) AS n FROM ${ _identifier(entry.key) }');
    }
  }

  Future<String> _publishSnapshot(
    Database source,
    String directory,
    String prefix,
  ) async {
    await Directory(directory).create(recursive: true);
    final stamp = _stamp(DateTime.now());
    final staging = p.join(directory, '.${prefix}_$stamp.sqlite-stage');
    final destination = p.join(directory, '${prefix}_$stamp.db');
    try {
      await _vacuumInto(source, staging);
      await inspectDatabase(staging);
      await File(staging).rename(destination);
      // Verify the published path too, rather than assuming rename preserved
      // a readable database.
      await inspectDatabase(destination);
      return destination;
    } finally {
      await _cleanup(staging);
    }
  }

  /// Create and verify a new backup. Files are never overwritten, so an
  /// earlier known-good backup remains available if a later operation fails.
  Future<String> createBackup() async {
    final directory = await defaultBackupDirectory;
    final db = await _helper.database;
    try {
      return await _publishSnapshot(db, directory, 'kme_pos_backup');
    } on BackupException {
      rethrow;
    } catch (e) {
      throw BackupException('Backup failed: $e');
    }
  }

  Future<List<BackupFileInfo>> listBackups() async {
    final directory = Directory(await defaultBackupDirectory);
    if (!await directory.exists()) return const [];
    final files = await directory
        .list()
        .where((entity) =>
            entity is File && p.basename(entity.path).startsWith('kme_pos_backup_') &&
            entity.path.toLowerCase().endsWith('.db'))
        .toList();
    final result = <BackupFileInfo>[];
    for (final entity in files) {
      final file = entity as File;
      final stat = await file.stat();
      result.add(BackupFileInfo(file.path, stat.size, stat.modified));
    }
    result.sort((a, b) => b.modified.compareTo(a.modified));
    return result;
  }

  Future<String> _prepareZip(String zipPath) async {
    final temp = await Directory.systemTemp.createTemp('kme_restore_');
    try {
      final bytes = await File(zipPath).readAsBytes();
      final archive = ZipDecoder().decodeBytes(bytes);
      final entries = archive.files
          .where((entry) => entry.isFile && entry.name.toLowerCase().endsWith('.db'))
          .toList();
      if (entries.length != 1) {
        throw const BackupException('ZIP-এর ভেতরে ঠিক একটি .db file থাকতে হবে।');
      }
      final content = entries.single.content;
      if (content is! List<int>) {
        throw const BackupException('ZIP-এর database file পড়া যায়নি।');
      }
      // Never use the ZIP entry name as a path: zip-slip and accidental
      // overwrite are both prevented by writing our own temporary name.
      final target = p.join(temp.path, 'restore.db');
      await File(target).writeAsBytes(content, flush: true);
      return target;
    } on BackupException {
      await temp.delete(recursive: true);
      rethrow;
    } catch (e) {
      await temp.delete(recursive: true);
      throw BackupException('ZIP file could not be read: $e');
    }
  }

  Future<String> _canonicalPath(String path) async {
    try {
      return await File(path).resolveSymbolicLinks();
    } catch (_) {
      return p.absolute(path);
    }
  }

  Future<String> _snapshotSourceFile(String source, String staging) async {
    await inspectDatabase(source);
    Database? db;
    try {
      db = await _dbFactory.openDatabase(
        source,
        options: OpenDatabaseOptions(readOnly: true),
      );
      await _vacuumInto(db, staging);
    } finally {
      if (db != null) await db.close();
    }
    await inspectDatabase(staging);
    return staging;
  }

  /// Restore a .db or a ZIP containing exactly one .db file.
  ///
  /// The current database is snapshotted first. After the replacement has
  /// been opened and read back successfully, the caller should restart the
  /// app so no screen retains a connection to the old database.
  Future<RestoreResult> restoreFromFile(String sourcePath) async {
    String? temporaryDirectory;
    String? staging;
    String? retired;
    var liveClosed = false;
    var liveMoved = false;
    var restoreCommitted = false;
    try {
      final lower = sourcePath.toLowerCase();
      if (!lower.endsWith('.db') && !lower.endsWith('.zip')) {
        throw const BackupException('Choose a .db backup or a .zip containing one .db file.');
      }
      if (!await File(sourcePath).exists()) {
        throw const BackupException('Selected backup file was not found.');
      }
      // A picked path may be a symlink. Resolve it so the live DB cannot be
      // selected indirectly under another name.
      final selectedPath = await _canonicalPath(sourcePath);
      final selectedExists = await File(selectedPath).exists();
      String source = selectedPath;
      if (lower.endsWith('.zip')) {
        final prepared = await _prepareZip(sourcePath);
        source = prepared;
        temporaryDirectory = p.dirname(prepared);
      }
      final livePath = await _helper.databasePath;
      final canonicalLivePath = await _canonicalPath(livePath);
      if (p.equals(p.absolute(source), p.absolute(canonicalLivePath))) {
        throw const BackupException('Choose a backup, not the live database.');
      }
      // Validate the selected input before touching the live database.
      await inspectDatabase(source);
      final liveDirectory = p.dirname(livePath);
      await Directory(liveDirectory).create(recursive: true);
      final stamp = _stamp(DateTime.now());
      staging = p.join(liveDirectory, '.kme_restore_$stamp.sqlite-stage');
      await _snapshotSourceFile(source, staging);

      final backupDirectory = await defaultBackupDirectory;
      final liveDb = await _helper.database;
      final safetyCopy = await _publishSnapshot(
        liveDb,
        backupDirectory,
        'pre_restore',
      );

      // A successful checkpoint is mandatory before removing WAL sidecars.
      final checkpoint = await liveDb.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      if (checkpoint.isNotEmpty && (checkpoint.first.values.first as num?)?.toInt() != 0) {
        throw const BackupException('Database is in use; close other app instances before restore.');
      }
      await _helper.close();
      liveClosed = true;
      for (final suffix in ['-wal', '-shm', '-journal']) {
        await _deleteIfExists(livePath + suffix);
      }
      retired = '$livePath.retired-$stamp';
      final liveFile = File(livePath);
      if (await liveFile.exists()) {
        await liveFile.rename(retired);
        liveMoved = true;
      }
      try {
        await File(staging).rename(livePath);
        final restoredDb = await _helper.database;
        await _validateOpenDatabase(restoredDb);
        restoreCommitted = true;
      } catch (e) {
        // Roll back to the exact pre-restore file if replacement or read-back
        // fails. The independent safety snapshot remains available as well.
        await _helper.close();
        await _cleanup(livePath);
        if (liveMoved && await File(retired).exists()) {
          await File(retired).rename(livePath);
        }
        await _helper.database;
        throw BackupException('Restore failed; the previous database was restored: $e');
      }
      // The safety snapshot is the retained recovery copy. The raw retired
      // file is no longer needed after the restored DB has passed read-back.
      if (liveMoved) {
        try {
          await _deleteIfExists(retired);
        } catch (_) {
          // The validated safety snapshot is already retained; a leftover
          // hidden retired file is safer than rolling back a good restore.
        }
      }
      return RestoreResult(livePath, safetyCopy);
    } on BackupException {
      rethrow;
    } catch (e) {
      if (liveClosed && !restoreCommitted) {
        // This covers failures before the inner replacement block (for
        // example, sidecar cleanup). Try to leave the helper usable.
        try {
          await _helper.close();
          if (liveMoved && retired != null && await File(retired).exists()) {
            await _cleanup(await _helper.databasePath);
            await File(retired).rename(await _helper.databasePath);
          }
          await _helper.database;
        } catch (_) {}
      }
      throw BackupException('Restore failed: $e');
    } finally {
      if (staging != null) await _cleanup(staging);
      if (temporaryDirectory != null) {
        try {
          await Directory(temporaryDirectory).delete(recursive: true);
        } catch (_) {}
      }
    }
  }
}
