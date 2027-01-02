import '../db/database_helper.dart';

/// Port of kme_service_settings / kme_warranty_months / kme_sla_days /
/// kme_srv_techs: two numbers in `meta` and the technician list.
class ServiceSettingsRepository {
  Future<int> _int(String key, int def) async {
    final db = await DatabaseHelper.instance.database;
    final r = await db.query('meta', where: 'key=?', whereArgs: [key], limit: 1);
    if (r.isEmpty) return def;
    return int.tryParse('${r.first['value']}'.split('.').first) ?? def;
  }

  Future<int> warrantyMonths() => _int('warranty_months', 12);
  Future<int> slaDays() => _int('sla_days', 7);

  Future<List<String>> technicians() async {
    final db = await DatabaseHelper.instance.database;
    final r = await db.rawQuery('SELECT name FROM service_technicians WHERE active=1 ORDER BY name');
    final l = [for (final x in r) '${x['name'] ?? ''}'].where((s) => s.isNotEmpty).toList();
    return l.isEmpty ? ['Technician 1', 'Technician 2'] : l;
  }

  Future<void> save({required int warrantyMonths, required int slaDays, required List<String> technicians}) async {
    if (warrantyMonths < 0 || slaDays < 0) throw 'সংখ্যা ০ বা তার বেশি দিন।';
    final names = technicians.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList();
    final db = await DatabaseHelper.instance.database;
    await db.transaction((txn) async {
      await txn.rawInsert("INSERT OR REPLACE INTO meta (key,value) VALUES ('warranty_months', ?)", ['$warrantyMonths']);
      await txn.rawInsert("INSERT OR REPLACE INTO meta (key,value) VALUES ('sla_days', ?)", ['$slaDays']);
      await txn.delete('service_technicians');
      for (final n in names) {
        await txn.rawInsert('INSERT OR IGNORE INTO service_technicians (name, active) VALUES (?, 1)', [n]);
      }
    });
  }
}
