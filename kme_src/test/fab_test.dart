import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/common/draggable_fab.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmefab');
  DatabaseHelper.testPath = '${tmp.path}/f.db';
  tearDownAll(() async => (await DatabaseHelper.instance.database).close());

  testWidgets('dragging the Add button saves its place', (t) async {
    t.view.physicalSize = const Size(500, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() => DatabaseHelper.instance.database); // open the db outside fake time
    await t.pumpWidget(MaterialApp(home: Scaffold(body: DraggableFab(onTap: () {}, child: const SizedBox.expand()))));
    await t.pump();
    final before = t.getTopLeft(find.byKey(const ValueKey('draggable-fab')));
    await t.drag(find.byKey(const ValueKey('draggable-fab')), const Offset(-120, 200));
    await t.pump();
    final after = t.getTopLeft(find.byKey(const ValueKey('draggable-fab')));
    expect(after.dy - before.dy, greaterThan(150));
    String? x, y;
    for (var i = 0; i < 30 && (x == null); i++) {
      await t.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 100));
        final db = await DatabaseHelper.instance.database;
        final r = await db.query('meta', where: "key IN ('fab_x','fab_y')");
        for (final e in r) {
          if (e['key'] == 'fab_x') x = '${e['value']}';
          if (e['key'] == 'fab_y') y = '${e['value']}';
        }
      });
    }
    expect(x, isNotNull);
    expect(double.parse(y!), greaterThan(150));
    print('OK   fab position saved in database ($x, $y)');
  });
}
