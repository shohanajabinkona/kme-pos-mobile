import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/home/home_shell.dart';
import 'package:kme_pos_mobile/license/kme8_license.dart';
import 'package:kme_pos_mobile/license/license_screen.dart';
import 'package:kme_pos_mobile/main.dart' as app;
import 'package:kme_pos_mobile/sync/sync_engine.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _testSecret = 'unit-test-only-license-secret';
const _deviceId = 'DEVICE-1';

String _base32(List<int> bytes) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  final output = StringBuffer();
  var buffer = 0;
  var bits = 0;
  for (final byte in bytes) {
    buffer = (buffer << 8) | byte;
    bits += 8;
    while (bits >= 5) {
      bits -= 5;
      output.write(alphabet[(buffer >> bits) & 31]);
      buffer &= (1 << bits) - 1;
    }
  }
  if (bits > 0) output.write(alphabet[(buffer << (5 - bits)) & 31]);
  return output.toString();
}

String _key(String expiry, {String device = _deviceId}) {
  final payload = 'KME8|$device|$expiry|NONCE';
  final body = _base32(utf8.encode(payload));
  final signature = Hmac(sha256, utf8.encode(_testSecret))
      .convert(utf8.encode(payload))
      .toString()
      .substring(0, 16)
      .toUpperCase();
  return 'KME8-$body-$signature';
}

Kme8Result _verifyAt(String key, DateTime now, {String device = _deviceId}) {
  return verifyKme8Key(key, device, secret: _testSecret, now: now);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final temp = Directory.systemTemp.createTempSync('kme-license-test');
  DatabaseHelper.testPath = '${temp.path}/license.db';

  tearDownAll(() async {
    await DatabaseHelper.instance.close();
    DatabaseHelper.testPath = null;
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('expiry date is inclusive and an expired key asks for renewal', () {
    final key = _key('2027-01-01');
    expect(_verifyAt(key, DateTime(2027, 1, 1, 23, 59)).ok, isTrue);
    final expired = _verifyAt(key, DateTime(2027, 1, 2));
    expect(expired.ok, isFalse);
    expect(expired.message, contains('মেয়াদ শেষ'));
    expect(expired.message, contains('Renew'));
    expect(expired.message, isNot(contains('read-only')));
  });

  test('wrong device, bad signature and invalid calendar date are refused', () {
    final key = _key('2027-01-01');
    expect(_verifyAt(key, DateTime(2027, 1, 1), device: 'OTHER').ok, isFalse);
    final tampered = key.substring(0, key.length - 1) +
        (key.endsWith('0') ? '1' : '0');
    expect(_verifyAt(tampered, DateTime(2027, 1, 1)).ok, isFalse);
    expect(_verifyAt(_key('2027-02-31'), DateTime(2027, 1, 1)).message, contains('তারিখ'));
    expect(verifyKme8Key(key, _deviceId, secret: '').ok, isFalse);
  });

  testWidgets('expired startup opens Renew and a new key restores HomeShell', (tester) async {
    final expiredKey = _key('2027-01-01');
    await tester.runAsync(() async {
      final db = await DatabaseHelper.instance.database;
      await db.insert(
        'sys_security',
        {'id': 1, 'license_key': expiredKey, 'hw_hash': _deviceId, 'last_used_date': '2026-12-01'},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });

    Kme8Result verifier(String raw, String device) =>
        _verifyAt(raw, DateTime(2027, 1, 2), device: device);
    await tester.pumpWidget(
      app.KmePosApp(
        licenseVerifier: verifier,
        deviceIdProvider: () async => _deviceId,
      ),
    );
    await _settle(tester);
    expect(find.byType(LicenseScreen), findsOneWidget);
    expect(find.byType(HomeShell), findsNothing);
    expect(find.textContaining('মেয়াদ শেষ'), findsWidgets);

    final renewedKey = _key('2027-01-03');
    await tester.enterText(find.byType(TextField), renewedKey);
    await tester.tap(find.text('Activate / Renew'));
    await _settle(tester);
    expect(find.byType(HomeShell), findsOneWidget);
    expect(find.byType(LicenseScreen), findsNothing);
    await tester.runAsync(() async {
      final db = await DatabaseHelper.instance.database;
      final rows = await db.query('sys_security', where: 'id = 1');
      expect(rows.single['license_key'], renewedKey);
    });
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('hourly recheck opens Renew when a running license expires', (tester) async {
    var now = DateTime(2027, 1, 1, 12);
    final key = _key('2027-01-01');
    await tester.runAsync(() async {
      final db = await DatabaseHelper.instance.database;
      await db.insert(
        'sys_security',
        {'id': 1, 'license_key': key, 'hw_hash': _deviceId, 'last_used_date': '2026-12-01'},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
    await tester.pumpWidget(
      app.KmePosApp(
        licenseVerifier: (raw, device) => _verifyAt(raw, now, device: device),
        deviceIdProvider: () async => _deviceId,
      ),
    );
    await _settle(tester);
    expect(find.byType(HomeShell), findsOneWidget);

    now = DateTime(2027, 1, 2, 12);
    await tester.pump(const Duration(hours: 1));
    await _settle(tester);
    expect(find.byType(LicenseScreen), findsOneWidget);
    expect(find.byType(HomeShell), findsNothing);
    expect(find.textContaining('মেয়াদ শেষ'), findsWidgets);

    CloudSyncEngine.instance.stop();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
