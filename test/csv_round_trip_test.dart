import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/data/app_database.dart';
import 'package:study_review_tracker/data/lesson_repository.dart';
import 'package:study_review_tracker/data/review_repository.dart';
import 'package:study_review_tracker/models/review_session.dart';
import 'package:study_review_tracker/services/export_service.dart';
import 'package:study_review_tracker/services/import_service.dart';

/// A backup the app writes is only a backup if the app can read it back. The
/// CSV writer emits human-facing Persian columns, while the importer expects
/// the Study OS backup format, so a user who exported their history could not
/// restore it into a fresh install at all.
void main() {
  sqfliteFfiInit();

  const exporter = ExportService();

  /// The fields a backup has to bring back untouched.
  List<Object?> shape(ReviewSession s) => [
        s.lessonName,
        s.startTime,
        s.endTime,
        s.durationSeconds,
        s.notes,
        s.countsAsReview,
        s.quality,
        s.reviewRound,
        s.queueReviewNo,
      ];

  // `inMemoryDatabasePath` is shared by every open in one isolate, so a
  // "fresh" import target has to be a real file of its own.
  final tempDirs = <Directory>[];

  Future<AppDatabase> freshDatabase() async {
    final dir = Directory.systemTemp.createTempSync('srt_round_trip_');
    tempDirs.add(dir);
    return AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: '${dir.path}/study_tracker.db',
    );
  }

  tearDown(() {
    for (final dir in tempDirs) {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
    tempDirs.clear();
  });

  Future<List<ReviewSession>> seed(AppDatabase db) async {
    final lessons = LessonRepository(db.db);
    final reviews = ReviewRepository(db.db);
    final math = await lessons.create('ریاضی', null, null);
    final chem = await lessons.create('شیمی', null, null);
    final base = DateTime.utc(2026, 8, 20, 9);

    await reviews.create(
      math.lessonId!,
      base,
      base.add(const Duration(seconds: 90)),
      notes: 'فصل ۱، تمرین\n"سخت"',
    );
    await reviews.create(
      math.lessonId!,
      base.add(const Duration(days: 1)),
      base.add(const Duration(days: 1, minutes: 30)),
      countsAsReview: true,
      reviewRound: 2,
      quality: 2,
      notes: 'مرور اول',
    );
    await reviews.create(
      chem.lessonId!,
      base.add(const Duration(days: 2)),
      base.add(const Duration(days: 2, hours: 1)),
      countsAsReview: true,
      fromQueue: true,
      quality: 0,
    );
    await reviews.create(
      chem.lessonId!,
      base.add(const Duration(days: 3, seconds: 17)),
      base.add(const Duration(days: 3, seconds: 42)),
      activeDuration: const Duration(seconds: 25),
      countsAsReview: false,
      quality: 3,
    );

    return reviews.getAll();
  }

  test('the app reads back the CSV it exported, fields intact', () async {
    final source = await freshDatabase();
    try {
      final original = await seed(source);
      expect(original, hasLength(4));

      final bytes = await exporter.buildCsvBytesForTest(original);
      final result = await () async {
        final target = await freshDatabase();
        try {
          final lessons = LessonRepository(target.db);
          final reviews = ReviewRepository(target.db);
          final service = ImportService(lessons, reviews);
          final imported = await service.importCsv(
            ImportService.decodeCsvBytes(bytes),
          );
          return (imported, await reviews.getAll());
        } finally {
          await target.close();
        }
      }();

      final (importResult, restored) = result;
      expect(importResult.sessionsImported, 4);
      expect(importResult.lessonsCreated, 2);
      expect(importResult.rowsSkippedInvalid, 0);
      expect(importResult.sessionsSkippedDuplicate, 0);

      final expected = original.map(shape).toList()..sort(_byStart);
      final actual = restored.map(shape).toList()..sort(_byStart);
      expect(actual, expected);
    } finally {
      await source.close();
    }
  });

  test('importing the same export twice adds nothing the second time',
      () async {
    final db = await freshDatabase();
    try {
      final original = await seed(db);
      final bytes = await exporter.buildCsvBytesForTest(original);
      final service = ImportService(
        LessonRepository(db.db),
        ReviewRepository(db.db),
      );
      final text = ImportService.decodeCsvBytes(bytes);

      // The source rows are already in this database: nothing may duplicate.
      final repeat = await service.importCsv(text);
      expect(repeat.sessionsImported, 0);
      expect(repeat.sessionsSkippedDuplicate, 4);
      expect(await ReviewRepository(db.db).getAll(), hasLength(4));
    } finally {
      await db.close();
    }
  });

  test('an export from an older version is still readable', () async {
    final db = await freshDatabase();
    try {
      final service = ImportService(
        LessonRepository(db.db),
        ReviewRepository(db.db),
      );
      // The nine-column sheet v1.5.31 wrote: Persian headers, Jalali date,
      // Persian digits, labels instead of ids.
      final imported = await service.importCsv(
        'درس,تاریخ,زمان شروع,زمان پایان,مدت (دقیقه),یادداشت,در صف مرور,'
        'بازخورد,راند\n'
        'ریاضی,۱۴۰۵/۰۵/۲۹,۱۲:۳۰,۱۳:۰۰,30.0,"فصل ۱، تمرین",بله,آسان,3\n'
        'ریاضی,۱۴۰۵/۰۵/۳۰,۰۹:۰۰,۰۹:۰۱,1.5,,خیر,—\n',
      );

      expect(imported.sessionsImported, 2);
      expect(imported.rowsSkippedInvalid, 0);
      final stored = await ReviewRepository(db.db).getAll()
        ..sort((a, b) => a.startTime.compareTo(b.startTime));

      final first = stored.first;
      expect(first.durationSeconds, 1800);
      expect(first.countsAsReview, isTrue);
      expect(first.quality, 2);
      expect(first.reviewRound, 3);
      expect(first.notes, 'فصل ۱، تمرین');
      expect(
        DateTime.parse(first.startTime).toLocal(),
        DateTime(2026, 8, 20, 12, 30),
      );

      final second = stored.last;
      expect(second.durationSeconds, 90);
      expect(second.countsAsReview, isFalse);
      expect(second.quality, isNull);
      expect(second.reviewRound, isNull);
    } finally {
      await db.close();
    }
  });

  test('a Study OS backup still imports after the round-trip change', () async {
    final db = await freshDatabase();
    try {
      final service = ImportService(
        LessonRepository(db.db),
        ReviewRepository(db.db),
      );
      final imported = await service.importCsv(
        'lesson_id,lesson_name,lesson_notes,lesson_createdAt,review_id,'
        'review_startTime,review_durationMinutes,review_sessionName\n'
        'L1,زیست‌شناسی,,2026-08-01T08:00:00.000Z,R1,'
        '2026-08-20T09:00:00.000Z,30,فصل ۱\n',
      );

      expect(imported.sessionsImported, 1);
      final stored = await ReviewRepository(db.db).getAll();
      expect(stored.single.durationSeconds, 1800);
      expect(stored.single.notes, 'فصل ۱');
      expect(stored.single.countsAsReview, isFalse);
    } finally {
      await db.close();
    }
  });
}

int _byStart(List<Object?> a, List<Object?> b) =>
    (a[1] as String).compareTo(b[1] as String);
