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

import '../models/review_session.dart';
import '../utils/time_utils.dart';

const List<String> _headers = [
  'Lesson',
  'Date',
  'Start time',
  'End time',
  'Duration (minutes)',
  'Notes',
];

class ExportService {
  const ExportService();

  /// Shows a save dialog and writes review history as CSV.
  /// Returns true if saved, false if the user cancelled the dialog.
  Future<bool> exportCsv(List<ReviewSession> sessions) async {
    final bytes = _buildCsvBytes(sessions);
    return _saveBytes(
      bytes: bytes,
      suggestedName: 'study_history.csv',
      mimeType: 'text/csv',
      typeGroup: const XTypeGroup(label: 'CSV', extensions: ['csv']),
    );
  }

  /// Shows a save dialog and writes review history as an .xlsx workbook.
  /// Returns true if saved, false if the user cancelled the dialog.
  Future<bool> exportExcel(List<ReviewSession> sessions) async {
    final bytes = _buildExcelBytes(sessions);
    return _saveBytes(
      bytes: bytes,
      suggestedName: 'study_history.xlsx',
      mimeType:
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      typeGroup: const XTypeGroup(label: 'Excel', extensions: ['xlsx']),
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

  Uint8List _buildCsvBytes(List<ReviewSession> sessions) {
    final buffer = StringBuffer();
    buffer.writeln(_headers.map(_csvEscape).join(','));

    for (final s in sessions) {
      final start = DateTime.parse(s.startTime);
      final end = DateTime.parse(s.endTime);
      final row = [
        s.lessonName ?? '',
        formatDateShort(start),
        formatTimeShort(start),
        formatTimeShort(end),
        (s.durationSeconds / 60).toStringAsFixed(1),
        s.notes ?? '',
      ];
      buffer.writeln(row.map(_csvEscape).join(','));
    }

    // UTF-8 BOM so Excel on Windows renders non-ASCII notes correctly.
    const bom = [0xEF, 0xBB, 0xBF];
    return Uint8List.fromList([...bom, ...utf8.encode(buffer.toString())]);
  }

  String _csvEscape(String value) {
    if (value.contains(',') || value.contains('"') || value.contains('\n')) {
      return '"${value.replaceAll('"', '""')}"';
    }
    return value;
  }

  Uint8List _buildExcelBytes(List<ReviewSession> sessions) {
    final excel = xls.Excel.createExcel(); // starts with a default 'Sheet1'
    const sheetName = 'Review history';
    final sheet = excel[sheetName]; // creates the named sheet
    excel.delete('Sheet1'); // safe now: two sheets exist

    sheet.appendRow(_headers.map((h) => xls.TextCellValue(h)).toList());
    final headerStyle = xls.CellStyle(bold: true);
    for (var col = 0; col < _headers.length; col++) {
      sheet
          .cell(xls.CellIndex.indexByColumnRow(columnIndex: col, rowIndex: 0))
          .cellStyle = headerStyle;
    }

    for (final s in sessions) {
      final start = DateTime.parse(s.startTime);
      final end = DateTime.parse(s.endTime);
      sheet.appendRow([
        xls.TextCellValue(s.lessonName ?? ''),
        xls.TextCellValue(formatDateShort(start)),
        xls.TextCellValue(formatTimeShort(start)),
        xls.TextCellValue(formatTimeShort(end)),
        xls.DoubleCellValue(
          double.parse((s.durationSeconds / 60).toStringAsFixed(1)),
        ),
        xls.TextCellValue(s.notes ?? ''),
      ]);
    }

    final bytes = excel.save();
    if (bytes == null) {
      throw StateError('Failed to generate the Excel file.');
    }
    return Uint8List.fromList(bytes);
  }
}