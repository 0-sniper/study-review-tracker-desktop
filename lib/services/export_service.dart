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

/// Columns appended to the CSV only, so the file the app writes is also a file
/// its own importer can read back field for field.
///
/// The first nine columns stay what a person opens in Excel: Persian labels,
/// Jalali dates, Persian digits. They cannot round-trip (a Jalali date and a
/// rounded minute count are display, not data), and the importer speaks the
/// Study OS backup format (`lesson_id`, `lesson_name`, `review_startTime`, …).
/// Appending that same vocabulary - with the exact seconds, the real end time
/// and the rating/round/provenance the app records - keeps one export usable
/// both as a readable sheet and as a backup. Study OS files carry none of the
/// extra columns, and the importer treats every one of them as optional.
const List<String> _machineHeaders = [
  'lesson_id',
  'lesson_name',
  'review_id',
  'review_startTime',
  'review_endTime',
  'review_durationSeconds',
  'review_durationMinutes',
  'review_notes',
  'review_countsAsReview',
  'review_quality',
  'review_round',
  'review_queueNo',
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
    required this.lessonId,
    required this.rawStart,
    required this.rawEnd,
    required this.durationSeconds,
    required this.queueReviewNo,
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

  /// Machine-readable halves of the same row, written after [cells]. They
  /// survive the isolate hop as primitives, like everything above.
  final int lessonId;
  final String rawStart;
  final String rawEnd;
  final int durationSeconds;
  final int? queueReviewNo;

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

  List<String> get machineCells => [
        '$lessonId',
        lessonName,
        '${lessonId}_$rawStart',
        rawStart,
        rawEnd,
        '$durationSeconds',
        '${(durationSeconds / 60).round()}',
        notes,
        inQueue ? 'true' : 'false',
        quality?.toString() ?? '',
        round?.toString() ?? '',
        queueReviewNo?.toString() ?? '',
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
            lessonId: s.lessonId,
            rawStart: start.toUtc().toIso8601String(),
            rawEnd: end.toUtc().toIso8601String(),
            durationSeconds: s.durationSeconds,
            queueReviewNo: s.queueReviewNo,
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
  buffer.writeln([..._headers, ..._machineHeaders].map(_csvEscape).join(','));

  for (final row in rows) {
    buffer
        .writeln([...row.cells, ...row.machineCells].map(_csvEscape).join(','));
  }

  // UTF-8 BOM so Excel on Windows renders non-ASCII notes correctly.
  const bom = [0xEF, 0xBB, 0xBF];
  return Uint8List.fromList([...bom, ...utf8.encode(buffer.toString())]);
}

/// Characters Excel and LibreOffice treat as the start of a formula.
const String _formulaLeaders = '=+-@\t\r';

/// Quotes a cell Excel could split, and defuses one it would execute.
///
/// Lesson names and notes are free text, but a cell that starts with `=`, `+`,
/// `-`, `@`, a tab or a carriage return runs as a formula once the CSV is
/// opened in a spreadsheet - the classic CSV-injection path to `HYPERLINK`
/// and `WEBSERVICE`. The leading apostrophe keeps such a cell text, the prefix
/// OWASP recommends, and leaves every column this file writes itself (Persian
/// dates and digits, queue labels, ratings) untouched.
String _csvEscape(String value) {
  final escaped = value.isNotEmpty && _formulaLeaders.contains(value[0])
      ? "'$value"
      : value;
  if (escaped.contains(',') ||
      escaped.contains('"') ||
      escaped.contains('\n') ||
      escaped.contains('\r')) {
    return '"${escaped.replaceAll('"', '""')}"';
  }
  return escaped;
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
