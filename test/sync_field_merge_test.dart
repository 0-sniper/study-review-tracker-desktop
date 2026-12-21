import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/sync/services/firestore_sync_service.dart';
import 'package:study_review_tracker/features/sync/services/sync_field_merge.dart';

/// Two devices editing the same lesson used to mean one edit died: the whole
/// record was replaced. These tests hold the app to the README's promise that
/// an unrelated concurrent edit survives.
void main() {
  group('three-way field merge', () {
    test('edits to different fields both survive', () {
      final result = mergeSyncFields(
        base: {'name': 'ریاضی', 'category': null},
        local: {'name': 'ریاضی ۲', 'category': null},
        remote: {'name': 'ریاضی', 'category': 'علوم پایه'},
      );

      expect(result.outcome, SyncMergeOutcome.merged);
      expect(result.fields, {'name': 'ریاضی ۲', 'category': 'علوم پایه'});
      expect(result.conflictingFields, isEmpty);
    });

    test('the same field edited on both sides is a conflict', () {
      final result = mergeSyncFields(
        base: {'name': 'ریاضی'},
        local: {'name': 'ریاضی ۲'},
        remote: {'name': 'ریاضی ۳'},
      );

      expect(result.outcome, SyncMergeOutcome.conflict);
      expect(result.conflictingFields, ['name']);
    });

    test('a field only the other side touched takes the other value', () {
      final result = mergeSyncFields(
        base: {'name': 'ریاضی', 'category': null},
        local: {'name': 'ریاضی', 'category': null},
        remote: {'name': 'ریاضی', 'category': 'علوم پایه'},
      );

      expect(result.outcome, SyncMergeOutcome.merged);
      expect(result.fields['category'], 'علوم پایه');
    });

    test('a value the other side cleared is cleared here too', () {
      final result = mergeSyncFields(
        base: {'name': 'ریاضی', 'description': 'فصل ۱'},
        local: {'name': 'ریاضی', 'description': 'فصل ۱'},
        remote: {'name': 'ریاضی', 'description': null},
      );

      expect(result.outcome, SyncMergeOutcome.merged);
      expect(result.fields['description'], isNull);
    });

    test('identical sides are not a change', () {
      final result = mergeSyncFields(
        base: {'name': 'ریاضی'},
        local: {'name': 'ریاضی'},
        remote: {'name': 'ریاضی'},
      );

      expect(result.outcome, SyncMergeOutcome.unchanged);
      expect(result.conflictingFields, isEmpty);
    });
  });

  group('sync preview merges instead of replacing', () {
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

    Map<String, Object?> localLesson({String name = 'ریاضی ۲'}) => {
          'sync_id': 'lesson-1',
          'name': name,
          'category': null,
          'description': null,
          'is_archived': 0,
          'created_at': '2026-08-01T10:00:00.000Z',
          'updated_at': '2026-08-21T10:00:00.000Z',
          'deleted_at': null,
        };

    Map<String, dynamic> remoteLesson({
      String name = 'ریاضی',
      String? category = 'علوم پایه',
      String updatedAt = '2026-08-20T10:00:00.000Z',
      String? deletedAt,
    }) =>
        {
          'name': name,
          'category': category,
          'description': null,
          'isArchived': false,
          'createdAt': '2026-08-01T10:00:00.000Z',
          'updatedAt': updatedAt,
          'deletedAt': deletedAt,
        };

    Map<String, Object?> baseLesson() => {
          'name': 'ریاضی',
          'category': null,
          'description': null,
          'isArchived': false,
          'deletedAt': null,
        };

    test('a rename here and a category there arrive as one merged row', () {
      final changes = service.compareForTest(
        localRows: [localLesson()],
        remoteRows: {'lesson-1': remoteLesson()},
        entity: SyncEntity.lesson,
        baseBySyncId: {'lesson-1': baseLesson()},
      );

      expect(changes, hasLength(1));
      final change = changes.single;
      expect(change.direction, SyncDirection.receive);
      expect(
        change.requiresExplicitApproval,
        isFalse,
        reason: 'nothing is being discarded, so nothing needs approving',
      );
      expect(change.remoteData!['name'], 'ریاضی ۲');
      expect(change.remoteData!['category'], 'علوم پایه');
    });

    test('the same field edited twice still asks before replacing', () {
      final changes = service.compareForTest(
        localRows: [localLesson(name: 'ریاضی ۲')],
        remoteRows: {
          'lesson-1': remoteLesson(
            name: 'ریاضی ۳',
            category: null,
            updatedAt: '2026-08-21T10:00:00.000Z',
          ),
        },
        entity: SyncEntity.lesson,
        baseBySyncId: {'lesson-1': baseLesson()},
      );

      expect(changes.single.requiresExplicitApproval, isTrue);
      expect(changes.single.summary, contains('نام'));
    });

    test('a deletion from another device is never merged in silently', () {
      final changes = service.compareForTest(
        localRows: [localLesson()],
        remoteRows: {
          'lesson-1': remoteLesson(
            name: 'ریاضی',
            category: null,
            deletedAt: '2026-08-21T09:00:00.000Z',
          ),
        },
        entity: SyncEntity.lesson,
        baseBySyncId: {'lesson-1': baseLesson()},
      );

      final change = changes.single;
      expect(
        change.requiresExplicitApproval,
        isTrue,
        reason: 'a merge must never delete a record without being asked',
      );
      expect(change.summary, contains('حذف'));
    });

    test('a review edited in two places keeps both edits too', () {
      final changes = service.compareForTest(
        localRows: [
          {
            'sync_id': 'review-1',
            'lessonSyncId': 'lesson-1',
            'start_time': '2026-08-20T10:00:00.000Z',
            'end_time': '2026-08-20T10:20:00.000Z',
            'duration_seconds': 1200,
            'counts_as_review': 1,
            'quality': null,
            'review_round': 1,
            'queue_review_no': null,
            'notes': 'یادداشت من',
            'updated_at': '2026-08-21T10:00:00.000Z',
            'deleted_at': null,
          },
        ],
        remoteRows: {
          'review-1': {
            'lessonSyncId': 'lesson-1',
            'startTime': '2026-08-20T10:00:00.000Z',
            'endTime': '2026-08-20T10:20:00.000Z',
            'durationSeconds': 1200,
            'countsAsReview': true,
            'quality': 4,
            'reviewRound': 1,
            'queueReviewNo': null,
            'title': 'یادداشت من',
            'updatedAt': '2026-08-20T10:00:00.000Z',
            'deletedAt': null,
          },
        },
        entity: SyncEntity.review,
        baseBySyncId: {
          'review-1': {
            'lessonSyncId': 'lesson-1',
            'startTime': '2026-08-20T10:00:00.000Z',
            'endTime': '2026-08-20T10:20:00.000Z',
            'durationSeconds': 1200,
            'countsAsReview': true,
            'quality': null,
            'reviewRound': 1,
            'queueReviewNo': null,
            'title': null,
            'deletedAt': null,
          },
        },
      );

      expect(changes.single.requiresExplicitApproval, isFalse);
      expect(changes.single.remoteData!['title'], 'یادداشت من');
      expect(changes.single.remoteData!['quality'], 4);
    });

    test('a deleted record takes its merge baseline with it', () async {
      Future<int> insertLessonRow(Map<String, Object?> row) =>
          appDatabase.db.insert('lessons', row);

      await insertLessonRow({
        'name': 'ریاضی',
        'created_at': '2026-08-01T10:00:00.000Z',
        'updated_at': '2026-08-01T10:00:00.000Z',
        'sync_id': 'lesson-1',
      });
      final deletedLessonId = await insertLessonRow({
        'name': 'فیزیک',
        'created_at': '2026-08-01T10:00:00.000Z',
        'updated_at': '2026-08-22T10:00:00.000Z',
        'sync_id': 'lesson-2',
        'deleted_at': '2026-08-22T10:00:00.000Z',
      });
      await appDatabase.db.insert('review_sessions', {
        'sync_id': 'review-1',
        'lesson_id': deletedLessonId,
        'start_time': '2026-08-20T10:00:00.000Z',
        'end_time': '2026-08-20T10:20:00.000Z',
        'duration_seconds': 1200,
        'created_at': '2026-08-20T10:00:00.000Z',
        'updated_at': '2026-08-22T10:00:00.000Z',
        'deleted_at': '2026-08-22T10:00:00.000Z',
      });
      await service.saveSyncBase(SyncEntity.lesson, 'lesson-1', baseLesson());
      await service.saveSyncBase(SyncEntity.lesson, 'lesson-2', baseLesson());
      await service.saveSyncBase(SyncEntity.review, 'review-1', const {
        'title': null,
      });

      await service.purgeDeletedSyncBases();

      final lessons = await service.loadSyncBases(SyncEntity.lesson);
      expect(lessons.containsKey('lesson-1'), isTrue);
      expect(
        lessons.containsKey('lesson-2'),
        isFalse,
        reason: 'a tombstone has no fields left to merge',
      );
      final reviews = await service.loadSyncBases(SyncEntity.review);
      expect(reviews, isEmpty);
    });

    test('the merge baseline survives a round trip through the database',
        () async {
      await service.saveSyncBase(
        SyncEntity.lesson,
        'lesson-1',
        baseLesson(),
      );

      final loaded = await service.loadSyncBases(SyncEntity.lesson);

      expect(loaded['lesson-1'], baseLesson());
    });
  });
}
