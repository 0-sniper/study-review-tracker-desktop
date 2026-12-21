import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/shared/data/exceptions.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';

/// `lessons.name` is `UNIQUE COLLATE NOCASE`, and SQLite's NOCASE folds the 26
/// ASCII letters and nothing else: «ریاضی» typed with an Arabic yeh, a keheh
/// written as an Arabic kaf, or a half-space between two words is a *different*
/// string to the index. The app already treats those spellings as one word (the
/// history search folds them through `fa_search.dart`), so storing two rows for
/// them splits one subject into two lessons that read identically on screen -
/// two histories, two queue entries, two rows in every statistic.
void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late LessonRepository lessons;

  setUp(() async {
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    lessons = LessonRepository(appDatabase.db);
  });

  tearDown(() async {
    await appDatabase.close();
  });

  Future<List<String>> storedNames() async {
    final rows = await appDatabase.db.query(
      'lessons',
      columns: ['name'],
      orderBy: 'lesson_id ASC',
    );
    return [for (final row in rows) row['name'] as String];
  }

  group('a look-alike title is the same lesson', () {
    test('an Arabic yeh does not create a second lesson', () async {
      await lessons.create('ریاضی', null, null);

      await expectLater(
        lessons.create('رياضي', null, null),
        throwsA(isA<ValidationException>()),
      );
      expect(await storedNames(), ['ریاضی']);
    });

    test('a half-space does not create a second lesson', () async {
      await lessons.create('ریاضی', null, null);

      await expectLater(
        // U+200C (ZWNJ) between «ریا» and «ضی»: one word to a reader and to the
        // search's folding, a different string to the SQLite index.
        lessons.create('ریا\u200Cضی', null, null),
        throwsA(isA<ValidationException>()),
      );
      expect(await storedNames(), ['ریاضی']);
    });

    test('an Arabic kaf does not create a second lesson', () async {
      await lessons.create('فیزیک', null, null);

      await expectLater(
        lessons.create('فيزيك', null, null),
        throwsA(isA<ValidationException>()),
      );
      expect(await storedNames(), ['فیزیک']);
    });

    test('a genuinely different name is still allowed', () async {
      await lessons.create('ریاضی', null, null);

      final second = await lessons.create('شیمی', null, null);

      expect(second.lessonId, isNotNull);
      expect(await storedNames(), ['ریاضی', 'شیمی']);
    });

    test('an exact duplicate keeps its own message', () async {
      await lessons.create('ریاضی', null, null);

      await expectLater(
        lessons.create('ریاضی', null, null),
        throwsA(
          isA<ValidationException>().having(
            (error) => error.message,
            'message',
            contains('«ریاضی»'),
          ),
        ),
      );
    });

    test('an archived lesson still owns its name', () async {
      final archived = await lessons.create('ریاضی', null, null);
      await lessons.setArchived(archived.lessonId!, true);

      await expectLater(
        lessons.create('رياضي', null, null),
        throwsA(isA<ValidationException>()),
      );
      expect(await storedNames(), ['ریاضی']);
    });

    test('a rename cannot land on a look-alike title', () async {
      await lessons.create('ریاضی', null, null);
      final other = await lessons.create('شیمی', null, null);

      await expectLater(
        lessons.update(other.lessonId!, 'رياضي', null, null),
        throwsA(isA<ValidationException>()),
      );
      expect(await storedNames(), ['ریاضی', 'شیمی']);
    });

    test('a lesson can keep its own name when saved again', () async {
      final lesson = await lessons.create('ریاضی', null, null);

      await lessons.update(lesson.lessonId!, 'ریاضی', 'ریاضی عمومی', null);

      expect(await storedNames(), ['ریاضی']);
    });
  });
}
