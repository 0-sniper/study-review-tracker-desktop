import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/features/data_management/services/export_service.dart';

/// Export builds its bytes on a background isolate, so this also proves the
/// row objects actually survive the isolate hop.
void main() {
  const service = ExportService();

  ReviewSession session({
    String lessonName = 'زیست‌شناسی',
    String? notes,
    int durationSeconds = 1800,
    bool countsAsReview = false,
    int? quality,
    int? reviewRound,
  }) =>
      ReviewSession(
        lessonId: 1,
        startTime: '2026-08-20T09:00:00.000Z',
        endTime: '2026-08-20T09:30:00.000Z',
        durationSeconds: durationSeconds,
        countsAsReview: countsAsReview,
        quality: quality,
        reviewRound: reviewRound,
        notes: notes,
        createdAt: '2026-08-20T09:30:00.000Z',
        lessonName: lessonName,
      );

  test('CSV output starts with a BOM and one row per session', () async {
    final bytes = await service.buildCsvBytesForTest([
      session(),
      session(lessonName: 'شیمی', durationSeconds: 900),
    ]);

    // Excel on Windows needs the BOM to read non-ASCII text correctly.
    expect(bytes.take(3), [0xEF, 0xBB, 0xBF]);

    final text = utf8.decode(bytes.skip(3).toList());
    final lines =
        text.split(RegExp(r'\r?\n')).where((l) => l.isNotEmpty).toList();
    expect(lines, hasLength(3)); // header + 2 rows
    expect(lines.first, contains('درس'));
    expect(lines[1], contains('زیست‌شناسی'));
    expect(lines[1], contains('30.0'));
    expect(lines[2], contains('15.0'));
  });

  test('CSV escapes commas, quotes, and newlines in notes', () async {
    final bytes = await service.buildCsvBytesForTest([
      session(notes: 'فصل ۱, ۲'),
      session(notes: 'گفت "مهم"'),
    ]);
    final text = utf8.decode(bytes.skip(3).toList());

    expect(text, contains('"فصل ۱, ۲"'));
    expect(text, contains('"گفت ""مهم"""'));
  });

  test('CSV neutralises cells a spreadsheet would run as a formula', () async {
    final bytes = await service.buildCsvBytesForTest([
      session(notes: '=1+1'),
      session(lessonName: '+HYPERLINK("http://x")'),
      session(notes: '@SUM(A1:A2)'),
      session(notes: '-2+3'),
      session(notes: '\t=cmd'),
    ]);
    final text = utf8.decode(bytes.skip(3).toList());
    final lines =
        text.split(RegExp(r'\r?\n')).where((l) => l.isNotEmpty).toList();

    // A cell that starts with = + - @ (or a tab/CR) is a formula to Excel and
    // LibreOffice; the quote is the standard way to keep it text.
    expect(lines[1], contains("'=1+1"));
    expect(lines[2], contains("'+HYPERLINK"));
    expect(lines[3], contains("'@SUM(A1:A2)"));
    expect(lines[4], contains("'-2+3"));
    expect(lines[5], contains("'\t=cmd"));
    // Ordinary numbers and Persian text are untouched.
    expect(lines[1], contains('30.0'));
    expect(lines[1], contains('زیست‌شناسی'));
  });

  test(
    'a session with an unparseable timestamp is skipped, not fatal',
    () async {
      final bytes = await service.buildCsvBytesForTest([
        session(),
        const ReviewSession(
          lessonId: 1,
          startTime: 'not-a-date',
          endTime: 'also-not-a-date',
          durationSeconds: 600,
          createdAt: '2026-08-20T09:30:00.000Z',
          lessonName: 'خراب',
        ),
      ]);
      final text = utf8.decode(bytes.skip(3).toList());
      final lines =
          text.split(RegExp(r'\r?\n')).where((l) => l.isNotEmpty).toList();

      expect(lines, hasLength(2)); // header + the one valid row
      expect(text, isNot(contains('خراب')));
    },
  );

  test('CSV carries queue state, rating, and round in trailing columns',
      () async {
    final bytes = await service.buildCsvBytesForTest([
      session(countsAsReview: true, quality: 2, reviewRound: 3),
      session(),
    ]);
    final text = utf8.decode(bytes.skip(3).toList());
    final lines =
        text.split(RegExp(r'\r?\n')).where((l) => l.isNotEmpty).toList();

    expect(lines.first, contains('در صف مرور'));
    expect(lines[1], contains('بله'));
    expect(lines[1], contains('آسان'));
    expect(lines[2], contains('خیر'));
  });

  test('Excel output is a non-empty ZIP container', () async {
    final bytes = await service.buildExcelBytesForTest([session()]);

    expect(bytes.length, greaterThan(0));
    // .xlsx is a ZIP archive; "PK" is its magic number.
    expect(bytes.take(2), [0x50, 0x4B]);
  });

  test('an empty history still produces a header-only CSV', () async {
    final bytes = await service.buildCsvBytesForTest(const []);
    final text = utf8.decode(bytes.skip(3).toList());
    final lines =
        text.split(RegExp(r'\r?\n')).where((l) => l.isNotEmpty).toList();

    expect(lines, hasLength(1));
  });

  test('CSV defuses a cell a spreadsheet would run as a formula', () async {
    final bytes = await service.buildCsvBytesForTest([
      session(
        lessonName: '@SUM(1+1)',
        notes: '=HYPERLINK("http://evil.example","x")',
      ),
    ]);
    final text = utf8.decode(bytes.skip(3).toList());
    final lines =
        text.split(RegExp(r'\r?\n')).where((l) => l.isNotEmpty).toList();

    // The lesson name opens the row; the apostrophe keeps it text in Excel.
    expect(lines[1], startsWith("'@SUM(1+1),"));
    expect(
      text,
      contains('\'=HYPERLINK(""http://evil.example"",""x"")'),
    );
  });
}
