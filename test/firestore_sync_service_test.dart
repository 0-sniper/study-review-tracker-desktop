import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/sync/services/firestore_sync_service.dart';
import 'package:study_review_tracker/features/sync/services/sync_snapshot.dart';

/// The conflict rules decide when cloud data replaces local data, so they are
/// the highest-consequence logic in the app. `compareForTest` exercises them
/// without needing Firebase.
void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late FirestoreSyncService service;

  setUp(() async {
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    service = FirestoreSyncService(
      database: appDatabase.db,
      onApplied: () async {},
    );
  });

  tearDown(() async {
    await appDatabase.close();
  });

  test('a local-only build never touches Firebase', () async {
    expect(service.isAvailable, isFalse);
    expect(service.user, isNull);
    expect(service.isSignedIn, isFalse);
    expect(
      await service.signIn('user@example.com', 'secret'),
      FirestoreSyncService.unavailableMessage,
    );
    expect(
      await service.register('user@example.com', 'secret'),
      FirestoreSyncService.unavailableMessage,
    );
    await service.signOut();
  });

  Map<String, Object?> localLesson({
    String syncId = 'lesson-1',
    String name = 'ریاضی',
    String? updatedAt = '2026-08-20T10:00:00.000Z',
    String? deletedAt,
    int isArchived = 0,
  }) =>
      {
        'sync_id': syncId,
        'name': name,
        'category': null,
        'description': null,
        'is_archived': isArchived,
        'created_at': '2026-08-01T10:00:00.000Z',
        'updated_at': updatedAt,
        'deleted_at': deletedAt,
      };

  Map<String, dynamic> remoteLesson({
    String name = 'ریاضی',
    String? updatedAt = '2026-08-20T10:00:00.000Z',
    String? deletedAt,
    bool isArchived = false,
  }) =>
      {
        'name': name,
        'category': null,
        'description': null,
        'isArchived': isArchived,
        'createdAt': '2026-08-01T10:00:00.000Z',
        'updatedAt': updatedAt,
        'deletedAt': deletedAt,
      };

  Map<String, Object?> localReview({
    String syncId = 'review-1',
    String? lessonSyncId = 'lesson-1',
    String? updatedAt = '2026-08-20T10:00:00.000Z',
    int durationSeconds = 600,
    String? notes,
    String? deletedAt,
    String? source,
  }) =>
      {
        'sync_id': syncId,
        'lessonSyncId': lessonSyncId,
        'start_time': '2026-08-20T09:00:00.000Z',
        'end_time': '2026-08-20T09:10:00.000Z',
        'duration_seconds': durationSeconds,
        'counts_as_review': 1,
        'notes': notes,
        'source': source,
        'created_at': '2026-08-20T09:10:00.000Z',
        'updated_at': updatedAt,
        'deleted_at': deletedAt,
      };

  Map<String, dynamic> remoteReview({
    String? updatedAt = '2026-08-20T10:00:00.000Z',
    int durationSeconds = 600,
    String? title,
    String? deletedAt,
    String lessonSyncId = 'lesson-1',
    String? source,
  }) =>
      {
        'lessonSyncId': lessonSyncId,
        'startTime': '2026-08-20T09:00:00.000Z',
        'endTime': '2026-08-20T09:10:00.000Z',
        'durationSeconds': durationSeconds,
        'countsAsReview': true,
        'title': title,
        'source': source,
        'createdAt': '2026-08-20T09:10:00.000Z',
        'updatedAt': updatedAt,
        'deletedAt': deletedAt,
      };

  test('identical records produce no change', () {
    final changes = service.compareForTest(
      localRows: [localLesson()],
      remoteRows: {'lesson-1': remoteLesson()},
      entity: SyncEntity.lesson,
    );

    expect(changes, isEmpty);
  });

  test('a newer remote version is received', () {
    final changes = service.compareForTest(
      localRows: [localLesson()],
      remoteRows: {
        'lesson-1': remoteLesson(
          name: 'ریاضی پیشرفته',
          updatedAt: '2026-08-25T10:00:00.000Z',
        ),
      },
      entity: SyncEntity.lesson,
    );

    expect(changes, hasLength(1));
    expect(changes.single.direction, SyncDirection.receive);
    expect(changes.single.requiresExplicitApproval, isFalse);
  });

  test('a review moved to another lesson is flagged, not silently kept', () {
    final changes = service.compareForTest(
      localRows: [localReview()],
      remoteRows: {
        // Same updated_at, same times - only the lesson link differs.
        'review-1': remoteReview(lessonSyncId: 'lesson-2'),
      },
      entity: SyncEntity.review,
    );

    expect(changes, hasLength(1));
    expect(changes.single.requiresExplicitApproval, isTrue);
  });

  test('a newer local version is uploaded', () {
    final changes = service.compareForTest(
      localRows: [
        localLesson(name: 'ریاضی ۲', updatedAt: '2026-08-25T10:00:00.000Z'),
      ],
      remoteRows: {'lesson-1': remoteLesson()},
      entity: SyncEntity.lesson,
    );

    expect(changes, hasLength(1));
    expect(changes.single.direction, SyncDirection.upload);
  });

  test('a remote deletion needs explicit approval and says so', () {
    final changes = service.compareForTest(
      localRows: [localLesson()],
      remoteRows: {
        'lesson-1': remoteLesson(
          updatedAt: '2026-08-25T10:00:00.000Z',
          deletedAt: '2026-08-25T10:00:00.000Z',
        ),
      },
      entity: SyncEntity.lesson,
    );

    expect(changes, hasLength(1));
    final change = changes.single;
    expect(change.direction, SyncDirection.receive);
    // Presenting a deletion as a routine update let it be auto-accepted.
    expect(change.requiresExplicitApproval, isTrue);
    expect(change.summary, contains('حذف'));
  });

  test('conflicting reviews are flagged rather than silently diverging', () {
    final changes = service.compareForTest(
      localRows: [localReview(durationSeconds: 600)],
      remoteRows: {
        // Same updated_at, different content.
        'review-1': remoteReview(durationSeconds: 1200),
      },
      entity: SyncEntity.review,
    );

    expect(changes, hasLength(1));
    expect(changes.single.requiresExplicitApproval, isTrue);
  });

  test('an identical review with an equal timestamp is not flagged', () {
    final changes = service.compareForTest(
      localRows: [localReview()],
      remoteRows: {'review-1': remoteReview()},
      entity: SyncEntity.review,
    );

    expect(changes, isEmpty);
  });

  test('a null local updated_at does not hand the win to the remote copy', () {
    final changes = service.compareForTest(
      localRows: [localLesson(updatedAt: null)],
      remoteRows: {'lesson-1': remoteLesson(name: 'نام ابری')},
      entity: SyncEntity.lesson,
    );

    expect(changes, hasLength(1));
    // A null timestamp used to be read as 1970, so the remote row always won
    // and overwrote local data with no prompt.
    expect(changes.single.requiresExplicitApproval, isTrue);
  });

  test('an unparseable remote timestamp also requires approval', () {
    final changes = service.compareForTest(
      localRows: [localLesson()],
      remoteRows: {
        'lesson-1': remoteLesson(name: 'نام ابری', updatedAt: 'not-a-date'),
      },
      entity: SyncEntity.lesson,
    );

    expect(changes, hasLength(1));
    expect(changes.single.requiresExplicitApproval, isTrue);
  });

  test('matching content is left alone even when timestamps differ', () {
    final changes = service.compareForTest(
      localRows: [localLesson(updatedAt: '2026-08-20T10:00:00.000Z')],
      remoteRows: {'lesson-1': remoteLesson(updatedAt: 'not-a-date')},
      entity: SyncEntity.lesson,
    );

    // Nothing to reconcile: the records already agree on every synced field.
    expect(changes, isEmpty);
  });

  test('records present on only one side move in the right direction', () {
    final changes = service.compareForTest(
      localRows: [localLesson(syncId: 'local-only')],
      remoteRows: {'remote-only': remoteLesson()},
      entity: SyncEntity.lesson,
    );

    expect(changes, hasLength(2));
    final byId = {for (final change in changes) change.id: change};
    expect(byId['remote-only']!.direction, SyncDirection.receive);
    expect(byId['local-only']!.direction, SyncDirection.upload);
  });

  test('local rows without a sync id are ignored by the comparison', () {
    final changes = service.compareForTest(
      localRows: [
        {...localLesson(), 'sync_id': null},
      ],
      remoteRows: const {},
      entity: SyncEntity.lesson,
    );

    expect(changes, isEmpty);
  });

  test('a review from an older client keeps the local badge number', () async {
    final local = localReview()..['queue_review_no'] = 2;
    // An older client writes no queueReviewNo key at all.
    final remote = remoteReview();

    final changes = service.compareForTest(
      localRows: [local],
      remoteRows: {'review-1': remote},
      entity: SyncEntity.review,
    );
    expect(changes, isEmpty, reason: 'absence is not a conflict');

    await appDatabase.db.insert('lessons', {
      'sync_id': 'lesson-1',
      'name': 'ریاضی',
      'created_at': '2026-08-01T10:00:00.000Z',
      'updated_at': '2026-08-01T10:00:00.000Z',
    });
    await appDatabase.db.insert('review_sessions', {
      'sync_id': 'review-1',
      'lesson_id': 1,
      'start_time': '2026-08-20T09:00:00.000Z',
      'end_time': '2026-08-20T09:10:00.000Z',
      'duration_seconds': 600,
      'counts_as_review': 1,
      'queue_review_no': 2,
      'created_at': '2026-08-20T09:10:00.000Z',
      'updated_at': '2026-08-20T10:00:00.000Z',
    });

    final applied = await service.applyRemoteReviewForTest(
      appDatabase.db,
      {...remote, 'syncId': 'review-1'},
    );

    expect(applied, isTrue);
    final row = (await appDatabase.db.query(
      'review_sessions',
      where: 'sync_id = ?',
      whereArgs: ['review-1'],
    ))
        .single;
    expect(row['queue_review_no'], 2);
  });

  test('a remote badge number still reaches a row that has none', () async {
    await appDatabase.db.insert('lessons', {
      'sync_id': 'lesson-1',
      'name': 'ریاضی',
      'created_at': '2026-08-01T10:00:00.000Z',
      'updated_at': '2026-08-01T10:00:00.000Z',
    });
    await appDatabase.db.insert('review_sessions', {
      'sync_id': 'review-1',
      'lesson_id': 1,
      'start_time': '2026-08-20T09:00:00.000Z',
      'end_time': '2026-08-20T09:10:00.000Z',
      'duration_seconds': 600,
      'counts_as_review': 1,
      'created_at': '2026-08-20T09:10:00.000Z',
      'updated_at': '2026-08-20T10:00:00.000Z',
    });

    final applied = await service.applyRemoteReviewForTest(
      appDatabase.db,
      {...remoteReview(), 'syncId': 'review-1', 'queueReviewNo': 1},
    );

    expect(applied, isTrue);
    final row = (await appDatabase.db.query(
      'review_sessions',
      where: 'sync_id = ?',
      whereArgs: ['review-1'],
    ))
        .single;
    expect(row['queue_review_no'], 1);
  });

  group('local backups', () {
    test('are listed newest first with their record counts', () async {
      await appDatabase.db.insert('sync_backups', {
        'backup_id': 'older',
        'created_at': '2026-08-20T10:00:00.000Z',
        'state': 'applied',
        'summary': '{"lessons":2,"reviews":5}',
        'payload': '{"lessons":[],"reviews":[]}',
      });
      await appDatabase.db.insert('sync_backups', {
        'backup_id': 'newer',
        'created_at': '2026-08-25T10:00:00.000Z',
        'state': 'prepared',
        'summary': '{"lessons":3,"reviews":9}',
        'payload': '{"lessons":[],"reviews":[]}',
      });

      final backups = await service.localBackups();

      expect(backups.map((b) => b.backupId), ['newer', 'older']);
      expect(backups.first.lessonCount, 3);
      expect(backups.first.reviewCount, 9);
      expect(backups.last.state, 'applied');
    });

    test('restore replaces current data with the snapshot', () async {
      await appDatabase.db.insert('lessons', {
        'sync_id': 'live-lesson',
        'name': 'درس فعلی',
        'created_at': '2026-08-28T10:00:00.000Z',
        'updated_at': '2026-08-28T10:00:00.000Z',
      });

      await appDatabase.db.insert('sync_backups', {
        'backup_id': 'backup-1',
        'created_at': '2026-08-25T10:00:00.000Z',
        'state': 'prepared',
        'summary': '{"lessons":1,"reviews":1}',
        'payload': '''
{
  "lessons": [
    {
      "lesson_id": 7,
      "sync_id": "restored-lesson",
      "name": "درس بازگردانی‌شده",
      "category": null,
      "description": null,
      "created_at": "2026-08-01T10:00:00.000Z",
      "updated_at": "2026-08-01T10:00:00.000Z",
      "deleted_at": null,
      "is_archived": 0
    }
  ],
  "reviews": [
    {
      "session_id": 3,
      "sync_id": "restored-review",
      "lesson_id": 7,
      "start_time": "2026-08-01T09:00:00.000Z",
      "end_time": "2026-08-01T09:20:00.000Z",
      "duration_seconds": 1200,
      "counts_as_review": 1,
      "notes": null,
      "created_at": "2026-08-01T09:20:00.000Z",
      "updated_at": "2026-08-01T09:20:00.000Z",
      "deleted_at": null
    }
  ]
}
''',
      });

      await service.restoreBackup('backup-1');

      final lessons = await appDatabase.db.query('lessons');
      expect(lessons, hasLength(1));
      expect(lessons.single['name'], 'درس بازگردانی‌شده');

      final reviews = await appDatabase.db.query('review_sessions');
      expect(reviews, hasLength(1));
      expect(reviews.single['duration_seconds'], 1200);
    });

    test('restore keeps the data it replaced, so it can be undone', () async {
      await appDatabase.db.insert('lessons', {
        'sync_id': 'live-lesson',
        'name': 'درس فعلی',
        'created_at': '2026-08-28T10:00:00.000Z',
        'updated_at': '2026-08-28T10:00:00.000Z',
      });

      await appDatabase.db.insert('sync_backups', {
        'backup_id': 'backup-1',
        'created_at': '2026-08-25T10:00:00.000Z',
        'state': 'prepared',
        'summary': '{"lessons":0,"reviews":0}',
        'payload': '{"lessons":[],"reviews":[]}',
      });

      await service.restoreBackup('backup-1');

      final backups = await service.localBackups();
      final safety = backups.firstWhere((b) => b.state == 'pre-restore');
      expect(safety.lessonCount, 1);
      expect(safety.reviewCount, 0);

      // The snapshot is a real undo: restoring it brings the replaced lesson
      // back, so the destructive restore no longer costs the current data.
      await service.restoreBackup(safety.backupId);
      final lessons = await appDatabase.db.query('lessons');
      expect(lessons.single['name'], 'درس فعلی');
    });

    test(
      'restoring a missing backup reports it instead of wiping data',
      () async {
        await appDatabase.db.insert('lessons', {
          'sync_id': 'live-lesson',
          'name': 'درس فعلی',
          'created_at': '2026-08-28T10:00:00.000Z',
          'updated_at': '2026-08-28T10:00:00.000Z',
        });

        await expectLater(
          service.restoreBackup('does-not-exist'),
          throwsA(isA<StateError>()),
        );
        expect(await appDatabase.db.query('lessons'), hasLength(1));
      },
    );
  });

  group('malformed remote records', () {
    test('a lesson with wrong-typed fields is stored with defaults', () async {
      final applied = await appDatabase.db.transaction((txn) async {
        return service.applyRemoteLessonForTest(txn, {
          'syncId': 'remote-lesson-1',
          'name': 42,
          'category': 7,
          'createdAt': 12345,
          'updatedAt': '2026-08-20T10:00:00.000Z',
        });
      });

      expect(applied, isTrue);
      final rows = await appDatabase.db.query('lessons');
      expect(rows, hasLength(1));
      expect(rows.single['name'], 'درس بدون نام');
      expect(rows.single['category'], isNull);
    });

    test(
      'a blank remote title falls back to a name that is deduplicated too',
      () async {
        await appDatabase.db.insert('lessons', {
          'sync_id': 'local-lesson',
          'name': kUnnamedRemoteLesson,
          'created_at': '2026-08-01T10:00:00.000Z',
          'updated_at': '2026-08-01T10:00:00.000Z',
        });

        final applied = await appDatabase.db.transaction((txn) async {
          return service.applyRemoteLessonForTest(txn, {
            'syncId': 'remote-blank-name',
            'name': '   ',
            'createdAt': '2026-08-01T10:00:00.000Z',
            'updatedAt': '2026-08-20T10:00:00.000Z',
          });
        });

        expect(applied, isTrue);
        final names = (await appDatabase.db.query('lessons'))
            .map((row) => row['name'])
            .toList();
        expect(names, hasLength(2));
        expect(names, contains('$kUnnamedRemoteLesson (2)'));
      },
    );

    test(
      'a remote title past the editor ceiling is stored at a title it accepts',
      () async {
        // The editor refuses a title longer than 200 characters, so a remote
        // row stored with one exists but cannot be saved again - the user sees
        // "نام درس نباید بیشتر از ۲۰۰ نویسه باشد" on a lesson they just opened.
        final longName = List.filled(250, 'ب').join();

        final applied = await appDatabase.db.transaction((txn) async {
          return service.applyRemoteLessonForTest(txn, {
            'syncId': 'remote-long-name',
            'name': longName,
            'createdAt': '2026-08-01T10:00:00.000Z',
            'updatedAt': '2026-08-20T10:00:00.000Z',
          });
        });

        expect(applied, isTrue);
        final row = (await appDatabase.db.query('lessons')).single;
        final stored = row['name'] as String;
        expect(stored.length, lessThanOrEqualTo(200));
        expect(stored, stored.trim());
        await LessonRepository(appDatabase.db).update(
          row['lesson_id'] as int,
          stored,
          null,
          null,
        );
      },
    );

    test('records without a usable sync id are skipped', () async {
      final lessonSkipped = await appDatabase.db.transaction((txn) async {
        return service.applyRemoteLessonForTest(txn, {
          'syncId': 99,
          'name': 'خراب',
        });
      });
      final reviewSkipped = await appDatabase.db.transaction((txn) async {
        return service.applyRemoteReviewForTest(txn, {
          'syncId': null,
          'lessonSyncId': 'lesson-1',
        });
      });

      expect(lessonSkipped, isFalse);
      expect(reviewSkipped, isFalse);
      expect(await appDatabase.db.query('lessons'), isEmpty);
      expect(await appDatabase.db.query('review_sessions'), isEmpty);
    });

    test('a remote review with garbage dates is skipped, not epoch-stored',
        () async {
      await appDatabase.db.insert('lessons', {
        'sync_id': 'lesson-1',
        'name': 'ریاضی',
        'created_at': '2026-08-01T10:00:00.000Z',
        'updated_at': '2026-08-01T10:00:00.000Z',
      });

      final applied = await appDatabase.db.transaction((txn) async {
        return service.applyRemoteReviewForTest(txn, {
          'syncId': 'remote-review-bad-date',
          'lessonSyncId': 'lesson-1',
          'startTime': 'not-a-date',
          'endTime': 'also-not-a-date',
          'durationSeconds': 600,
          'createdAt': '2026-08-20T09:10:00.000Z',
          'updatedAt': '2026-08-20T10:00:00.000Z',
        });
      });

      expect(applied, isFalse);
      expect(await appDatabase.db.query('review_sessions'), isEmpty);
    });

    test('a remote review whose end is not after its start is skipped',
        () async {
      await appDatabase.db.insert('lessons', {
        'sync_id': 'lesson-1',
        'name': 'ریاضی',
        'created_at': '2026-08-01T10:00:00.000Z',
        'updated_at': '2026-08-01T10:00:00.000Z',
      });

      Future<bool> applyWithTimes(String start, String end) =>
          appDatabase.db.transaction((txn) async {
            return service.applyRemoteReviewForTest(txn, {
              'syncId': 'remote-review-times',
              'lessonSyncId': 'lesson-1',
              'startTime': start,
              'endTime': end,
              'durationSeconds': 600,
              'createdAt': '2026-08-20T09:10:00.000Z',
              'updatedAt': '2026-08-20T10:00:00.000Z',
            });
          });

      expect(
        await applyWithTimes(
          '2026-08-20T10:00:00.000Z',
          '2026-08-20T09:00:00.000Z',
        ),
        isFalse,
      );
      expect(
        await applyWithTimes(
          '2026-08-20T10:00:00.000Z',
          '2026-08-20T10:00:00.000Z',
        ),
        isFalse,
      );
      expect(await appDatabase.db.query('review_sessions'), isEmpty);

      expect(
        await applyWithTimes(
          '2026-08-20T10:00:00.000Z',
          '2026-08-20T10:10:00.000Z',
        ),
        isTrue,
      );
      final stored = (await appDatabase.db.query('review_sessions')).single;
      expect(stored['start_time'], '2026-08-20T10:00:00.000Z');
      expect(stored['end_time'], '2026-08-20T10:10:00.000Z');
    });

    test('an out-of-range remote rating, round and badge are stored as unknown',
        () async {
      await appDatabase.db.insert('lessons', {
        'sync_id': 'lesson-1',
        'name': 'ریاضی',
        'created_at': '2026-08-01T10:00:00.000Z',
        'updated_at': '2026-08-01T10:00:00.000Z',
      });

      Future<bool> applyWith({
        required String syncId,
        required String startTime,
        required int quality,
        required int round,
        required int badge,
      }) =>
          appDatabase.db.transaction((txn) async {
            return service.applyRemoteReviewForTest(txn, {
              'syncId': syncId,
              'lessonSyncId': 'lesson-1',
              'startTime': startTime,
              'endTime': DateTime.parse(startTime)
                  .add(const Duration(minutes: 10))
                  .toIso8601String(),
              'durationSeconds': 600,
              'quality': quality,
              'reviewRound': round,
              'queueReviewNo': badge,
              'createdAt': startTime,
              'updatedAt': startTime,
            });
          });

      expect(
        await applyWith(
          syncId: 'review-bad',
          startTime: '2026-08-20T09:00:00.000Z',
          quality: 99,
          round: 0,
          badge: -2,
        ),
        isTrue,
      );
      expect(
        await applyWith(
          syncId: 'review-good',
          startTime: '2026-08-21T09:00:00.000Z',
          quality: 3,
          round: 1,
          badge: 1,
        ),
        isTrue,
      );

      final stored = await appDatabase.db.query('review_sessions');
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

    test('a review with wrong-typed fields is stored with defaults', () async {
      await appDatabase.db.insert('lessons', {
        'sync_id': 'lesson-1',
        'name': 'ریاضی',
        'created_at': '2026-08-01T10:00:00.000Z',
        'updated_at': '2026-08-01T10:00:00.000Z',
      });

      final applied = await appDatabase.db.transaction((txn) async {
        return service.applyRemoteReviewForTest(txn, {
          'syncId': 'remote-review-1',
          'lessonSyncId': 'lesson-1',
          'startTime': '2026-08-20T09:00:00.000Z',
          'endTime': '2026-08-20T09:10:00.000Z',
          'durationSeconds': 'six hundred',
          'countsAsReview': 'yes',
          'title': 42,
          'createdAt': '2026-08-20T09:10:00.000Z',
          'updatedAt': '2026-08-20T10:00:00.000Z',
        });
      });

      expect(applied, isTrue);
      final rows = await appDatabase.db.query('review_sessions');
      expect(rows, hasLength(1));
      expect(rows.single['duration_seconds'], 0);
      expect(rows.single['counts_as_review'], 0);
      expect(rows.single['notes'], isNull);
    });
  });

  // Provenance has to travel with the row, or the other device scores a
  // synthetic queue credit as a measured sitting - the exact guessing the
  // `source` column exists to prevent.
  group('session provenance crosses devices', () {
    Future<void> seedLessonAndReview({String? source}) async {
      await appDatabase.db.insert('lessons', {
        'sync_id': 'lesson-1',
        'name': 'ریاضی',
        'created_at': '2026-08-01T10:00:00.000Z',
        'updated_at': '2026-08-01T10:00:00.000Z',
      });
      await appDatabase.db.insert('review_sessions', {
        'sync_id': 'review-1',
        'lesson_id': 1,
        'start_time': '2026-08-20T09:00:00.000Z',
        'end_time': '2026-08-20T09:10:00.000Z',
        'duration_seconds': 900,
        'counts_as_review': 1,
        'source': source,
        'created_at': '2026-08-20T09:10:00.000Z',
        'updated_at': '2026-08-20T10:00:00.000Z',
      });
    }

    Future<Map<String, Object?>> storedReview() async =>
        (await appDatabase.db.query(
          'review_sessions',
          where: 'sync_id = ?',
          whereArgs: ['review-1'],
        ))
            .single;

    test('a differing provenance is a change, not an identical record', () {
      // Same everything else, local newer: the provenance difference alone must
      // produce the upload. Before the comparison learned about `source`,
      // `differs` stayed false and the loop skipped the record outright, so the
      // other device kept scoring a queue credit as a measured sitting.
      final upload = service.compareForTest(
        localRows: [localReview(source: 'quick')],
        remoteRows: {
          'review-1': remoteReview(
            source: 'timed',
            updatedAt: '2026-08-20T09:00:00.000Z',
          ),
        },
        entity: SyncEntity.review,
      );

      expect(upload, hasLength(1));
      expect(upload.single.direction, SyncDirection.upload);

      // Equal timestamps are a concurrent edit, so a provenance clash goes to
      // the person instead of being overwritten silently.
      final clash = service.compareForTest(
        localRows: [localReview(source: 'quick')],
        remoteRows: {'review-1': remoteReview(source: 'timed')},
        entity: SyncEntity.review,
      );

      expect(clash, hasLength(1));
      expect(clash.single.direction, SyncDirection.receive);
      expect(clash.single.requiresExplicitApproval, isTrue);
    });

    test('an absent provenance is no opinion, not a difference', () {
      // The badge number's contract, for the same reason: an older client
      // sends no `source`, and treating that silence as an edit would make
      // every sync with such a device report a change forever.
      final changes = service.compareForTest(
        localRows: [localReview(source: 'quick')],
        remoteRows: {'review-1': remoteReview(source: null)},
        entity: SyncEntity.review,
      );

      expect(changes, isEmpty);
    });

    test('a remote row carries its provenance into the local row', () async {
      await seedLessonAndReview();

      final applied = await service.applyRemoteReviewForTest(
        appDatabase.db,
        {...remoteReview(source: 'quick'), 'syncId': 'review-1'},
      );

      expect(applied, isTrue);
      expect((await storedReview())['source'], 'quick');
    });

    test('an older client without provenance cannot erase the local one',
        () async {
      await seedLessonAndReview(source: 'timed');

      final applied = await service.applyRemoteReviewForTest(
        appDatabase.db,
        {...remoteReview(), 'syncId': 'review-1'},
      );

      expect(applied, isTrue);
      expect(
        (await storedReview())['source'],
        'timed',
        reason: 'absence is no opinion, exactly like the badge number',
      );
    });
  });

  group('incrementalReadCursor', () {
    final now = DateTime.utc(2026, 9, 7, 12);

    test('a database with no applied sync reads everything', () {
      expect(
        FirestoreSyncService.incrementalReadCursor(
          lastAppliedAt: null,
          now: now,
        ),
        isNull,
      );
    });

    test('the last applied sync bounds the read one day earlier', () {
      expect(
        FirestoreSyncService.incrementalReadCursor(
          lastAppliedAt: now.subtract(const Duration(hours: 6)),
          now: now,
        ),
        now.subtract(const Duration(hours: 30)),
      );
    });

    test('a watermark older than the cap reads everything again', () {
      expect(
        FirestoreSyncService.incrementalReadCursor(
          lastAppliedAt: now.subtract(const Duration(days: 120)),
          now: now,
        ),
        isNull,
      );
    });

    test('the cap is inclusive: exactly ninety days still bounds the read', () {
      expect(
        FirestoreSyncService.incrementalReadCursor(
          lastAppliedAt: now.subtract(const Duration(days: 90)),
          now: now,
        ),
        now.subtract(const Duration(days: 91)),
      );
    });

    test('a watermark in the future reads everything', () {
      expect(
        FirestoreSyncService.incrementalReadCursor(
          lastAppliedAt: now.add(const Duration(hours: 2)),
          now: now,
        ),
        isNull,
      );
    });

    test('the newest applied sync wins, and prepared rows do not count',
        () async {
      Future<void> insert(String id, String createdAt, String state) =>
          appDatabase.db.insert('sync_backups', {
            'backup_id': id,
            'created_at': createdAt,
            'state': state,
            'summary': '{}',
            'payload': '[]',
          });

      expect(await service.lastAppliedSyncAtForTest(), isNull);

      await insert('a', '2026-09-01T10:00:00.000Z', 'applied');
      await insert('b', '2026-09-05T10:00:00.000Z', 'prepared');
      await insert('c', '2026-09-03T10:00:00.000Z', 'applied');

      expect(
        await service.lastAppliedSyncAtForTest(),
        DateTime.utc(2026, 9, 3, 10),
      );
    });
  });

  group('restore and merge baselines', () {
    // A successful sync writes one `sync_base:<entity>:<syncId>` row per record:
    // the field values both devices agreed on. Those rows describe the data as
    // it was *then*, so a restore that replaces the rows must not leave them
    // behind - the next comparison would treat the restored values as local
    // edits and push them over the cloud without asking.
    Map<String, Object?> lessonRow({
      String syncId = 'lesson-1',
      String name = 'ریاضی',
    }) =>
        {
          'lesson_id': 1,
          'sync_id': syncId,
          'name': name,
          'category': null,
          'description': null,
          'created_at': '2026-01-01T00:00:00.000Z',
          'updated_at': '2026-01-02T00:00:00.000Z',
          'deleted_at': null,
          'is_archived': 0,
        };

    Future<void> storeBackup(String payload) => appDatabase.db.insert(
          'sync_backups',
          {
            'backup_id': 'backup-1',
            'created_at': '2026-01-03T00:00:00.000Z',
            'state': 'prepared',
            'summary': '{}',
            'payload': payload,
          },
        );

    Future<void> seedSyncedLesson() async {
      await appDatabase.db.insert('lessons', lessonRow(name: 'ریاضی'));
      await service.saveSyncBase(SyncEntity.lesson, 'lesson-1', {
        'name': 'ریاضی',
        'category': null,
        'description': null,
        'isArchived': false,
        'deletedAt': null,
      });
    }

    test('a restore drops every merge baseline it invalidated', () async {
      await seedSyncedLesson();
      await storeBackup(
        encodeSyncSnapshot(
          lessons: [lessonRow(name: 'شیمی')],
          reviews: const [],
        ),
      );

      await service.restoreBackup('backup-1');

      expect(await service.loadSyncBases(SyncEntity.lesson), isEmpty);
      expect(await service.loadSyncBases(SyncEntity.review), isEmpty);
      final restored = await appDatabase.db.query(
        'lessons',
        columns: ['name'],
      );
      expect(restored.single['name'], 'شیمی');
    });

    test('a stale baseline hides the question a restore should raise',
        () async {
      // The cloud still holds the value the last sync agreed on; the local row
      // was replaced by an older snapshot. With the baseline of that old sync
      // still present, only the local side looks changed, so the restored
      // value is uploaded straight over the cloud. Without it the two sides
      // genuinely differ and the user has to approve.
      final staleBase = <String, Object?>{
        'name': 'ریاضی',
        'category': null,
        'description': null,
        'isArchived': false,
        'deletedAt': null,
      };
      final remote = <String, dynamic>{
        'name': 'ریاضی',
        'category': null,
        'description': null,
        'isArchived': false,
        'deletedAt': null,
        'updatedAt': '2026-01-02T00:00:00.000Z',
      };

      final withStaleBase = service.compareForTest(
        localRows: [lessonRow(name: 'شیمی')],
        remoteRows: {'lesson-1': remote},
        entity: SyncEntity.lesson,
        baseBySyncId: {'lesson-1': staleBase},
      );
      final withoutBase = service.compareForTest(
        localRows: [lessonRow(name: 'شیمی')],
        remoteRows: {'lesson-1': remote},
        entity: SyncEntity.lesson,
      );

      expect(withStaleBase, hasLength(1));
      expect(withStaleBase.single.requiresExplicitApproval, isFalse);
      expect(withoutBase, hasLength(1));
      expect(withoutBase.single.requiresExplicitApproval, isTrue);
    });
  });
}
