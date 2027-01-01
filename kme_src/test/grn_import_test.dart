// Vendor bill file -> GRN: Excel, CSV and a real PDF (built here with the pdf
// package, then read back), with serials and warranty, saved as a real GRN.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kme_pos_mobile/db/database_helper.dart';
import 'package:kme_pos_mobile/excel_io/xlsx_builder.dart';
import 'package:kme_pos_mobile/purchase/grn_import.dart';
import 'package:kme_pos_mobile/purchase/grn_import_screen.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final tmp = Directory.systemTemp.createTempSync('kmegi');
  DatabaseHelper.testPath = '${tmp.path}/g.db';
  tearDownAll(() async => (await DatabaseHelper.instance.database).close());

  test('Excel + CSV + PDF parse, resolve and save as GRN', () async {
    final problems = <String>[];
    void check(bool ok, String w) {
      if (!ok) problems.add(w);
      print('${ok ? "OK  " : "FAIL"} $w');
    }

    final db = await DatabaseHelper.instance.database;
    final svc = GrnImportService();

    // ---- Excel
    final xl = buildXlsxBytes(
      sheetName: 'Bill',
      headers: const ['Product Code', 'Item Name', 'Qty', 'Rate', 'Warranty Months', 'Serial No'],
      rows: const [
        ['GI-1', 'Router AX', 2, 3000, 12, 'RS1, RS2'],
        ['', 'Patch Cord 1m', 10, 50, 0, ''],
        ['GI-3', 'Camera 2MP', 1, 2500, 24, 'CAM-9'],
      ],
    );
    var lines = GrnImportParser.fromFile('bill.xlsx', Uint8List.fromList(xl));
    check(lines.length == 3, 'excel: 3 lines read');
    check(lines[0].serials.length == 2 && lines[0].warrantyMonths == 12 && lines[0].qty == 2 && lines[0].rate == 3000, 'excel: serials, warranty, qty, rate');
    await svc.resolve(lines);
    check(lines[1].code.startsWith('IMP-') && !lines[1].known, 'excel: item without code gets an IMP- code');
    check(lines.every((l) => l.ok), 'excel: no warnings');
    final r = await svc.save(lines: lines, vendor: 'Importer', invoiceNo: 'INV-9', paid: 5000, method: 'Cash');
    check((r.total - (6000 + 500 + 2500)).abs() < 0.01 && (r.due - 4000).abs() < 0.01, 'excel: GRN total 9000, due 4000');
    final sn = await db.rawQuery("SELECT serial_no, status FROM product_serials WHERE grn_no=? ORDER BY serial_no", [r.grnNo]);
    check(sn.length == 3 && sn.every((e) => e['status'] == 'IN_STOCK'), 'excel: 3 serials in stock');
    final st = (await db.rawQuery("SELECT stock FROM products WHERE code='GI-1'")).first['stock'] as num;
    check(st == 2, 'excel: stock of GI-1 = 2');
    check((await db.rawQuery('SELECT * FROM grn_payments WHERE grn_no=?', [r.grnNo])).length == 1, 'excel: payment row written');
    check((await db.rawQuery("SELECT * FROM kme_warranty WHERE grn_no=? AND months=24", [r.grnNo])).length == 1, 'excel: vendor warranty 24 months');

    // ---- duplicate serial in a second file is refused
    var err = '';
    try {
      await svc.save(lines: [ImportLine(code: 'GI-1', name: 'Router AX', qty: 1, rate: 3000, serials: ['RS1'])], vendor: 'Importer');
    } catch (e) { err = '$e'; }
    check(err.contains('RS1'), 'existing serial RS1 refused: $err');
    err = '';
    try {
      await svc.save(lines: [ImportLine(code: 'GI-4', name: 'X', qty: 3, rate: 10, serials: ['A', 'B'])], vendor: 'Importer');
    } catch (e) { err = '$e'; }
    check(err.contains('সিরিয়াল'), 'serial count != qty refused');
    err = '';
    try {
      await svc.save(lines: [ImportLine(code: 'GI-4', name: 'X', qty: 1, rate: 10)], vendor: '');
    } catch (e) { err = '$e'; }
    check(err.contains('ভেন্ডর'), 'blank vendor refused');

    // ---- CSV
    final csv = 'Code,Name,Qty,Rate\nCS-1,"Switch, 8 port",4,700\nCS-2,Adapter,5,120\n';
    lines = GrnImportParser.fromFile('b.csv', Uint8List.fromList(csv.codeUnits));
    check(lines.length == 2 && lines.first.name == 'Switch, 8 port' && lines.first.rate == 700, 'csv: quoted comma name kept');

    // ---- PDF (real)
    final doc = pw.Document();
    doc.addPage(pw.Page(build: (c) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text('Vendor Invoice 123'),
          pw.Text('Code   Item   Qty   Rate   Total'),
          pw.Text('PD-1 Laptop Bag 2 years 3 1500 4500'),
          pw.Text('Serial: LB1, LB2, LB3'),
          pw.Text('PD-2 Mouse Wireless 10 250 2500'),
          pw.Text('Total 7000'),
        ])));
    final pdfBytes = Uint8List.fromList(await doc.save());
    final text = GrnImportParser.pdfText(pdfBytes);
    print(text);
    lines = GrnImportParser.fromFile('bill.pdf', pdfBytes);
    check(lines.length == 2, 'pdf: 2 item lines (header/total lines ignored) got ${lines.length}');
    if (lines.length == 2) {
      check(lines[0].code == 'PD-1' && lines[0].name == 'Laptop Bag' && lines[0].qty == 3 && lines[0].rate == 1500 && lines[0].warrantyMonths == 24, 'pdf: code, name, qty 3, rate 1500, warranty 2 years = 24 months');
      check(lines[0].serials.length == 3, 'pdf: serial line attached to the item');
      check(lines[1].code == 'PD-2' && lines[1].qty == 10 && lines[1].rate == 250, 'pdf: second item');
      final r2 = await svc.save(lines: lines, vendor: 'PdfVendor', paid: 0);
      check((r2.total - 7000).abs() < 0.01 && (r2.due - 7000).abs() < 0.01, 'pdf: GRN total 7000 all due');
    }
    expect(problems, isEmpty, reason: problems.join('; '));
  });

  testWidgets('import screen shows lines, flags a bad one, saves', (t) async {
    final lines = [
      ImportLine(code: 'UI-1', name: 'UI Item', qty: 2, rate: 100),
      ImportLine(code: 'UI-2', name: 'No Rate', qty: 1, rate: 0),
    ];
    await t.runAsync(() => DatabaseHelper.instance.database);
    await t.pumpWidget(MaterialApp(home: GrnImportScreen(initialLines: lines)));
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.byKey(const Key('gi-line-0')), findsOneWidget);
    expect(find.textContaining('ক্রয় রেট নেই'), findsOneWidget);
    await t.enterText(find.byKey(const Key('gi-vendor')), 'UiV');
    await t.pump();
    await t.ensureVisible(find.byKey(const Key('gi-save')));
    (t.widget<FilledButton>(find.byKey(const Key('gi-save'))).onPressed!)();
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.textContaining('ঠিক করুন'), findsOneWidget, reason: 'a line with a warning blocks the save');
    await t.tap(find.byKey(const Key('gi-del-1')));
    await t.pump();
    (t.widget<FilledButton>(find.byKey(const Key('gi-save'))).onPressed!)();
    for (var i = 0; i < 8; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.textContaining('সেভ হয়েছে'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 1));
  });
}
