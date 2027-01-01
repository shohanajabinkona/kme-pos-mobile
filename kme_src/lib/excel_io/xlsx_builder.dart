import 'dart:typed_data';

import 'package:excel/excel.dart';

/// Builds a one-sheet .xlsx file from a plain header row + data rows --
/// a small, generic replacement for desktop's many ad-hoc
/// openpyxl-based export functions (every one of which does the same
/// thing: a header row, then one row per record). Cell values are
/// taken as-is: a [String] becomes a text cell, a [num] becomes a
/// number cell (so Excel/Sheets can sum/sort it), anything else is
/// stringified.
Uint8List buildXlsxBytes({
  required String sheetName,
  required List<String> headers,
  required List<List<Object?>> rows,
}) {
  final excel = Excel.createExcel();
  final sheet = excel[sheetName];

  sheet.appendRow(headers.map<CellValue?>((h) => TextCellValue(h)).toList());
  for (final row in rows) {
    sheet.appendRow(row.map<CellValue?>((v) {
      if (v == null) return TextCellValue('');
      if (v is int) return IntCellValue(v);
      if (v is double) return DoubleCellValue(v);
      return TextCellValue(v.toString());
    }).toList());
  }

  // The default sheet Excel.createExcel() starts with is 'Sheet1';
  // drop it once our own named sheet exists, unless that IS the name
  // we were asked to use.
  if (sheetName != 'Sheet1' && excel.sheets.containsKey('Sheet1')) {
    excel.delete('Sheet1');
  }

  final bytes = excel.save();
  if (bytes == null) throw Exception('Failed to encode .xlsx file.');
  return Uint8List.fromList(bytes);
}

/// Reads an .xlsx file's first sheet back out as plain strings (one
/// list per row, in file order, header row included) -- the `excel`
/// package hands back typed `CellValue` wrappers (`TextCellValue`,
/// `IntCellValue`, `DoubleCellValue`, ...) when reading, same as it
/// requires for writing, so this unwraps each cell to a plain string
/// and leaves numeric parsing to the caller (who knows which columns
/// are supposed to be numbers).
List<List<String>> readXlsxRows(Uint8List bytes) {
  final excel = Excel.decodeBytes(bytes);
  if (excel.tables.isEmpty) return [];
  final sheet = excel.tables[excel.tables.keys.first]!;
  return sheet.rows.map((row) {
    return row.map((cell) {
      final v = cell?.value;
      if (v == null) return '';
      if (v is TextCellValue) return v.value.toString();
      if (v is IntCellValue) return v.value.toString();
      if (v is DoubleCellValue) return v.value.toString();
      if (v is BoolCellValue) return v.value.toString();
      return v.toString();
    }).toList();
  }).toList();
}
