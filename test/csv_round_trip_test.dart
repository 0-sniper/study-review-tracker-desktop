import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/features/data_management/services/backup_service.dart';
import 'package:study_review_tracker/features/data_management/services/export_service.dart';
import 'package:study_review_tracker/features/data_management/services/import_service.dart';

/// A backup the app writes is only a backup if the app can read it back. The
/// CSV writer emits human-facing Persian columns, while the importer expects
/// the Study OS backup format, so a user who exported their history could not
/// restore it into a fresh install at all.
void main() {
  sqfliteFfiInit();

  const exporter = ExportService();

  /// The fields a backup has to bring back untouched. `source` is the
  /// session's provenance (timed sitting vs queue check-off) and is restored
  /// from the CSV's `review_source` column like every other content field.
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
        s.source?.dbValue,
      ];

  /// The lesson fields the CSV carries on every row of that lesson.
  List<Object?> lessonShape(Lesson l) => [
        l.name,
        l.category,
        l.description,
        l.isArchived,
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

  Future<(List<ReviewSession>, List<Lesson>)> seed(AppDatabase db) async {
    final lessons = LessonRepository(db.db);
    final reviews = ReviewRepository(db.db);
    final math = await lessons.create('ریاضی', 'ریاضیات', 'یادداشت درس ریاضی');
    final chem = await lessons.create('شیمی', null, null);
    await lessons.setArchived(chem.lessonId!, true);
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
      source: SessionSource.timed,
      notes: 'مرور اول',
    );
    await reviews.create(
      chem.lessonId!,
      base.add(const Duration(days: 2)),
      base.add(const Duration(days: 2, hours: 1)),
      countsAsReview: true,
      fromQueue: true,
      quality: 0,
      source: SessionSource.quick,
    );
    await reviews.create(
      chem.lessonId!,
      base.add(const Duration(days: 3, seconds: 17)),
      base.add(const Duration(days: 3, seconds: 42)),
      activeDuration: const Duration(seconds: 25),
      countsAsReview: false,
      quality: 3,
      source: SessionSource.timed,
    );

    return (
      await reviews.getAll(),
      await lessons.getAll(includeArchived: true)
    );
  }

  test('the app reads back the CSV it exported, fields intact', () async {
    final source = await freshDatabase();
    try {
      final (original, originalLessons) = await seed(source);
      expect(original, hasLength(4));

      final bytes = await exporter.buildCsvBytesForTest(
        original,
        lessons: originalLessons,
      );
      final result = await () async {
        final target = await freshDatabase();
        try {
          final lessons = LessonRepository(target.db);
          final reviews = ReviewRepository(target.db);
          final service = ImportService(lessons, reviews);
          final imported = await service.importCsv(
            ImportService.decodeCsvBytes(bytes),
          );
          return (
            imported,
            await reviews.getAll(),
            await lessons.getAll(includeArchived: true),
          );
        } finally {
          await target.close();
        }
      }();

      final (importResult, restored, restoredLessons) = result;
      expect(importResult.sessionsImported, 4);
      expect(importResult.lessonsCreated, 2);
      expect(importResult.rowsSkippedInvalid, 0);
      expect(importResult.sessionsSkippedDuplicate, 0);

      final expected = original.map(shape).toList()..sort(_byStart);
      final actual = restored.map(shape).toList()..sort(_byStart);
      expect(actual, expected);

      List<Object?> byName(List<Lesson> rows) => [
            for (final lesson in rows) lessonShape(lesson),
          ];
      expect(
        byName(restoredLessons),
        byName(originalLessons),
      );
      expect(
        restoredLessons.singleWhere((l) => l.name == 'ریاضی').category,
        'ریاضیات',
      );
      expect(
        restoredLessons.singleWhere((l) => l.name == 'شیمی').isArchived,
        isTrue,
      );
    } finally {
      await source.close();
    }
  });

  test('importing the same export twice adds nothing the second time',
      () async {
    final db = await freshDatabase();
    try {
      final (original, originalLessons) = await seed(db);
      final bytes = await exporter.buildCsvBytesForTest(
        original,
        lessons: originalLessons,
      );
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

  test('importing the exported CSV twice keeps every stored field identical',
      () async {
    final source = await freshDatabase();
    final target = await freshDatabase();
    try {
      final (original, originalLessons) = await seed(source);
      final text = ImportService.decodeCsvBytes(
        await exporter.buildCsvBytesForTest(
          original,
          lessons: originalLessons,
        ),
      );
      final lessons = LessonRepository(target.db);
      final reviews = ReviewRepository(target.db);
      final service = ImportService(lessons, reviews);

      final first = await service.importCsv(text);
      expect(first.sessionsImported, 4);
      expect(first.lessonsCreated, 2);
      expect(first.invalidRows, isEmpty);
      final sessionsOnce = (await reviews.getAll()).map(shape).toList()
        ..sort(_byStart);
      final lessonsOnce = (await lessons.getAll(includeArchived: true))
          .map(lessonShape)
          .toList();

      final second = await service.importCsv(text);
      expect(second.sessionsImported, 0);
      expect(second.sessionsSkippedDuplicate, 4);
      expect(second.lessonsCreated, 0);
      expect(second.lessonsMatched, 2);
      expect(second.invalidRows, isEmpty);

      final sessionsTwice = (await reviews.getAll()).map(shape).toList()
        ..sort(_byStart);
      final lessonsTwice = (await lessons.getAll(includeArchived: true))
          .map(lessonShape)
          .toList();
      expect(sessionsTwice, sessionsOnce);
      expect(lessonsTwice, lessonsOnce);
      expect(sessionsTwice, original.map(shape).toList()..sort(_byStart));
      expect(lessonsTwice, originalLessons.map(lessonShape).toList());
    } finally {
      await source.close();
      await target.close();
    }
  });

  test(
      'an existing lesson takes category, description and archive state from the file',
      () async {
    final db = await freshDatabase();
    try {
      final lessons = LessonRepository(db.db);
      final existing =
          await lessons.create('ریاضی', 'دستهٔ قدیمی', 'توضیح قدیمی');
      await lessons.setArchived(existing.lessonId!, true);
      final service = ImportService(lessons, ReviewRepository(db.db));
      final imported = await service.importCsv(
        'lesson_id,lesson_name,review_id,review_startTime,review_endTime,'
        'review_durationSeconds,lesson_category,lesson_notes,lesson_archived,'
        'review_source\n'
        'L1,ریاضی,R1,2026-08-20T09:00:00.000Z,2026-08-20T09:30:00.000Z,'
        '1800,ریاضیات پیشرفته,توضیح تازه,false,timed\n',
      );

      expect(imported.lessonsCreated, 0);
      expect(imported.lessonsMatched, 1);
      expect(imported.sessionsImported, 1);
      final stored = (await lessons.getAll(includeArchived: true)).single;
      expect(stored.category, 'ریاضیات پیشرفته');
      expect(stored.description, 'توضیح تازه');
      expect(stored.isArchived, isFalse);
    } finally {
      await db.close();
    }
  });

  test('empty lesson cells do not erase the existing lesson fields', () async {
    final db = await freshDatabase();
    try {
      final lessons = LessonRepository(db.db);
      final existing = await lessons.create('ریاضی', 'دستهٔ من', 'توضیح من');
      await lessons.setArchived(existing.lessonId!, true);
      final service = ImportService(lessons, ReviewRepository(db.db));
      final imported = await service.importCsv(
        'lesson_id,lesson_name,review_id,review_startTime,review_endTime,'
        'review_durationSeconds,lesson_category,lesson_notes,lesson_archived,'
        'review_source\n'
        'L1,ریاضی,R1,2026-08-20T09:00:00.000Z,2026-08-20T09:30:00.000Z,'
        '1800,,,,\n',
      );

      expect(imported.lessonsMatched, 1);
      expect(imported.sessionsImported, 1);
      final stored = (await lessons.getAll(includeArchived: true)).single;
      expect(stored.category, 'دستهٔ من');
      expect(stored.description, 'توضیح من');
      expect(stored.isArchived, isTrue);
    } finally {
      await db.close();
    }
  });

  test('an old Study OS file leaves an existing archived lesson unchanged',
      () async {
    final db = await freshDatabase();
    try {
      final lessons = LessonRepository(db.db);
      final existing = await lessons.create('ریاضی', 'دسته', 'توضیح');
      await lessons.setArchived(existing.lessonId!, true);
      final service = ImportService(lessons, ReviewRepository(db.db));
      final imported = await service.importCsv(
        'lesson_id,lesson_name,review_id,review_startTime,'
        'review_durationMinutes\n'
        'L1,ریاضی,R1,2026-08-20T09:00:00.000Z,30\n',
      );

      expect(imported.sessionsImported, 1);
      final stored = (await lessons.getAll(includeArchived: true)).single;
      expect(stored.isArchived, isTrue);
      expect(stored.category, 'دسته');
      expect(stored.description, 'توضیح');
    } finally {
      await db.close();
    }
  });

  test('legacy invalid rows are reported by row number and reason', () async {
    final db = await freshDatabase();
    try {
      final service = ImportService(
        LessonRepository(db.db),
        ReviewRepository(db.db),
      );
      final imported = await service.importCsv(
        'درس,تاریخ,زمان شروع,زمان پایان,مدت (دقیقه),یادداشت,در صف مرور,'
        'بازخورد,راند\n'
        'ریاضی,۱۴۰۵/۰۵/۲۹,۱۲:۳۰,۱۳:۰۰,30.0,,خیر,—,\n'
        'ریاضی,نامعتبر,۱۲:۳۰,۱۳:۰۰,30.0,,خیر,—,\n'
        'ریاضی,۱۴۰۵/۰۵/۳۰,۱۲:۳۰,۱۳:۰۰,abc,,خیر,—,\n'
        'ریاضی,۱۴۰۵/۰۵/۳۱,۱۲:۳۰,۱۳:۰۰,30.0,,خیر,—,\n',
      );

      expect(imported.sessionsImported, 2);
      expect(imported.rowsSkippedInvalid, 2);
      expect(
        imported.invalidRows.map((issue) => issue.rowNumber).toList(),
        [3, 4],
      );
      expect(imported.invalidRows[0].reason, contains('تاریخ'));
      expect(imported.invalidRows[1].reason, contains('مدت'));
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

  test('machine columns with Persian digits and spaces restore the row',
      () async {
    final db = await freshDatabase();
    try {
      final service = ImportService(
        LessonRepository(db.db),
        ReviewRepository(db.db),
      );
      // The same backup, re-saved by a Persian-locale spreadsheet: digits in
      // the Persian form, spaces around cells, an uppercase flag.
      final imported = await service.importCsv(
        'lesson_id,lesson_name,review_id,review_startTime,review_endTime,'
        'review_durationSeconds,review_durationMinutes,review_notes,'
        'review_countsAsReview,review_quality,review_round,review_queueNo\n'
        'L1,ریاضی,R1, 2026-08-20T09:00:00.000Z ,'
        '2026-08-20T09:30:00.000Z, ۱۸۰۰ ,۳۰,یادداشت, TRUE ,۲,۳,۴\n',
      );

      expect(imported.sessionsImported, 1);
      expect(imported.rowsSkippedInvalid, 0);
      final stored = (await ReviewRepository(db.db).getAll()).single;
      expect(stored.durationSeconds, 1800);
      expect(stored.notes, 'یادداشت');
      expect(stored.countsAsReview, isTrue);
      expect(stored.quality, 2);
      expect(stored.reviewRound, 3);
      expect(stored.queueReviewNo, 4);
    } finally {
      await db.close();
    }
  });

  test('a Study OS backup with Persian minutes still imports', () async {
    final db = await freshDatabase();
    try {
      final service = ImportService(
        LessonRepository(db.db),
        ReviewRepository(db.db),
      );
      final imported = await service.importCsv(
        'lesson_id,lesson_name,review_id,review_startTime,'
        'review_durationMinutes\n'
        'L1,ریاضی,R1,2026-08-20T09:00:00.000Z,۳۰\n',
      );

      expect(imported.sessionsImported, 1);
      expect(imported.rowsSkippedInvalid, 0);
      expect(
        (await ReviewRepository(db.db).getAll()).single.durationSeconds,
        1800,
      );
    } finally {
      await db.close();
    }
  });

  test('the legacy sheet reads Persian decimal minutes', () async {
    final db = await freshDatabase();
    try {
      final service = ImportService(
        LessonRepository(db.db),
        ReviewRepository(db.db),
      );
      final imported = await service.importCsv(
        'درس,تاریخ,زمان شروع,زمان پایان,مدت (دقیقه),یادداشت,در صف مرور,'
        'بازخورد,راند\n'
        'ریاضی,۱۴۰۵/۰۵/۲۹,۱۲:۳۰,,۳۰٫۵,,خیر,—,\n',
      );

      expect(imported.sessionsImported, 1);
      expect(imported.rowsSkippedInvalid, 0);
      expect(
        (await ReviewRepository(db.db).getAll()).single.durationSeconds,
        1830,
      );
    } finally {
      await db.close();
    }
  });

  test('a legacy sheet drops an impossible round and keeps a valid one',
      () async {
    final db = await freshDatabase();
    try {
      final service = ImportService(
        LessonRepository(db.db),
        ReviewRepository(db.db),
      );
      final imported = await service.importCsv(
        'درس,تاریخ,زمان شروع,زمان پایان,مدت (دقیقه),یادداشت,در صف مرور,'
        'بازخورد,راند\n'
        'ریاضی,۱۴۰۵/۰۵/۲۹,۱۲:۳۰,۱۳:۰۰,30.0,,خیر,—,۰\n'
        'ریاضی,۱۴۰۵/۰۵/۳۰,۱۲:۳۰,۱۳:۰۰,30.0,,خیر,—,۴\n',
      );

      expect(imported.sessionsImported, 2);
      final stored = await ReviewRepository(db.db).getAll()
        ..sort((a, b) => a.startTime.compareTo(b.startTime));
      expect(stored.first.reviewRound, isNull);
      expect(stored.last.reviewRound, 4);
    } finally {
      await db.close();
    }
  });

  test(
      'a legacy sheet whose rows are all invalid reports them, not a wrong file type',
      () async {
    final db = await freshDatabase();
    try {
      final service = ImportService(
        LessonRepository(db.db),
        ReviewRepository(db.db),
      );
      final imported = await service.importCsv(
        'درس,تاریخ,زمان شروع,زمان پایان,مدت (دقیقه),یادداشت,در صف مرور,'
        'بازخورد,راند\n'
        'ریاضی,نامعتبر,۱۲:۳۰,۱۳:۰۰,30.0,,خیر,—,\n',
      );

      expect(imported.sessionsImported, 0);
      expect(imported.rowsSkippedInvalid, 1);
    } finally {
      await db.close();
    }
  });

  test('the legacy sheet honors the review-queue choice in the dialog',
      () async {
    final db = await freshDatabase();
    try {
      final service = ImportService(
        LessonRepository(db.db),
        ReviewRepository(db.db),
      );
      // An old sheet whose queue column is empty: the dialog's choice is the
      // only source for the flag. An explicit «خیر» still stays false.
      final imported = await service.importCsv(
        'درس,تاریخ,زمان شروع,زمان پایان,مدت (دقیقه),یادداشت,در صف مرور,'
        'بازخورد,راند\n'
        'ریاضی,۱۴۰۵/۰۵/۲۹,۱۲:۳۰,۱۳:۰۰,30.0,,,,\n'
        'ریاضی,۱۴۰۵/۰۵/۳۰,۱۲:۳۰,۱۳:۰۰,30.0,,خیر,,\n',
        countsAsReview: true,
      );

      expect(imported.sessionsImported, 2);
      final stored = await ReviewRepository(db.db).getAll()
        ..sort((a, b) => a.startTime.compareTo(b.startTime));
      expect(stored.first.countsAsReview, isTrue);
      expect(stored.last.countsAsReview, isFalse);
    } finally {
      await db.close();
    }
  });

  test('a legacy row with an impossible Jalali date is skipped, not shifted',
      () async {
    final db = await freshDatabase();
    try {
      final service = ImportService(
        LessonRepository(db.db),
        ReviewRepository(db.db),
      );
      // Mehr has 30 days, Esfand never has 31, and year 3000 is outside the
      // supported calendar range (it used to throw out of the whole import).
      final imported = await service.importCsv(
        'درس,تاریخ,زمان شروع,زمان پایان,مدت (دقیقه),یادداشت,در صف مرور,'
        'بازخورد,راند\n'
        'ریاضی,۱۴۰۵/۰۷/۳۱,۱۲:۳۰,۱۳:۰۰,30.0,,خیر,—,\n'
        'ریاضی,۱۴۰۵/۱۲/۳۱,۱۲:۳۰,۱۳:۰۰,30.0,,خیر,—,\n'
        'ریاضی,۳۰۰۰/۰۱/۰۱,۱۲:۳۰,۱۳:۰۰,30.0,,خیر,—,\n'
        'ریاضی,۱۴۰۵/۰۵/۲۹,۱۲:۳۰,۱۳:۰۰,30.0,,خیر,—,\n',
      );

      expect(imported.sessionsImported, 1);
      expect(imported.rowsSkippedInvalid, 3);
      final stored = (await ReviewRepository(db.db).getAll()).single;
      expect(
        DateTime.parse(stored.startTime).toLocal(),
        DateTime(2026, 8, 20, 12, 30),
      );
    } finally {
      await db.close();
    }
  });

  test('a legacy row with a non-finite minute count is invalid, not a crash',
      () async {
    final db = await freshDatabase();
    try {
      final service = ImportService(
        LessonRepository(db.db),
        ReviewRepository(db.db),
      );
      final imported = await service.importCsv(
        'درس,تاریخ,زمان شروع,زمان پایان,مدت (دقیقه),یادداشت,در صف مرور,'
        'بازخورد,راند\n'
        'ریاضی,۱۴۰۵/۰۵/۲۹,۱۲:۳۰,,Infinity,,خیر,—,\n'
        'ریاضی,۱۴۰۵/۰۵/۳۰,۱۲:۳۰,۱۳:۰۰,30.0,,خیر,—,\n',
      );

      expect(imported.sessionsImported, 1);
      expect(imported.rowsSkippedInvalid, 1);
    } finally {
      await db.close();
    }
  });

  test('a round trip keeps notes and names that open with a formula character',
      () async {
    final source = await freshDatabase();
    try {
      final lessons = LessonRepository(source.db);
      final reviews = ReviewRepository(source.db);
      final tricky = await lessons.create('+HYPERLINK("http://x")', null, null);
      final base = DateTime.utc(2026, 8, 20, 9);
      await reviews.create(
        tricky.lessonId!,
        base,
        base.add(const Duration(minutes: 10)),
        notes: '=1+1',
      );
      await reviews.create(
        tricky.lessonId!,
        base.add(const Duration(days: 1)),
        base.add(const Duration(days: 1, minutes: 10)),
        notes: "'-x",
      );
      await reviews.create(
        tricky.lessonId!,
        base.add(const Duration(days: 2)),
        base.add(const Duration(days: 2, minutes: 10)),
        notes: '\t=cmd',
      );

      final original = await reviews.getAll();
      final originalLessons = await lessons.getAll(includeArchived: true);
      final bytes = await exporter.buildCsvBytesForTest(
        original,
        lessons: originalLessons,
      );
      // The sheet still neutralises formulas for a spreadsheet reader.
      final text = ImportService.decodeCsvBytes(bytes);
      expect(text, contains("'=1+1"));
      expect(text, contains("'+HYPERLINK"));
      // Re-importing restores the exact text the user typed.
      final target = await freshDatabase();
      try {
        final service = ImportService(
          LessonRepository(target.db),
          ReviewRepository(target.db),
        );
        await service.importCsv(text);
        final restored = await ReviewRepository(target.db).getAll()
          ..sort((a, b) => a.startTime.compareTo(b.startTime));
        expect(
          restored.map((s) => s.notes).toList(),
          ['=1+1', "'-x", '\t=cmd'],
        );
        expect(restored.first.lessonName, '+HYPERLINK("http://x")');
      } finally {
        await target.close();
      }
    } finally {
      await source.close();
    }
  });

  test('a lesson with no sessions still travels in the export', () async {
    final source = await freshDatabase();
    try {
      final lessons = LessonRepository(source.db);
      final reviews = ReviewRepository(source.db);
      final math = await lessons.create('ریاضی', null, null);
      await lessons.create('هندسه', 'ریاضی', 'بدون مرور');
      final base = DateTime.utc(2026, 8, 20, 9);
      await reviews.create(
        math.lessonId!,
        base,
        base.add(const Duration(minutes: 10)),
      );
      final original = await reviews.getAll();
      final originalLessons = await lessons.getAll(includeArchived: true);
      expect(originalLessons, hasLength(2));

      final bytes = await exporter.buildCsvBytesForTest(
        original,
        lessons: originalLessons,
      );
      final target = await freshDatabase();
      try {
        final service = ImportService(
          LessonRepository(target.db),
          ReviewRepository(target.db),
        );
        final imported = await service.importCsv(
          ImportService.decodeCsvBytes(bytes),
        );
        expect(imported.lessonsCreated, 2);
        expect(imported.sessionsImported, 1);
        expect(imported.rowsSkippedInvalid, 0);
        final restored =
            await LessonRepository(target.db).getAll(includeArchived: true);
        expect(restored.map((l) => l.name), containsAll(['ریاضی', 'هندسه']));
        final geometry = restored.singleWhere((l) => l.name == 'هندسه');
        expect(geometry.category, 'ریاضی');
        expect(geometry.description, 'بدون مرور');
      } finally {
        await target.close();
      }
    } finally {
      await source.close();
    }
  });

  test('a Study OS note that opens with an apostrophe is left unchanged',
      () async {
    final db = await freshDatabase();
    try {
      final service = ImportService(
        LessonRepository(db.db),
        ReviewRepository(db.db),
      );
      final imported = await service.importCsv(
        'lesson_id,lesson_name,review_id,review_startTime,'
        'review_durationMinutes,review_sessionName\n'
        "L1,ریاضی,R1,2026-08-20T09:00:00.000Z,30,'فصل اول\n",
      );
      expect(imported.sessionsImported, 1);
      expect((await ReviewRepository(db.db).getAll()).single.notes, "'فصل اول");
    } finally {
      await db.close();
    }
  });

  test(
      'review_source restores timed and quick provenance and leaves unknown empty',
      () async {
    final db = await freshDatabase();
    try {
      final service = ImportService(
        LessonRepository(db.db),
        ReviewRepository(db.db),
      );
      final imported = await service.importCsv(
        'lesson_id,lesson_name,review_id,review_startTime,review_endTime,'
        'review_durationSeconds,review_source\n'
        'L1,ریاضی,R1,2026-08-20T09:00:00.000Z,2026-08-20T09:30:00.000Z,'
        '1800,timed\n'
        'L1,ریاضی,R2,2026-08-21T09:00:00.000Z,2026-08-21T09:15:00.000Z,'
        '900, quick \n'
        'L1,ریاضی,R3,2026-08-22T09:00:00.000Z,2026-08-22T09:30:00.000Z,'
        '1800,from-an-older-client\n'
        'L1,ریاضی,R4,2026-08-23T09:00:00.000Z,2026-08-23T09:30:00.000Z,'
        '1800,\n',
      );

      expect(imported.sessionsImported, 4);
      expect(imported.invalidRows, isEmpty);
      final stored = await ReviewRepository(db.db).getAll()
        ..sort((a, b) => a.startTime.compareTo(b.startTime));
      expect(stored.map((s) => s.source).toList(), [
        SessionSource.timed,
        SessionSource.quick,
        null,
        null,
      ]);
    } finally {
      await db.close();
    }
  });

  test('the legacy sheet has no session type; its rows keep unknown provenance',
      () async {
    final db = await freshDatabase();
    try {
      final service = ImportService(
        LessonRepository(db.db),
        ReviewRepository(db.db),
      );
      final imported = await service.importCsv(
        'درس,تاریخ,زمان شروع,زمان پایان,مدت (دقیقه),یادداشت,در صف مرور,'
        'بازخورد,راند\n'
        'ریاضی,۱۴۰۵/۰۵/۲۹,۱۲:۳۰,۱۳:۰۰,30.0,,خیر,—,\n',
      );

      expect(imported.sessionsImported, 1);
      expect(imported.invalidRows, isEmpty);
      expect((await ReviewRepository(db.db).getAll()).single.source, isNull);
    } finally {
      await db.close();
    }
  });

  test('the legacy 9-column sheet restores every field it carries', () async {
    final db = await freshDatabase();
    try {
      final service = ImportService(
        LessonRepository(db.db),
        ReviewRepository(db.db),
      );
      final imported = await service.importCsv(
        'درس,تاریخ,زمان شروع,زمان پایان,مدت (دقیقه),یادداشت,در صف مرور,'
        'بازخورد,راند\n'
        'ریاضی,۱۴۰۵/۰۵/۲۹,۱۲:۳۰,۱۳:۰۰,30.0,"فصل ۱، تمرین",بله,آسان,3\n'
        'شیمی,۱۴۰۵/۰۵/۳۰,۰۹:۰۰,,1.5,,خیر,,\n',
      );

      expect(imported.lessonsCreated, 2);
      expect(imported.sessionsImported, 2);
      expect(imported.rowsSkippedInvalid, 0);
      final stored = await ReviewRepository(db.db).getAll()
        ..sort((a, b) => a.startTime.compareTo(b.startTime));

      final first = stored.first;
      expect(first.lessonName, 'ریاضی');
      expect(
        DateTime.parse(first.startTime).toLocal(),
        DateTime(2026, 8, 20, 12, 30),
      );
      expect(
        DateTime.parse(first.endTime).toLocal(),
        DateTime(2026, 8, 20, 13, 0),
      );
      expect(first.durationSeconds, 1800);
      expect(first.notes, 'فصل ۱، تمرین');
      expect(first.countsAsReview, isTrue);
      expect(first.quality, 2);
      expect(first.reviewRound, 3);
      expect(first.queueReviewNo, isNull);

      final second = stored.last;
      expect(second.lessonName, 'شیمی');
      expect(second.durationSeconds, 90);
      expect(
        DateTime.parse(second.endTime).toLocal(),
        DateTime(2026, 8, 21, 9, 1, 30),
      );
      expect(second.notes, isNull);
      expect(second.countsAsReview, isFalse);
      expect(second.quality, isNull);
      expect(second.reviewRound, isNull);
    } finally {
      await db.close();
    }
  });

  test('an exported row\'s queue flag beats the dialog choice on restore',
      () async {
    final source = await freshDatabase();
    try {
      final (original, originalLessons) = await seed(source);
      final bytes = await exporter.buildCsvBytesForTest(
        original,
        lessons: originalLessons,
      );
      final target = await freshDatabase();
      try {
        final service = ImportService(
          LessonRepository(target.db),
          ReviewRepository(target.db),
        );
        // The dialog asks to flag everything, but a backup that says «خیر»
        // for a row has to restore that row exactly.
        await service.importCsv(
          ImportService.decodeCsvBytes(bytes),
          countsAsReview: true,
        );
        final restored = await ReviewRepository(target.db).getAll()
          ..sort((a, b) => a.startTime.compareTo(b.startTime));
        expect(
          restored.map((s) => s.countsAsReview).toList(),
          [false, true, true, false],
        );
      } finally {
        await target.close();
      }
    } finally {
      await source.close();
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

  test(
      'a row whose end time is not after its start is rejected, like a JSON backup',
      () async {
    final db = await freshDatabase();
    try {
      final service = ImportService(
        LessonRepository(db.db),
        ReviewRepository(db.db),
      );
      final imported = await service.importCsv(
        'lesson_id,lesson_name,review_id,review_startTime,review_endTime,'
        'review_durationSeconds\n'
        'L1,ریاضی,R1,2026-08-20T09:00:00.000Z,2026-08-20T09:30:00.000Z,1800\n'
        'L1,ریاضی,R2,2026-08-20T10:00:00.000Z,2026-08-20T09:00:00.000Z,600\n'
        'L1,ریاضی,R3,2026-08-20T11:00:00.000Z,2026-08-20T11:00:00.000Z,600\n'
        'L1,ریاضی,R4,2026-08-20T12:00:00.000Z,,600\n',
      );

      expect(imported.sessionsImported, 2);
      expect(imported.rowsSkippedInvalid, 2);
      expect(
        imported.invalidRows.map((issue) => issue.rowNumber).toList(),
        [3, 4],
      );
      for (final issue in imported.invalidRows) {
        expect(issue.reason, 'زمان پایان مرور باید بعد از زمان شروع باشد');
      }
      final stored = await ReviewRepository(db.db).getAll()
        ..sort((a, b) => a.startTime.compareTo(b.startTime));
      expect(stored, hasLength(2));
      for (final session in stored) {
        expect(
          DateTime.parse(session.endTime)
              .isAfter(DateTime.parse(session.startTime)),
          isTrue,
        );
      }
      // No end time in the file: the duration still supplies one.
      expect(
        DateTime.parse(stored.last.endTime)
            .difference(DateTime.parse(stored.last.startTime)),
        const Duration(minutes: 10),
      );

      // The JSON backup restore applies the same rule with the same wording.
      final backup = await const BackupService().decodeBackupText(
        jsonEncode({
          'format': backupFormatTag,
          'version': backupFormatVersion,
          'lessons': [
            {
              'syncId': 'L1',
              'name': 'فیزیک',
              'createdAt': '2026-08-01T08:00:00.000Z',
            },
          ],
          'reviews': [
            {
              'syncId': 'R1',
              'lessonSyncId': 'L1',
              'startTime': '2026-08-20T10:00:00.000Z',
              'endTime': '2026-08-20T09:00:00.000Z',
              'durationSeconds': 600,
              'createdAt': '2026-08-20T10:10:00.000Z',
            },
          ],
        }),
      );
      final preview = await const BackupService().previewBackup(db.db, backup);
      expect(preview.sessionsAdded, 0);
      expect(preview.issues.single.reason, imported.invalidRows.first.reason);
    } finally {
      await db.close();
    }
  });
}

int _byStart(List<Object?> a, List<Object?> b) =>
    (a[1] as String).compareTo(b[1] as String);
