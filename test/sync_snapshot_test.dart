import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/shared/data/exceptions.dart';
import 'package:study_review_tracker/features/sync/services/firestore_sync_service.dart';
import 'package:study_review_tracker/features/sync/services/sync_snapshot.dart';

/// The restore list is the only way back from a replaced database, so a
/// payload that cannot be restored completely has to be refused before
/// anything is deleted. These tests run the real SQLite schema (in memory), the
/// real `sync_backups` rows and the real restore path - no mocks.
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

  Map<String, Object?> lessonRow({int id = 1, String name = 'ریاضی'}) => {
        'lesson_id': id,
        'sync_id': 'lesson-$id',
        'name': name,
        'category': null,
        'description': null,
        'created_at': '2026-01-01T00:00:00.000Z',
        'updated_at': '2026-01-01T00:00:00.000Z',
        'deleted_at': null,
        'is_archived': 0,
      };

  Map<String, Object?> reviewRow({int id = 1, int lessonId = 1}) => {
        'session_id': id,
        'sync_id': 'review-$id',
        'lesson_id': lessonId,
        'start_time': '2026-01-02T08:00:00.000Z',
        'end_time': '2026-01-02T08:30:00.000Z',
        'duration_seconds': 1800,
        'counts_as_review': 1,
        'quality': 3,
        'review_round': 1,
        'queue_review_no': 1,
        'source': null,
        'notes': null,
        'created_at': '2026-01-02T08:30:00.000Z',
        'updated_at': '2026-01-02T08:30:00.000Z',
        'deleted_at': null,
      };

  Future<void> storeBackup(String payload) => appDatabase.db.insert(
        'sync_backups',
        {
          'backup_id': 'backup-1',
          'created_at': '2026-01-03T00:00:00.000Z',
          'state': 'prepared',
          'summary': jsonEncode({'lessons': 1, 'reviews': 1}),
          'payload': payload,
        },
      );

  Future<void> seedCurrentData() async {
    await appDatabase.db.insert('lessons', lessonRow(id: 99, name: 'زیست'));
    await appDatabase.db.insert(
      'review_sessions',
      reviewRow(id: 99, lessonId: 99),
    );
  }

  Future<int> rowCount(String table) async {
    final rows = await appDatabase.db.rawQuery(
      'SELECT COUNT(*) AS total FROM $table',
    );
    return rows.first['total'] as int;
  }

  Future<void> expectRefused(String payload, String reason) async {
    await seedCurrentData();
    await storeBackup(payload);

    await expectLater(
      service.restoreBackup('backup-1'),
      throwsA(isA<ValidationException>()),
      reason: reason,
    );
    expect(await rowCount('lessons'), 1, reason: reason);
    expect(await rowCount('review_sessions'), 1, reason: reason);
    final kept = await appDatabase.db.query('lessons', columns: ['name']);
    expect(kept.single['name'], 'زیست', reason: reason);
  }

  group('decodeSyncSnapshot', () {
    test('reads the untagged payload every earlier build wrote', () {
      final snapshot = decodeSyncSnapshot(
        jsonEncode({
          'lessons': [lessonRow(id: 3)],
          'reviews': [reviewRow(id: 3, lessonId: 3)],
        }),
      );

      expect(snapshot.version, 0);
      expect(snapshot.lessons.single['lesson_id'], 3);
      expect(snapshot.reviews.single['session_id'], 3);
    });

    test('accepts the payload this build writes', () {
      final snapshot = decodeSyncSnapshot(
        encodeSyncSnapshot(
          lessons: [lessonRow(id: 4)],
          reviews: [reviewRow(id: 4, lessonId: 4)],
        ),
      );

      expect(snapshot.version, syncSnapshotVersion);
      expect(snapshot.lessons, hasLength(1));
      expect(snapshot.reviews, hasLength(1));
    });

    test('missing sections read as empty instead of throwing', () {
      final snapshot = decodeSyncSnapshot('{}');

      expect(snapshot.lessons, isEmpty);
      expect(snapshot.reviews, isEmpty);
    });

    test('a payload that is not an object is refused', () {
      expect(
        () => decodeSyncSnapshot('[1, 2, 3]'),
        throwsA(isA<ValidationException>()),
      );
    });

    test('unreadable JSON is refused', () {
      expect(
        () => decodeSyncSnapshot('{"lessons": ['),
        throwsA(isA<ValidationException>()),
      );
    });

    test('a foreign format tag is refused', () {
      expect(
        () => decodeSyncSnapshot(
          jsonEncode({
            'format': 'some-other-app',
            'lessons': [],
            'reviews': [],
          }),
        ),
        throwsA(isA<ValidationException>()),
      );
    });

    test('a version from a newer build is refused by name', () {
      expect(
        () => decodeSyncSnapshot(
          jsonEncode({
            'format': syncSnapshotFormat,
            'version': syncSnapshotVersion + 1,
            'lessons': [],
            'reviews': [],
          }),
        ),
        throwsA(
          isA<ValidationException>().having(
            (error) => error.message,
            'message',
            contains('نسخهٔ جدیدتر'),
          ),
        ),
      );
    });

    test('a row naming an unknown column is refused', () {
      expect(
        () => decodeSyncSnapshot(
          jsonEncode({
            'lessons': [
              {...lessonRow(id: 1), 'favourite_color': 'blue'},
            ],
            'reviews': [],
          }),
        ),
        throwsA(isA<ValidationException>()),
      );
    });
  });

  test('the accepted column sets match the live tables', () async {
    Future<Set<String>> columnsOf(String table) async {
      final rows = await appDatabase.db.rawQuery('PRAGMA table_info($table)');
      return {for (final row in rows) row['name'] as String};
    }

    expect(await columnsOf('lessons'), lessonSnapshotColumns);
    expect(await columnsOf('review_sessions'), reviewSnapshotColumns);
  });

  group('restoreBackup', () {
    test('restores an untagged version 0 payload', () async {
      await seedCurrentData();
      await storeBackup(
        jsonEncode({
          'lessons': [lessonRow(id: 5, name: 'شیمی')],
          'reviews': [reviewRow(id: 5, lessonId: 5)],
        }),
      );

      await service.restoreBackup('backup-1');

      expect(await rowCount('lessons'), 1);
      expect(await rowCount('review_sessions'), 1);
      final rows = await appDatabase.db.query('lessons', columns: ['name']);
      expect(rows.single['name'], 'شیمی');
    });

    test('restores the versioned payload this build writes', () async {
      await seedCurrentData();
      await storeBackup(
        encodeSyncSnapshot(
          lessons: [lessonRow(id: 7, name: 'فیزیک')],
          reviews: [reviewRow(id: 7, lessonId: 7)],
        ),
      );

      await service.restoreBackup('backup-1');

      final rows = await appDatabase.db.query('lessons', columns: ['name']);
      expect(rows.single['name'], 'فیزیک');
      final sessions = await appDatabase.db.query(
        'review_sessions',
        columns: ['lesson_id', 'duration_seconds'],
      );
      expect(sessions.single['lesson_id'], 7);
      expect(sessions.single['duration_seconds'], 1800);
    });

    test('a corrupt payload changes nothing', () async {
      await expectRefused('{"lessons": [', 'corrupt JSON');
    });

    test('a newer-version payload changes nothing', () async {
      await expectRefused(
        jsonEncode({
          'format': syncSnapshotFormat,
          'version': syncSnapshotVersion + 1,
          'lessons': [lessonRow(id: 2)],
          'reviews': [],
        }),
        'newer version',
      );
    });

    test('a payload with an unknown column changes nothing', () async {
      await expectRefused(
        jsonEncode({
          'lessons': [
            {...lessonRow(id: 2), 'favourite_color': 'blue'},
          ],
          'reviews': [],
        }),
        'unknown column',
      );
    });

    test('a review whose lesson is missing changes nothing', () async {
      await expectRefused(
        jsonEncode({
          'lessons': [lessonRow(id: 2)],
          'reviews': [reviewRow(id: 2, lessonId: 3)],
        }),
        'orphan review',
      );
    });

    test('duplicate ids change nothing', () async {
      await expectRefused(
        jsonEncode({
          'lessons': [lessonRow(id: 2), lessonRow(id: 2, name: 'تاریخ')],
          'reviews': [],
        }),
        'duplicate ids',
      );
    });
  });

  test('the dialog can show the refusal message as it stands', () {
    expect(
      service.syncErrorMessage(
        const ValidationException('پشتیبان در بخش درس ستون «name» را ندارد'),
      ),
      'پشتیبان در بخش درس ستون «name» را ندارد',
    );
  });
}
