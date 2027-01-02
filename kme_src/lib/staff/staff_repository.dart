import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';
import 'session.dart';

class StaffUser {
  final int id;
  final String username, fullName, role;
  final bool active;
  final Map<String, bool> perms;
  const StaffUser(this.id, this.username, this.fullName, this.role, this.active, this.perms);
}

/// Staff accounts. Passwords are stored as `salt$hash` (salted, iterated
/// SHA-256) -- never in plain text. No starter accounts with known
/// passwords are created: the admin adds each user.
class StaffRepository {
  Future<Database> get _db async => DatabaseHelper.instance.database;

  static String _hash(String salt, String password) {
    var d = sha256.convert(utf8.encode(salt + password)).bytes;
    final s = utf8.encode(salt);
    for (var i = 0; i < 9999; i++) {
      d = sha256.convert([...d, ...s]).bytes;
    }
    return d.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static String _make(String password) {
    final salt = base64Url.encode(List<int>.generate(12, (_) => Random.secure().nextInt(256)));
    return '$salt\$${_hash(salt, password)}';
  }

  static bool _check(String stored, String password) {
    final i = stored.indexOf('\$');
    if (i < 0) return false;
    return _hash(stored.substring(0, i), password) == stored.substring(i + 1);
  }

  StaffUser _row(Map<String, Object?> r) {
    final role = '${r['role']}';
    return StaffUser(r['id'] as int, '${r['username']}', '${r['full_name']}', role, (r['active'] as int? ?? 1) != 0,
        parsePerms(role, '${r['permissions_json'] ?? ''}'));
  }

  Future<List<StaffUser>> list() async {
    final db = await _db;
    return [for (final r in await db.query('staff_users', orderBy: 'username')) _row(r)];
  }

  /// Creates or updates one user. Returns null on success, else a message.
  /// [password] may be empty when editing (keeps the old one).
  Future<String?> save({
    required String username,
    required String fullName,
    required String role,
    required String password,
    required Map<String, bool> perms,
    bool active = true,
  }) async {
    final u = username.trim().toLowerCase();
    if (u.isEmpty) return 'Username দিন।';
    if (!RegExp(r'^[a-z0-9_.-]{3,30}$').hasMatch(u)) return 'Username ৩–৩০ অক্ষর: a-z, 0-9, _ . - ';
    if (!kStaffRoles.contains(role)) return 'Role ঠিক নয়।';
    final db = await _db;
    final ex = await db.query('staff_users', where: 'username=?', whereArgs: [u]);
    if (ex.isEmpty && password.length < 6) return 'পাসওয়ার্ড কমপক্ষে ৬ অক্ষর।';
    if (ex.isNotEmpty && password.isNotEmpty && password.length < 6) return 'পাসওয়ার্ড কমপক্ষে ৬ অক্ষর।';
    final pj = jsonEncode({for (final p in kmePermissions) p.key: perms[p.key] ?? false});
    if (ex.isEmpty) {
      await db.insert('staff_users', {
        'username': u, 'full_name': fullName.trim(), 'password_hash': _make(password), 'role': role, 'active': active ? 1 : 0,
        'created_at': DateTime.now().toIso8601String(), 'permissions_json': pj,
      });
    } else {
      // the last active Admin can't be demoted or switched off
      if ('${ex.first['role']}' == 'Admin' && (role != 'Admin' || !active)) {
        final admins = await db.rawQuery("SELECT COUNT(*) c FROM staff_users WHERE role='Admin' AND COALESCE(active,1)=1 AND username!=?", [u]);
        if ((admins.first['c'] as int) == 0) return 'শেষ Admin ইউজারকে বদলানো যাবে না।';
      }
      await db.update(
        'staff_users',
        {
          'full_name': fullName.trim(), 'role': role, 'active': active ? 1 : 0, 'permissions_json': pj,
          if (password.isNotEmpty) 'password_hash': _make(password),
        },
        where: 'username=?',
        whereArgs: [u],
      );
    }
    await db.insert('audit_log', {'date': DateTime.now().toIso8601String(), 'action': 'STAFF_SAVE', 'detail': '$u | $role | active=$active'});
    return null;
  }

  /// Returns the user on a correct username + password of an active account.
  Future<StaffUser?> login(String username, String password) async {
    final db = await _db;
    final r = await db.query('staff_users', where: 'username=? AND COALESCE(active,1)=1', whereArgs: [username.trim().toLowerCase()]);
    if (r.isEmpty) return null;
    if (!_check('${r.first['password_hash']}', password)) return null;
    return _row(r.first);
  }
}
