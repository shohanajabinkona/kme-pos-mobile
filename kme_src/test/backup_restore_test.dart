import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/settings/backup_repository.dart';
import 'package:kme_pos_mobile/settings/backup_screen.dart';
import 'package:kme_pos_mobile/staff/session.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory temp;
  late BackupRepository repository;

  setUpAll(() async {
    temp = Directory.systemTemp.createTempSync('kme-backup-test');
    DatabaseHelper.testPath = p.join(temp.path, 'live.db');
    repository = BackupRepository(backupDirectory: p.join(temp.path, 'kme_backups'));
    await DatabaseHelper.instance.database;
  });

  tearDownAll(() async {
    await DatabaseHelper.instance.close();
    DatabaseHelper.testPath = null;
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  Future<String?> metaValue(Database db, String key) async {
    final rows = await db.query('meta', where: 'key = ?', whereArgs: [key], limit: 1);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  test('saved backup is retrievable and .db/.zip restore really reads data back', () async {
    var db = await DatabaseHelper.instance.database;
    await db.insert('meta', {'key': 'backup_marker', 'value': 'ORIGINAL-456'});

    final backupPath = await repository.createBackup();
    expect(await File(backupPath).exists(), isTrue);
    expect(p.dirname(backupPath), p.join(temp.path, 'kme_backups'));
    expect((await repository.listBackups()).map((item) => item.path), contains(backupPath));

    // Read the saved file through an independent SQLite connection. This is
    // the retrieval check, not merely a successful backup menu action.
    final savedDb = await databaseFactory.openDatabase(
      backupPath,
      options: OpenDatabaseOptions(readOnly: true),
    );
    expect(await metaValue(savedDb, 'backup_marker'), 'ORIGINAL-456');
    await savedDb.close();

    // Change the live data after the backup; restore must bring back the
    // original marker and remove the later-only row.
    await db.update(
      'meta',
      {'value': 'CHANGED-LIVE'},
      where: 'key = ?',
      whereArgs: ['backup_marker'],
    );
    await db.insert('meta', {'key': 'after_backup', 'value': 'must-not-survive'});

    final restored = await repository.restoreFromFile(backupPath);
    expect(await File(restored.safetyCopyPath).exists(), isTrue);
    db = await DatabaseHelper.instance.database;
    expect(await metaValue(db, 'backup_marker'), 'ORIGINAL-456');
    expect(await metaValue(db, 'after_backup'), isNull);

    // The safety copy contains the live data that existed immediately before
    // restore, so the user has not lost the pre-restore state either.
    final safetyDb = await databaseFactory.openDatabase(
      restored.safetyCopyPath,
      options: OpenDatabaseOptions(readOnly: true),
    );
    expect(await metaValue(safetyDb, 'backup_marker'), 'CHANGED-LIVE');
    expect(await metaValue(safetyDb, 'after_backup'), 'must-not-survive');
    await safetyDb.close();

    // Repeat the round trip through the ZIP input accepted by Restore File.
    await db.update(
      'meta',
      {'value': 'ZIP-SOURCE'},
      where: 'key = ?',
      whereArgs: ['backup_marker'],
    );
    final zipSource = await repository.createBackup();
    final zipPath = p.join(temp.path, 'emailed-backup.zip');
    final zipper = ZipFileEncoder();
    zipper.create(zipPath);
    zipper.addFile(File(zipSource), 'business-data.db');
    zipper.close();
    await db.update(
      'meta',
      {'value': 'ZIP-LIVE-CHANGE'},
      where: 'key = ?',
      whereArgs: ['backup_marker'],
    );
    await repository.restoreFromFile(zipPath);
    db = await DatabaseHelper.instance.database;
    expect(await metaValue(db, 'backup_marker'), 'ZIP-SOURCE');

    // A corrupt input is rejected before the current DB is replaced.
    final corrupt = File(p.join(temp.path, 'corrupt.db'));
    await corrupt.writeAsString('not a sqlite database');
    await expectLater(
      repository.restoreFromFile(corrupt.path),
      throwsA(isA<BackupException>()),
    );
    db = await DatabaseHelper.instance.database;
    expect(await metaValue(db, 'backup_marker'), 'ZIP-SOURCE');
  });

  testWidgets('backup screen performs export and confirmed restore flow', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    KmeSession.instance.signOutToAdmin();

    late String source;
    await tester.runAsync(() async {
      final db = await DatabaseHelper.instance.database;
      await db.update(
        'meta',
        {'value': 'UI-BACKUP-SOURCE'},
        where: 'key = ?',
        whereArgs: ['backup_marker'],
      );
      source = await repository.createBackup();
      await db.update(
        'meta',
        {'value': 'UI-LIVE-CHANGE'},
        where: 'key = ?',
        whereArgs: ['backup_marker'],
      );
    });

    String? sharedPath;
    var exitCalled = false;
    await tester.pumpWidget(
      MaterialApp(
        home: BackupScreen(
          repository: repository,
          picker: () async => source,
          sharer: (path) async {
            sharedPath = path;
          },
          exitApp: () {
            exitCalled = true;
          },
        ),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await settle();
    await tester.ensureVisible(find.byKey(const Key('backup-now')));
    await tester.runAsync(() async {
      tester.widget<FilledButton>(find.byKey(const Key('backup-now'))).onPressed!();
      await Future<void>.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump();
    await settle();
    expect(find.byKey(const Key('backup-message')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('backup-export')));
    await tester.runAsync(() async {
      tester.widget<OutlinedButton>(find.byKey(const Key('backup-export'))).onPressed!();
      await Future<void>.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump();
    await settle();
    expect(sharedPath, isNotNull);
    expect(await File(sharedPath!).exists(), isTrue);

    await tester.ensureVisible(find.byKey(const Key('backup-restore-file')));
    await tester.runAsync(() async {
      tester.widget<OutlinedButton>(find.byKey(const Key('backup-restore-file'))).onPressed!();
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pumpAndSettle();
    expect(find.text('Confirm Restore'), findsOneWidget);
    await tester.runAsync(() async {
      tester.widget<FilledButton>(find.byKey(const Key('confirm-restore'))).onPressed!();
      await Future<void>.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump();
    await settle();
    expect(find.text('Restore complete'), findsOneWidget);
    await tester.runAsync(() async {
      final db = await DatabaseHelper.instance.database;
      expect(await metaValue(db, 'backup_marker'), 'UI-BACKUP-SOURCE');
    });

    await tester.tap(find.byKey(const Key('restore-close-restart')));
    await tester.pump();
    expect(exitCalled, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
