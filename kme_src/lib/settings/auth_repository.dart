import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';

/// Admin password storage. Only a salted, iterated SHA-256 hash is stored.
/// The factory default is shipped as a hash too (no plaintext in the app);
/// the shop owner is expected to change it from Settings.
class AuthRepository {
  static const _defaultSalt = 'kme-pos-default-salt-v1';
  static const _defaultHash = '25170e55b7347233dc044e16475c5dc0948bd890a3314351c250abc3768cc4d9';

  static String _hash(String salt, String password) {
    var d = sha256.convert(utf8.encode(salt + password)).bytes;
    final s = utf8.encode(salt);
    for (var i = 0; i < 9999; i++) {
      d = sha256.convert([...d, ...s]).bytes;
    }
    return d.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<Database> get _db async {
    final db = await DatabaseHelper.instance.database;
    await db.execute('CREATE TABLE IF NOT EXISTS kme_app_settings (k TEXT PRIMARY KEY, v TEXT)');
    return db;
  }

  Future<String?> _get(String k) async {
    final db = await _db;
    final r = await db.query('kme_app_settings', where: 'k=?', whereArgs: [k]);
    return r.isEmpty ? null : r.first['v'] as String?;
  }

  Future<void> _set(String k, String v) async {
    final db = await _db;
    await db.insert('kme_app_settings', {'k': k, 'v': v}, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// True if [password] matches the admin password (default or changed).
  Future<bool> verify(String password) async {
    final salt = await _get('admin_salt') ?? _defaultSalt;
    final hash = await _get('admin_hash') ?? _defaultHash;
    return _hash(salt, password) == hash;
  }

  /// Returns null on success, or an error message in Bangla.
  Future<String?> changePassword(String current, String next) async {
    if (!await verify(current)) return 'বর্তমান পাসওয়ার্ড ভুল';
    if (next.length < 6) return 'নতুন পাসওয়ার্ড কমপক্ষে ৬ অক্ষর হতে হবে';
    final salt = base64Url.encode(List<int>.generate(16, (_) => Random.secure().nextInt(256)));
    await _set('admin_salt', salt);
    await _set('admin_hash', _hash(salt, next));
    return null;
  }
}
