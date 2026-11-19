/// Export review history to CSV or Excel, prompting the user for a save
/// location with the native OS file dialog.
///
/// CSV is hand-built (no dependency beyond dart:convert). Excel uses the
/// pure-Dart `excel` package, so there's no native/platform-specific export
/// code to go wrong. The save dialog itself is the one Flutter-team-
/// maintained plugin, `file_selector`.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:excel/excel.dart' as xls;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show compute, visibleForTesting;

import '../models/review_session.dart';
import '../core/formatting/fa_format.dart';

const List<String> _headers = [
  'درس',
  'تاریخ',
  'زمان شروع',
  'زمان پایان',
  'مدت (دقیقه)',
  'یادداشت',
  'در صف مرور',
  'بازخورد',
  'راند',
];

/// Persian labels for the post-session self-rating, shared by CSV and Excel.
/// IDs, not a ladder - 3 is «سخت», which sits between forgot and normal on
/// the grade axis.
String _qualityLabel(int? quality) => switch (quality) {
      0 => 'فراموش شد',
      1 => 'عادی',
      2 => 'آسان',
      3 => 'سخت',
      _ => '—',
    };

/// One export row, already formatted. Only primitives cross the isolate
/// boundary, so the heavy CSV/XLSX assembly can run off the UI thread.
class _ExportRow {
  const _ExportRow({
    required this.lessonName,
    required this.date,
    required this.startTime,
    required this.endTime,
    required this.minutes,
    required this.notes,
    required this.inQueue,
    required this.quality,
    required this.round,
  });

  final String lessonName;
  final String date;
  final String startTime;
  final String endTime;
  final double minutes;
  final String notes;
  final bool inQueue;
  final int? quality;
  final int? round;

  List<String> get cells => [
        lessonName,
        date,
        startTime,
        endTime,
        minutes.toStringAsFixed(1),
        notes,
        inQueue ? 'بله' : 'خیر',
        _qualityLabel(quality),
        round?.toString() ?? '—',
      ];
}

List<_ExportRow> _toExportRows(List<ReviewSession> sessions) {
  return [
    for (final s in sessions)
      if (DateTime.tryParse(s.startTime) case final start?)
        if (DateTime.tryParse(s.endTime) case final end?)
          _ExportRow(
            lessonName: s.lessonName ?? '',
            date: faDatePlain(start),
            startTime: faTimePlain(start),
            endTime: faTimePlain(end),
            minutes: double.parse((s.durationSeconds / 60).toStringAsFixed(1)),
            notes: s.notes ?? '',
            inQueue: s.countsAsReview,
            quality: s.quality,
            round: s.reviewRound,
          ),
  ];
}

class ExportService {
  const ExportService();

  /// Shows a save dialog and writes review history as CSV.
  /// Returns true if saved, false if the user cancelled the dialog.
  Future<bool> exportCsv(List<ReviewSession> sessions) async {
    final bytes = await compute(_buildCsvBytes, _toExportRows(sessions));
    return _saveBytes(
      bytes: bytes,
      suggestedName: 'study_history.csv',
      mimeType: 'text/csv',
      typeGroup: const XTypeGroup(label: 'فایل CSV', extensions: ['csv']),
    );
  }

  /// Shows a save dialog and writes review history as an .xlsx workbook.
  /// Returns true if saved, false if the user cancelled the dialog.
  Future<bool> exportExcel(List<ReviewSession> sessions) async {
    final bytes = await compute(_buildExcelBytes, _toExportRows(sessions));
    return _saveBytes(
      bytes: bytes,
      suggestedName: 'study_history.xlsx',
      mimeType:
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      typeGroup: const XTypeGroup(label: 'فایل Excel', extensions: ['xlsx']),
    );
  }

  Future<bool> _saveBytes({
    required Uint8List bytes,
    required String suggestedName,
    required String mimeType,
    required XTypeGroup typeGroup,
  }) async {
    final location = await getSaveLocation(
      suggestedName: suggestedName,
      acceptedTypeGroups: [typeGroup],
    );
    if (location == null) return false; // user cancelled

    final file = XFile.fromData(bytes, mimeType: mimeType, name: suggestedName);
    await file.saveTo(location.path);
    return true;
  }

  /// The byte-building half of [exportCsv], without the save dialog.
  @visibleForTesting
  Future<Uint8List> buildCsvBytesForTest(List<ReviewSession> sessions) =>
      compute(_buildCsvBytes, _toExportRows(sessions));

  /// The byte-building half of [exportExcel], without the save dialog.
  @visibleForTesting
  Future<Uint8List> buildExcelBytesForTest(List<ReviewSession> sessions) =>
      compute(_buildExcelBytes, _toExportRows(sessions));
}

Uint8List _buildCsvBytes(List<_ExportRow> rows) {
  final buffer = StringBuffer();
  buffer.writeln(_headers.map(_csvEscape).join(','));

  for (final row in rows) {
    buffer.writeln(row.cells.map(_csvEscape).join(','));
  }

  // UTF-8 BOM so Excel on Windows renders non-ASCII notes correctly.
  const bom = [0xEF, 0xBB, 0xBF];
  return Uint8List.fromList([...bom, ...utf8.encode(buffer.toString())]);
}

/// Whether a spreadsheet would read this cell as a formula rather than text.
///
/// A lesson name or a note is whatever the user typed, and the CSV is then
/// opened by hand in Excel or LibreOffice. A cell starting with `=` (and, in
/// the formula dialects those programs accept, `+`, `-`, `@`) is evaluated on
/// open, which turns a note like `=HYPERLINK(...)` into an outbound request.
/// The exporter's own figures are Persian digits or non-negative numbers, so
/// this rule never touches a value it wrote itself.
bool _looksLikeFormula(String value) {
  if (value.isEmpty) return false;
  final first = value.codeUnitAt(0);
  // = + - @ and the two whitespace prefixes that can smuggle one past a
  // naive check (tab and carriage return).
  return first == 0x3D ||
      first == 0x2B ||
      first == 0x2D ||
      first == 0x40 ||
      first == 0x09 ||
      first == 0x0D;
}

String _csvEscape(String value) {
  // RFC 4180 quoting plus the spreadsheet-injection guard: a leading quote is
  // the standard way to keep a formula-shaped cell as literal text.
  final neutral = _looksLikeFormula(value) ? "'$value" : value;
  if (neutral.contains(',') ||
      neutral.contains('"') ||
      neutral.contains('\n') ||
      neutral.contains('\r')) {
    return '"${neutral.replaceAll('"', '""')}"';
  }
  return neutral;
}

Uint8List _buildExcelBytes(List<_ExportRow> rows) {
  final excel = xls.Excel.createExcel(); // starts with a default 'Sheet1'
  const sheetName = 'سابقه مرور';
  final sheet = excel[sheetName]; // creates the named sheet
  excel.delete('Sheet1'); // safe now: two sheets exist

  sheet.appendRow(_headers.map((h) => xls.TextCellValue(h)).toList());
  final headerStyle = xls.CellStyle(bold: true);
  for (var col = 0; col < _headers.length; col++) {
    sheet
        .cell(xls.CellIndex.indexByColumnRow(columnIndex: col, rowIndex: 0))
        .cellStyle = headerStyle;
  }

  for (final row in rows) {
    sheet.appendRow([
      xls.TextCellValue(row.lessonName),
      xls.TextCellValue(row.date),
      xls.TextCellValue(row.startTime),
      xls.TextCellValue(row.endTime),
      xls.DoubleCellValue(row.minutes),
      xls.TextCellValue(row.notes),
      xls.TextCellValue(row.inQueue ? 'بله' : 'خیر'),
      xls.TextCellValue(_qualityLabel(row.quality)),
      xls.TextCellValue(row.round?.toString() ?? '—'),
    ]);
  }

  final bytes = excel.save();
  if (bytes == null) {
    throw StateError('ساخت فایل Excel ناموفق بود.');
  }
  return Uint8List.fromList(bytes);
}
