import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/settings/system_speed_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final temp = Directory.systemTemp.createTempSync('kme-speed-test');
  DatabaseHelper.testPath = '${temp.path}/speed.db';

  tearDownAll(() async {
    await DatabaseHelper.instance.close();
    DatabaseHelper.testPath = null;
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('real SQLite stats, optimize and query plans', () async {
    final repository = SystemSpeedRepository();
    final before = await repository.stats();
    expect(before.databasePath, DatabaseHelper.testPath);
    expect(before.integrity, 'ok');
    expect(before.indexCount, greaterThan(0));

    final plans = await repository.checkQueryPlans();
    expect(plans, hasLength(3));
    expect(plans.map((plan) => plan.detail).join('\n'), contains('sales'));

    expect(await repository.optimize(), contains('completed'));
    final after = await repository.stats();
    expect(after.integrity, 'ok');
  });
}
