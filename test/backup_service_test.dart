import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/shared/data/exceptions.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/features/data_management/services/backup_service.dart';

/// The JSON backup is the only copy that survives a lost database file, so
/// its round-trip fidelity (flags, ratings, rounds, tombstones) and its
/// merge rules (newer wins, never duplicating by sync id) are tested here.
void main() {
  sqfliteFfiInit();
  const service = BackupService();

  late AppDatabase appDatabase;

  setUp(() async {
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
  });

  tearDown(() async {
    await appDatabase.close();
  });

  Map<String, Object?> lesson({
    String syncId = 'lesson-1',
    String name = 'فیزیک',
    String updatedAt = '2026-08-20T10:00:00.000Z',
  }) =>
      {
        'syncId': syncId,
        'name': name,
        'category': null,
        'description': null,
        'isArchived': false,
        'createdAt': '2026-08-01T10:00:00.000Z',
        'updatedAt': updatedAt,
        'deletedAt': null,
      };

  Map<String, Object?> review({
    String syncId = 'review-1',
    String? lessonSyncId = 'lesson-1',
    String startTime = '2026-08-20T09:00:00.000Z',
    String endTime = '2026-08-20T09:20:00.000Z',
    bool countsAsReview = true,
    int? quality = 2,
    int? reviewRound = 3,
    String updatedAt = '2026-08-20T10:00:00.000Z',
  }) =>
      {
        'syncId': syncId,
        'lessonSyncId': lessonSyncId,
        'startTime': startTime,
        'endTime': endTime,
        'durationSeconds': 1200,
        'countsAsReview': countsAsReview,
        'quality': quality,
        'reviewRound': reviewRound,
        'title': 'فصل ۲',
        'createdAt': '2026-08-20T09:20:00.000Z',
        'updatedAt': updatedAt,
        'deletedAt': null,
      };

  BackupContents contents({
    List<Map<String, Object?>> lessons = const [],
    List<Map<String, Object?>> reviews = const [],
  }) =>
      BackupContents(lessons: lessons, reviews: reviews, skippedEntries: 0);

  test('model maps carry every fidelity column', () {
    const lessonModel = Lesson(
      syncId: 'lesson-1',
      name: 'فیزیک',
      createdAt: '2026-08-01T10:00:00.000Z',
    );
    const sessionModel = ReviewSession(
      syncId: 'review-1',
      lessonId: 1,
      startTime: '2026-08-20T09:00:00.000Z',
      endTime: '2026-08-20T09:20:00.000Z',
      durationSeconds: 1200,
      countsAsReview: true,
      quality: 2,
      reviewRound: 3,
      createdAt: '2026-08-20T09:20:00.000Z',
    );

    final lessonMap = BackupService.lessonBackupMapForTest(lessonModel);
    final reviewMap =
        BackupService.reviewBackupMapForTest(sessionModel, 'lesson-1');

    expect(lessonMap['syncId'], 'lesson-1');
    expect(reviewMap['countsAsReview'], isTrue);
    expect(reviewMap['quality'], 2);
    expect(reviewMap['reviewRound'], 3);
    expect(reviewMap['lessonSyncId'], 'lesson-1');
  });

  test('apply inserts lessons and sessions with full fidelity', () async {
    final result = await service.applyBackup(
      appDatabase.db,
      contents(
        lessons: [lesson()],
        reviews: [review()],
      ),
    );

    expect(result.lessonsAdded, 1);
    expect(result.sessionsAdded, 1);

    final stored = await appDatabase.db.query('review_sessions');
    expect(stored, hasLength(1));
    expect(stored.single['counts_as_review'], 1);
    expect(stored.single['quality'], 2);
    expect(stored.single['review_round'], 3);
    expect(stored.single['duration_seconds'], 1200);
  });

  test('an out-of-range rating, round and badge restore as unknown', () async {
    final result = await service.applyBackup(
      appDatabase.db,
      contents(
        lessons: [lesson()],
        reviews: [
          {
            ...review(syncId: 'review-bad'),
            'quality': 9,
            'reviewRound': 0,
            'queueReviewNo': -4,
          },
          {
            ...review(
              syncId: 'review-good',
              startTime: '2026-08-21T09:00:00.000Z',
              endTime: '2026-08-21T09:20:00.000Z',
            ),
            'quality': 3,
            'reviewRound': 1,
            'queueReviewNo': 1,
          },
        ],
      ),
    );

    expect(result.sessionsAdded, 2);
    expect(result.issues, isEmpty);
    final stored = await appDatabase.db.query(
      'review_sessions',
      orderBy: 'sync_id ASC',
    );
    expect(stored, hasLength(2));
    final bad = stored.singleWhere((row) => row['sync_id'] == 'review-bad');
    expect(bad['quality'], isNull);
    expect(bad['review_round'], isNull);
    expect(bad['queue_review_no'], isNull);
    final good = stored.singleWhere((row) => row['sync_id'] == 'review-good');
    expect(good['quality'], 3);
    expect(good['review_round'], 1);
    expect(good['queue_review_no'], 1);
  });

  test(
    'a title whose suffixes are all taken still lands under a checked name',
    () async {
      // Every friendly suffix, and the old last resort «(بازیابی)», is held by
      // another lesson. The helper returned that last resort without checking
      // it, so the insert hit `lessons.name` UNIQUE and the exception rolled
      // back the whole restore.
      final now = DateTime.now().toUtc().toIso8601String();
      final taken = [
        'درس',
        for (var suffix = 2; suffix < 100; suffix++) 'درس ($suffix)',
        'درس (بازیابی)',
      ];
      for (final name in taken) {
        await appDatabase.db.insert('lessons', {
          'sync_id': 'held-$name',
          'name': name,
          'created_at': now,
          'updated_at': now,
        });
      }

      final result = await service.applyBackup(
        appDatabase.db,
        contents(lessons: [lesson(syncId: 'incoming', name: 'درس')]),
      );

      expect(result.lessonsAdded, 1);
      final stored = await appDatabase.db.query(
        'lessons',
        where: 'sync_id = ?',
        whereArgs: ['incoming'],
      );
      expect(stored, hasLength(1));
      expect(stored.single['name'], 'درس (incoming)');
    },
  );

  test(
    'a backup title past the editor ceiling is stored at a title it accepts',
    () async {
      final longName = List.filled(250, 'ب').join();
      final result = await service.applyBackup(
        appDatabase.db,
        contents(lessons: [lesson(syncId: 'long-lesson', name: longName)]),
      );

      expect(result.lessonsAdded, 1);
      final row = (await appDatabase.db.query('lessons')).single;
      final stored = row['name'] as String;
      expect(stored.length, lessThanOrEqualTo(200));
      await LessonRepository(appDatabase.db).update(
        row['lesson_id'] as int,
        stored,
        null,
        null,
      );
    },
  );

  test(
    'a colliding title at the ceiling keeps its suffix inside the ceiling',
    () async {
      // Shortening a long title can create a collision it did not have before,
      // and a suffix must not push the title back over the ceiling.
      final name = List.filled(200, 'ب').join();
      await appDatabase.db.insert('lessons', {
        'sync_id': 'held-lesson',
        'name': name,
        'created_at': '2026-08-01T10:00:00.000Z',
        'updated_at': '2026-08-01T10:00:00.000Z',
      });

      await service.applyBackup(
        appDatabase.db,
        contents(lessons: [lesson(syncId: 'incoming', name: name)]),
      );

      final row = (await appDatabase.db.query(
        'lessons',
        where: 'sync_id = ?',
        whereArgs: ['incoming'],
      ))
          .single;
      final stored = row['name'] as String;
      expect(stored, isNot(name));
      expect(stored.endsWith(' (2)'), isTrue);
      expect(stored.length, lessThanOrEqualTo(200));
      await LessonRepository(appDatabase.db).update(
        row['lesson_id'] as int,
        stored,
        null,
        null,
      );
    },
  );

  test('re-applying the same backup changes nothing', () async {
    final data = contents(
      lessons: [lesson()],
      reviews: [review()],
    );
    await service.applyBackup(appDatabase.db, data);
    final second = await service.applyBackup(appDatabase.db, data);

    expect(second.isEmpty, isTrue);
    expect(await appDatabase.db.query('lessons'), hasLength(1));
    expect(await appDatabase.db.query('review_sessions'), hasLength(1));
  });

  test('newer incoming rows update, older ones do not', () async {
    await service.applyBackup(
      appDatabase.db,
      contents(
        lessons: [lesson()],
        reviews: [review()],
      ),
    );

    final newer = await service.applyBackup(
      appDatabase.db,
      contents(
        lessons: [
          lesson(name: 'فیزیک ۲', updatedAt: '2026-08-25T10:00:00.000Z'),
        ],
        reviews: [
          review(quality: 0, updatedAt: '2026-08-25T10:00:00.000Z'),
        ],
      ),
    );
    expect(newer.lessonsUpdated, 1);
    expect(newer.sessionsUpdated, 1);

    final stale = await service.applyBackup(
      appDatabase.db,
      contents(
        lessons: [lesson(name: 'قدیمی')],
        reviews: [review(quality: 1)],
      ),
    );
    expect(stale.isEmpty, isTrue);

    final lessons = await appDatabase.db.query('lessons');
    expect(lessons.single['name'], 'فیزیک ۲');
    final reviews = await appDatabase.db.query('review_sessions');
    expect(reviews.single['quality'], 0);
  });

  test('reviews without a known lesson or valid dates are skipped', () async {
    final result = await service.applyBackup(
      appDatabase.db,
      contents(
        lessons: [lesson()],
        reviews: [
          review(syncId: 'orphan', lessonSyncId: 'missing'),
          review(
            syncId: 'bad-date',
            startTime: 'not-a-date',
            endTime: 'not-a-date-either',
          ),
        ],
      ),
    );

    expect(result.sessionsAdded, 0);
    expect(result.skipped, 2);
    expect(await appDatabase.db.query('review_sessions'), isEmpty);
  });

  test('a same-named live lesson is suffixed instead of failing', () async {
    await appDatabase.db.insert('lessons', {
      'sync_id': 'local-lesson',
      'name': 'فیزیک',
      'created_at': '2026-08-01T10:00:00.000Z',
      'updated_at': '2026-08-01T10:00:00.000Z',
    });

    final result = await service.applyBackup(
      appDatabase.db,
      contents(lessons: [lesson()]),
    );

    expect(result.lessonsAdded, 1);
    final names = await appDatabase.db.query(
      'lessons',
      columns: ['name'],
      orderBy: 'lesson_id ASC',
    );
    expect(
      names.map((row) => row['name']).toList(),
      ['فیزیک', 'فیزیک (2)'],
    );
  });

  test('a rename that collides with another local lesson is suffixed too',
      () async {
    // The other device renamed lesson-1 to a title a different local lesson
    // already holds. Only the insert path above learned to suffix; the update
    // path wrote the raw title, so the UNIQUE name index threw inside the
    // apply transaction and rolled back the whole restore.
    await appDatabase.db.insert('lessons', {
      'sync_id': 'lesson-1',
      'name': 'فیزیک',
      'created_at': '2026-08-01T10:00:00.000Z',
      'updated_at': '2026-08-01T10:00:00.000Z',
    });
    await appDatabase.db.insert('lessons', {
      'sync_id': 'local-lesson',
      'name': 'شیمی',
      'created_at': '2026-08-01T10:00:00.000Z',
      'updated_at': '2026-08-01T10:00:00.000Z',
    });

    final result = await service.applyBackup(
      appDatabase.db,
      contents(
        lessons: [
          lesson(name: 'شیمی', updatedAt: '2026-08-25T10:00:00.000Z'),
        ],
        reviews: [review(updatedAt: '2026-08-25T10:00:00.000Z')],
      ),
    );

    expect(result.lessonsUpdated, 1);
    expect(result.sessionsAdded, 1);
    final rows = await appDatabase.db.query(
      'lessons',
      columns: ['sync_id', 'name'],
      orderBy: 'lesson_id ASC',
    );
    expect(
      {for (final row in rows) row['sync_id']: row['name']},
      {'lesson-1': 'شیمی (2)', 'local-lesson': 'شیمی'},
    );
    expect(await appDatabase.db.query('review_sessions'), hasLength(1));
  });

  test('preview counts without writing anything', () async {
    final preview = await service.previewBackup(
      appDatabase.db,
      contents(
        lessons: [lesson()],
        reviews: [review()],
      ),
    );

    expect(preview.lessonsAdded, 1);
    expect(preview.sessionsAdded, 1);
    expect(await appDatabase.db.query('lessons'), isEmpty);
    expect(await appDatabase.db.query('review_sessions'), isEmpty);
  });

  test('invalid rows are reported with section, 1-based row number and reason',
      () async {
    final payload = {
      'format': backupFormatTag,
      'version': backupFormatVersion,
      'lessons': <Map<String, Object?>>[
        lesson(),
        {'name': 'بدون شناسه', 'createdAt': '2026-08-01T10:00:00.000Z'},
        {...lesson(syncId: 'bad-name'), 'name': 42},
      ],
      'reviews': <Map<String, Object?>>[
        review(),
        review(syncId: 'bad-date', startTime: 'not-a-date'),
        {...review(syncId: 'bad-duration'), 'durationSeconds': 'long'},
      ],
    };
    final contents = await service.decodeBackupText(jsonEncode(payload));

    final preview = await service.previewBackup(appDatabase.db, contents);
    expect(preview.lessonsAdded, 1);
    expect(preview.sessionsAdded, 1);
    expect(preview.skipped, 4);
    expect(
      preview.issues
          .map((issue) => '${issue.section}:${issue.rowNumber}')
          .toList(),
      ['درس:2', 'درس:3', 'مرور:2', 'مرور:3'],
    );
    expect(preview.issues[0].reason, contains('شناسه'));
    expect(preview.issues[1].reason, contains('نام'));
    expect(preview.issues[2].reason, contains('تاریخ شروع'));
    expect(preview.issues[3].reason, contains('مدت'));
    expect(preview.issueLabels.first, contains('ردیف ۲'));
    expect(await appDatabase.db.query('review_sessions'), isEmpty);

    final applied = await service.applyBackup(appDatabase.db, contents);
    expect(applied.lessonsAdded, 1);
    expect(applied.sessionsAdded, 1);
    expect(applied.skipped, 4);
    expect(
      applied.issues.map((issue) => issue.reason).toList(),
      preview.issues.map((issue) => issue.reason).toList(),
    );
    expect(await appDatabase.db.query('lessons'), hasLength(1));
    expect(await appDatabase.db.query('review_sessions'), hasLength(1));

    // Restoring the same file again restores nothing new but still reports
    // the same broken rows instead of hiding them.
    final again = await service.applyBackup(appDatabase.db, contents);
    expect(again.isEmpty, isTrue);
    expect(again.skipped, 4);
    expect(again.issues, hasLength(4));
  });

  test('decode rejects incomplete JSON and wrong array types clearly',
      () async {
    await expectLater(
      service.decodeBackupText(
        jsonEncode({
          'format': backupFormatTag,
          'version': backupFormatVersion,
          'lessons': <Object?>[],
        }),
      ),
      throwsA(
        isA<ValidationException>().having(
          (e) => e.message,
          'message',
          contains('مرور'),
        ),
      ),
    );
    await expectLater(
      service.decodeBackupText(
        jsonEncode({
          'format': backupFormatTag,
          'version': backupFormatVersion,
          'lessons': <String, Object?>{},
          'reviews': <Object?>[],
        }),
      ),
      throwsA(
        isA<ValidationException>().having(
          (e) => e.message,
          'message',
          contains('درس'),
        ),
      ),
    );
    await expectLater(
      service.decodeBackupText(
        jsonEncode({
          'format': backupFormatTag,
          'version': '2',
          'lessons': <Object?>[],
          'reviews': <Object?>[],
        }),
      ),
      throwsA(isA<ValidationException>()),
    );
  });

  test('wrong field types are skipped with a reason, not coerced or fatal',
      () async {
    final payload = {
      'format': backupFormatTag,
      'version': backupFormatVersion,
      'lessons': <Map<String, Object?>>[
        {...lesson(), 'category': 7},
        {...lesson(syncId: 'lesson-2'), 'isArchived': 'yes'},
      ],
      'reviews': <Map<String, Object?>>[
        {...review(), 'countsAsReview': 'yes'},
        {...review(syncId: 'review-2'), 'quality': 'good'},
        {...review(syncId: 'review-3'), 'source': 5},
        {...review(syncId: 'review-4'), 'title': 9},
      ],
    };
    final contents = await service.decodeBackupText(jsonEncode(payload));
    final result = await service.applyBackup(appDatabase.db, contents);

    expect(result.lessonsAdded, 0);
    expect(result.sessionsAdded, 0);
    expect(result.skipped, 6);
    expect(result.issues, hasLength(6));
    expect(result.issues[0].reason, contains('category'));
    expect(result.issues[1].reason, contains('بایگانی'));
    expect(result.issues[2].reason, contains('صف مرور'));
    expect(result.issues[3].reason, contains('quality'));
    expect(result.issues[4].reason, contains('نوع جلسه'));
    expect(result.issues[5].reason, contains('عنوان'));
    expect(await appDatabase.db.query('lessons'), isEmpty);
    expect(await appDatabase.db.query('review_sessions'), isEmpty);
  });

  test(
      'an unknown session source in a JSON backup stays unknown and its row is restored',
      () async {
    final payload = {
      'format': backupFormatTag,
      'version': backupFormatVersion,
      'lessons': <Map<String, Object?>>[lesson()],
      'reviews': <Map<String, Object?>>[
        {...review(), 'source': 'from-an-older-client'},
      ],
    };
    final contents = await service.decodeBackupText(jsonEncode(payload));
    final result = await service.applyBackup(appDatabase.db, contents);

    expect(result.sessionsAdded, 1);
    expect(result.skipped, 0);
    expect(result.issues, isEmpty);
    final row = (await appDatabase.db.query('review_sessions')).single;
    expect(row['source'], isNull);
  });

  test(
      'the same backup restores the same fields on an empty and an already-filled database',
      () async {
    final payload = {
      'format': backupFormatTag,
      'version': backupFormatVersion,
      'lessons': <Map<String, Object?>>[
        {
          ...lesson(),
          'category': 'ریاضیات',
          'description': 'توضیح درس',
          'isArchived': true,
        },
      ],
      'reviews': <Map<String, Object?>>[
        {...review(), 'source': 'timed'},
      ],
    };
    final text = jsonEncode(payload);

    final first = await service.applyBackup(
      appDatabase.db,
      await service.decodeBackupText(text),
    );
    expect(first.lessonsAdded, 1);
    expect(first.sessionsAdded, 1);
    final lessonsOnce = await appDatabase.db.query('lessons');
    final reviewsOnce = await appDatabase.db.query('review_sessions');
    expect(lessonsOnce.single['category'], 'ریاضیات');
    expect(lessonsOnce.single['description'], 'توضیح درس');
    expect(lessonsOnce.single['is_archived'], 1);
    expect(reviewsOnce.single['source'], 'timed');

    final second = await service.applyBackup(
      appDatabase.db,
      await service.decodeBackupText(text),
    );
    expect(second.isEmpty, isTrue);
    expect(second.skipped, 0);
    expect(await appDatabase.db.query('lessons'), lessonsOnce);
    expect(await appDatabase.db.query('review_sessions'), reviewsOnce);
  });

  test('decode rejects garbage, foreign files, and wrong versions', () async {
    await expectLater(
      service.decodeBackupText('not json at all'),
      throwsA(isA<ValidationException>()),
    );
    await expectLater(
      service.decodeBackupText(
        jsonEncode({'format': 'something-else', 'version': 1}),
      ),
      throwsA(isA<ValidationException>()),
    );
    await expectLater(
      service.decodeBackupText(
        jsonEncode({'format': backupFormatTag, 'version': 99}),
      ),
      throwsA(isA<ValidationException>()),
    );
  });

  test('an archived lesson and its sessions survive a backup round trip',
      () async {
    final lessons = LessonRepository(appDatabase.db);
    final reviews = ReviewRepository(appDatabase.db);

    final lessonId =
        (await lessons.create('بایگانی‌شده', null, null)).lessonId!;
    await reviews.create(
      lessonId,
      DateTime(2026, 8, 20, 9),
      DateTime(2026, 8, 20, 9, 30),
      notes: 'حل تمرین',
    );
    await lessons.setArchived(lessonId, true);

    // The export reads the archive on purpose: an active-only list left this
    // session with a null `lessonSyncId`, and restoring that file counted it
    // as a skipped row - the history archiving promised to keep.
    final archived = await lessons.getAll(includeArchived: true);
    expect(archived, hasLength(1));
    expect(archived.single.isArchived, isTrue);

    final bytes = BackupService.encodeBackupForTest(
      lessons: archived,
      sessions: await reviews.getAll(),
      lessonSyncIdByLessonId: {
        for (final lesson in archived)
          if (lesson.lessonId != null && lesson.syncId != null)
            lesson.lessonId!: lesson.syncId!,
      },
    );

    final contents = await service.decodeBackupText(utf8.decode(bytes));
    expect(contents.lessons.single['isArchived'], isTrue);
    expect(contents.reviews.single['lessonSyncId'], archived.single.syncId);

    // Nothing to add: every row is already here, and no session was skipped
    // as an orphan - which is exactly what the active-only export produced.
    final result = await service.applyBackup(appDatabase.db, contents);
    expect(result.skipped, 0);
    expect(result.isEmpty, isTrue);
  });

  test('the session source survives the backup and a v1 file still imports',
      () async {
    final lessonId = (await LessonRepository(
      appDatabase.db,
    ).create('شیمی', null, null))
        .lessonId!;
    final reviews = ReviewRepository(appDatabase.db);
    final saved = await reviews.create(
      lessonId,
      DateTime(2026, 8, 20, 9),
      DateTime(2026, 8, 20, 9, 30),
      countsAsReview: true,
      quality: 1,
      source: SessionSource.timed,
    );

    final lessons = await LessonRepository(appDatabase.db).getAll();
    final bytes = BackupService.encodeBackupForTest(
      lessons: lessons,
      sessions: await reviews.getAll(),
      lessonSyncIdByLessonId: {lessonId: lessons.single.syncId!},
    );
    final text = utf8.decode(bytes);
    // v2 writes the field.
    expect(jsonDecode(text)['version'], backupFormatVersion);
    expect(
      (jsonDecode(text)['reviews'] as List).single['source'],
      'timed',
    );

    // Importing it back keeps the provenance instead of dropping it.
    final contents = await service.decodeBackupText(text);
    await service.applyBackup(appDatabase.db, contents);
    final restored = (await reviews.getAll()).singleWhere(
      (s) => s.syncId == saved.syncId,
    );
    expect(restored.source, SessionSource.timed);

    // A v1 file (no `source`) is still readable - the version gate is a range,
    // not the equality it used to be, which made every bump orphan the user's
    // older backups. An unknown source decodes to null, not to a guess.
    final decoded = jsonDecode(text) as Map<String, Object?>;
    decoded['version'] = 1;
    for (final review in decoded['reviews'] as List) {
      (review as Map<String, Object?>).remove('source');
    }
    final v1 = await service.decodeBackupText(jsonEncode(decoded));
    expect(v1.reviews.single.containsKey('source'), isFalse);

    // A file from a newer build is refused with its own message rather than
    // being mistaken for a corrupt one.
    decoded['version'] = backupFormatVersion + 1;
    await expectLater(
      service.decodeBackupText(jsonEncode(decoded)),
      throwsA(
        isA<ValidationException>().having(
          (e) => e.message,
          'message',
          contains('جدیدتر'),
        ),
      ),
    );
  });
}
