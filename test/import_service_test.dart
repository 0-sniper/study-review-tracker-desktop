import 'package:study_review_tracker/shared/data/exceptions.dart';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/features/data_management/services/import_service.dart';

/// Import is the path most user data arrives through, and re-importing the
/// same file must be a no-op. Previously untested.
void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late ImportService importService;
  late LessonRepository lessons;
  late ReviewRepository reviews;

  setUp(() async {
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    lessons = LessonRepository(appDatabase.db);
    reviews = ReviewRepository(appDatabase.db);
    importService = ImportService(lessons, reviews);
  });

  tearDown(() async {
    await appDatabase.close();
  });

  const header =
      'lesson_id,lesson_name,lesson_notes,lesson_createdAt,review_id,'
      'review_startTime,review_durationMinutes,review_sessionName';

  String csv(List<String> rows) => '$header\n${rows.join('\n')}';

  test('imports lessons and their sessions', () async {
    final result = await importService.importCsv(
      csv([
        'L1,ریاضی,یادداشت,2026-08-01T08:00:00.000Z,R1,2026-08-20T09:00:00.000Z,30,فصل ۱',
        'L1,ریاضی,یادداشت,2026-08-01T08:00:00.000Z,R2,2026-08-21T09:00:00.000Z,45,فصل ۲',
        'L2,فیزیک,,2026-08-02T08:00:00.000Z,R3,2026-08-22T09:00:00.000Z,20,',
      ]),
    );

    expect(result.lessonsCreated, 2);
    expect(result.lessonsMatched, 0);
    expect(result.sessionsImported, 3);
    expect(result.sessionsSkippedDuplicate, 0);
    expect(result.rowsSkippedInvalid, 0);

    expect(await lessons.getAll(), hasLength(2));
    final stored = await reviews.getAll();
    expect(stored, hasLength(3));
    expect(
      stored.map((s) => s.durationSeconds),
      containsAll([1800, 2700, 1200]),
    );
  });

  test('re-importing the same file changes nothing', () async {
    final content = csv([
      'L1,ریاضی,,2026-08-01T08:00:00.000Z,R1,2026-08-20T09:00:00.000Z,30,فصل ۱',
      'L1,ریاضی,,2026-08-01T08:00:00.000Z,R2,2026-08-21T09:00:00.000Z,45,فصل ۲',
    ]);

    await importService.importCsv(content);
    final second = await importService.importCsv(content);

    expect(second.lessonsCreated, 0);
    expect(second.lessonsMatched, 1);
    expect(second.sessionsImported, 0);
    expect(second.sessionsSkippedDuplicate, 2);
    expect(await reviews.getAll(), hasLength(2));
  });

  test('merges into an existing lesson by case-insensitive name', () async {
    await lessons.create('ریاضی', null, null);

    final result = await importService.importCsv(
      csv([
        'L1,ریاضی,,2026-08-01T08:00:00.000Z,R1,2026-08-20T09:00:00.000Z,30,',
      ]),
    );

    expect(result.lessonsCreated, 0);
    expect(result.lessonsMatched, 1);
    expect(await lessons.getAll(), hasLength(1));
  });

  test(
    'a name that differs only outside ASCII case stays a separate lesson',
    () async {
      // The database's rule is `name COLLATE NOCASE UNIQUE`, and SQLite's
      // NOCASE folds the 26 ASCII letters only: it stores "Café" and "CAFÉ"
      // as two different lessons. The import compared names with Dart's
      // `toLowerCase()`, which folds É/é too, so it matched the second name
      // against the first lesson and attached its sessions to the wrong one.
      await lessons.create('Café', null, null);

      final result = await importService.importCsv(
        csv([
          'L1,CAFÉ,,2026-08-01T08:00:00.000Z,R1,2026-08-20T09:00:00.000Z,30,',
        ]),
      );

      expect(result.lessonsCreated, 1);
      expect(result.lessonsMatched, 0);
      final names = (await lessons.getAll(includeArchived: true))
          .map((lesson) => lesson.name)
          .toList();
      expect(names, hasLength(2));
      expect(names, contains('CAFÉ'));
    },
  );

  test(
    'an imported title past the editor ceiling is stored at a title it accepts',
    () async {
      final longName = List.filled(250, 'ب').join();
      final result = await importService.importCsv(
        csv([
          'L1,$longName,,2026-08-01T08:00:00.000Z,R1,2026-08-20T09:00:00.000Z,30,',
        ]),
      );

      expect(result.lessonsCreated, 1);
      final row = (await appDatabase.db.query('lessons')).single;
      final stored = row['name'] as String;
      expect(stored.length, lessThanOrEqualTo(200));
      await lessons.update(row['lesson_id'] as int, stored, null, null);
    },
  );

  test(
    'two source ids sharing one name collapse into a single lesson',
    () async {
      final result = await importService.importCsv(
        csv([
          'L1,ریاضی,,2026-08-01T08:00:00.000Z,R1,2026-08-20T09:00:00.000Z,30,',
          'L2,ریاضی,,2026-08-01T08:00:00.000Z,R2,2026-08-21T09:00:00.000Z,30,',
        ]),
      );

      expect(await lessons.getAll(), hasLength(1));
      expect(result.sessionsImported, 2);
    },
  );

  test('a duplicated start time within one file is imported once', () async {
    final result = await importService.importCsv(
      csv([
        'L1,ریاضی,,2026-08-01T08:00:00.000Z,R1,2026-08-20T09:00:00.000Z,30,',
        'L1,ریاضی,,2026-08-01T08:00:00.000Z,R2,2026-08-20T09:00:00.000Z,30,',
      ]),
    );

    expect(result.sessionsImported, 1);
    expect(result.sessionsSkippedDuplicate, 1);
    expect(await reviews.getAll(), hasLength(1));
  });

  test('invalid rows are counted and skipped, not fatal', () async {
    final result = await importService.importCsv(
      csv([
        'L1,ریاضی,,2026-08-01T08:00:00.000Z,R1,2026-08-20T09:00:00.000Z,30,',
        'L1,ریاضی,,2026-08-01T08:00:00.000Z,R2,not-a-date,30,',
        'L1,ریاضی,,2026-08-01T08:00:00.000Z,R3,2026-08-21T09:00:00.000Z,0,',
        'L1,ریاضی,,2026-08-01T08:00:00.000Z,R4,2026-08-22T09:00:00.000Z,abc,',
      ]),
    );

    expect(result.sessionsImported, 1);
    expect(result.rowsSkippedInvalid, 3);
  });

  test('invalid rows report their 1-based row number and reason', () async {
    final result = await importService.importCsv(
      csv([
        'L1,ریاضی,,2026-08-01T08:00:00.000Z,R1,2026-08-20T09:00:00.000Z,30,',
        'L1,ریاضی,,2026-08-01T08:00:00.000Z,R2,not-a-date,30,',
        'L1,ریاضی,,2026-08-01T08:00:00.000Z,R3,2026-08-21T09:00:00.000Z,abc,',
        'L1,ریاضی,,2026-08-01T08:00:00.000Z,R4,2026-08-22T09:00:00.000Z,30,,extra',
        'L1,ریاضی,,2026-08-01T08:00:00.000Z,R5,,30,',
        'L1,ریاضی,توضیح,2026-08-01T08:00:00.000Z',
        'L1,ریاضی,,2026-08-01T08:00:00.000Z,R6,2026-08-23T09:00:00.000Z,30,',
      ]),
    );

    expect(result.sessionsImported, 2);
    expect(result.rowsSkippedInvalid, 5);
    expect(
      result.invalidRows.map((issue) => issue.rowNumber).toList(),
      [3, 4, 5, 6, 7],
    );
    expect(result.invalidRows[0].reason, contains('تاریخ'));
    expect(result.invalidRows[1].reason, contains('مدت'));
    expect(result.invalidRows[2].reason, contains('ستون'));
    expect(result.invalidRows[3].reason, contains('زمان شروع'));
    expect(result.invalidRows[4].reason, contains('ستون'));
    expect(result.invalidRowLabels, hasLength(5));
    expect(result.invalidRowLabels.first, contains('۳'));
  });

  test(
      'a Study OS file has no session type; every row stays with unknown provenance',
      () async {
    final result = await importService.importCsv(
      csv([
        'L1,ریاضی,,2026-08-01T08:00:00.000Z,R1,2026-08-20T09:00:00.000Z,30,فصل ۱',
      ]),
    );

    expect(result.sessionsImported, 1);
    expect(result.invalidRows, isEmpty);
    final stored = (await reviews.getAll()).single;
    expect(stored.notes, 'فصل ۱');
    expect(stored.source, isNull);
  });

  test('a lesson row with no reviews still creates the lesson', () async {
    final result = await importService.importCsv(
      csv(['L1,ریاضی,توضیح,2026-08-01T08:00:00.000Z,,,,']),
    );

    expect(result.lessonsCreated, 1);
    expect(result.sessionsImported, 0);
    expect(await lessons.getAll(), hasLength(1));
  });

  test('quoted fields containing commas are parsed correctly', () async {
    await importService.importCsv(
      csv([
        'L1,"ریاضی, پیشرفته",,2026-08-01T08:00:00.000Z,R1,2026-08-20T09:00:00.000Z,30,"فصل ۱, بخش ۲"',
      ]),
    );

    expect((await lessons.getAll()).single.name, 'ریاضی, پیشرفته');
    expect((await reviews.getAll()).single.notes, 'فصل ۱, بخش ۲');
  });

  test('a UTF-8 BOM at the start of the file is stripped', () async {
    final result = await importService.importCsv(
      '\uFEFF${csv([
            'L1,ریاضی,,2026-08-01T08:00:00.000Z,R1,2026-08-20T09:00:00.000Z,30,',
          ])}',
    );

    expect(result.lessonsCreated, 1);
    expect((await lessons.getAll()).single.name, 'ریاضی');
  });

  test('a file with no data rows is rejected with a Persian message', () async {
    await expectLater(
      importService.importCsv(header),
      throwsA(
        isA<Exception>().having(
          (e) => e.toString(),
          'message',
          contains('CSV'),
        ),
      ),
    );
  });

  test('a file missing the required columns is rejected', () async {
    await expectLater(
      importService.importCsv('a,b,c\n1,2,3'),
      throwsA(isA<Exception>()),
    );
  });

  test('a quoted field containing an embedded newline is parsed as one row',
      () async {
    // The old parser split the document on newlines before handling quotes,
    // so a quoted field spanning a line break - which the RFC4180 format (and
    // this parser's own doc comment) is supposed to support - was torn into
    // two malformed rows instead of staying one field.
    const multilineNote = '"فصل ۱\nادامه در فصل ۲"';
    final content = csv([
      'L1,ریاضی,,2026-08-01T08:00:00.000Z,R1,2026-08-20T09:00:00.000Z,30,$multilineNote',
    ]);

    final result = await importService.importCsv(content);

    expect(result.sessionsImported, 1);
    expect(result.rowsSkippedInvalid, 0);
    expect((await reviews.getAll()).single.notes, 'فصل ۱\nادامه در فصل ۲');
  });

  group('countsAsReview', () {
    test('imported sessions are not flagged for the review queue by default',
        () async {
      await importService.importCsv(
        csv([
          'L1,ریاضی,,2026-08-01T08:00:00.000Z,R1,2026-08-20T09:00:00.000Z,30,',
        ]),
      );

      expect((await reviews.getAll()).single.countsAsReview, isFalse);
      expect(await reviews.getFlaggedSessions(), isEmpty);
    });

    test('countsAsReview: true flags every imported session', () async {
      await importService.importCsv(
        csv([
          'L1,ریاضی,,2026-08-01T08:00:00.000Z,R1,2026-08-20T09:00:00.000Z,30,',
          'L1,ریاضی,,2026-08-01T08:00:00.000Z,R2,2026-08-21T09:00:00.000Z,30,',
        ]),
        countsAsReview: true,
      );

      final stored = await reviews.getAll();
      expect(stored, hasLength(2));
      expect(stored.every((s) => s.countsAsReview), isTrue);
      expect(await reviews.getFlaggedSessions(), hasLength(2));
    });
  });

  test('importing for a previously soft-deleted lesson revives it', () async {
    final lesson = await lessons.create('ریاضی', null, null);
    await lessons.delete(lesson.lessonId!);
    expect(await lessons.getAll(), isEmpty);

    final result = await importService.importCsv(
      csv([
        'L1,ریاضی,,2026-08-01T08:00:00.000Z,R1,2026-08-20T09:00:00.000Z,30,',
      ]),
    );

    expect(result.lessonsMatched, 1);
    expect(result.lessonsCreated, 0);
    final revived = await lessons.getAll();
    expect(revived, hasLength(1));
    expect(revived.single.name, 'ریاضی');
  });

  group('file encoding', () {
    test('a non UTF-8 file gets a Persian message, not a FormatException', () {
      expect(
        () => ImportService.decodeCsvBytes([0x3F, 0xFF, 0xFE]),
        throwsA(
          isA<ValidationException>().having(
            (error) => error.message,
            'message',
            contains('UTF-8'),
          ),
        ),
      );
    });

    test('UTF-8 bytes reach the parser unchanged', () {
      expect(
        ImportService.decodeCsvBytes(utf8.encode('درس,مرور')),
        'درس,مرور',
      );
    });
  });
}
