import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/core/config/app_config.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/shared/data/exceptions.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';

/// Migrations had no coverage at all, and a broken one bricks the app on
/// launch: `AppDatabase.open` wraps every failure into a startup error screen
/// with no recovery path.
void main() {
  sqfliteFfiInit();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('srt_db_test');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  /// A real on-disk path, needed by every test that closes and reopens the
  /// same database - an in-memory database does not survive a close.
  String filePath(String name) => p.join(tempDir.path, '$name.db');

  Future<Set<String>> tableNames(Database db) async {
    final rows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    return rows.map((row) => row['name'] as String).toSet();
  }

  Future<Set<String>> indexNames(Database db) async {
    final rows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'idx_%'",
    );
    return rows.map((row) => row['name'] as String).toSet();
  }

  Future<Set<String>> columnNames(Database db, String table) async {
    final rows = await db.rawQuery('PRAGMA table_info($table)');
    return rows.map((row) => row['name'] as String).toSet();
  }

  test('a fresh database has the full schema and every index', () async {
    final appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    addTearDown(appDatabase.close);

    expect(
      await tableNames(appDatabase.db),
      containsAll(['lessons', 'review_sessions', 'sync_meta', 'sync_backups']),
    );
    expect(
      await indexNames(appDatabase.db),
      containsAll([
        'idx_review_lesson_id',
        'idx_review_start_time',
        'idx_lessons_sync_id',
        'idx_reviews_sync_id',
        'idx_reviews_active_start',
        'idx_reviews_lesson_start',
        'idx_lessons_active',
      ]),
    );
    expect(
      await columnNames(appDatabase.db, 'review_sessions'),
      containsAll(['sync_id', 'updated_at', 'deleted_at', 'counts_as_review']),
    );
  });

  test('foreign keys are enforced', () async {
    final appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    addTearDown(appDatabase.close);

    expect(
      () => appDatabase.db.insert('review_sessions', {
        'lesson_id': 4242,
        'start_time': '2026-08-29T10:00:00.000Z',
        'end_time': '2026-08-29T10:10:00.000Z',
        'duration_seconds': 600,
        'created_at': '2026-08-29T10:10:00.000Z',
      }),
      throwsA(isA<DatabaseException>()),
    );
  });

  test('the sync-metadata backfill runs once and records a marker', () async {
    final appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    addTearDown(appDatabase.close);

    final marker = await appDatabase.db.query(
      'sync_meta',
      where: 'key = ?',
      whereArgs: ['sync_backfill_completed_at'],
    );
    expect(
      marker,
      hasLength(1),
      reason: 'without the marker every launch rescans both tables',
    );

    final device = await appDatabase.db.query(
      'sync_meta',
      where: 'key = ?',
      whereArgs: ['device_id'],
    );
    expect(device, hasLength(1));
  });

  test('reopening does not duplicate the device id or the marker', () async {
    final path = filePath('reopen');
    final first = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: path,
    );
    await first.close();

    final second = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: path,
    );
    addTearDown(second.close);

    final meta = await second.db.query('sync_meta');
    final keys = meta.map((row) => row['key']).toList();
    expect(keys.where((key) => key == 'device_id'), hasLength(1));
    expect(
      keys.where((key) => key == 'sync_backfill_completed_at'),
      hasLength(1),
    );
  });

  test('opening an older build against a newer file still succeeds', () async {
    final path = filePath('downgrade');
    final current = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: path,
    );
    await current.close();

    // Simulates installing a previous release: sqflite throws by default on a
    // version decrease, which used to make the app permanently unstartable.
    final older = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: path,
      version: AppConfig.dbVersion - 1,
    );
    addTearDown(older.close);

    expect(
      await tableNames(older.db),
      containsAll([
        'lessons',
        'review_sessions',
        'sync_meta',
        'sync_backups',
        'recommendation_events',
      ]),
    );
  });

  test('v11 adds the session source and the local event log', () async {
    // v11 is additive: a v10 file keeps every row, gains a nullable `source`
    // (unknown provenance, never a guess) and the recommendation log table.
    final path = filePath('v11-upgrade');
    final v10 = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: path,
      version: 10,
    );
    await v10.close();

    final upgraded = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: path,
    );
    addTearDown(upgraded.close);

    final columns = await upgraded.db.rawQuery(
      'PRAGMA table_info(review_sessions)',
    );
    expect(
      columns.map((row) => row['name']),
      contains('source'),
    );
    // No backfill: a pre-v11 row cannot prove how it was recorded.
    final reviews = await upgraded.db.query('review_sessions');
    expect(reviews.every((row) => row['source'] == null), isTrue);
    expect(await tableNames(upgraded.db), contains('recommendation_events'));
    // The log is local-only and must not become part of a sync payload.
    expect(
      await indexNames(upgraded.db),
      contains('idx_recommendation_events_time'),
    );
  });

  group('upgrading a legacy file', () {
    /// Builds the v1 schema by hand - the shape shipped before sync existed.
    Future<void> createLegacyDatabase(String path) async {
      final db = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(version: 1),
      );
      await db.execute('''
        CREATE TABLE lessons (
            lesson_id     INTEGER PRIMARY KEY AUTOINCREMENT,
            name          TEXT NOT NULL COLLATE NOCASE UNIQUE,
            category      TEXT,
            description   TEXT,
            created_at    TEXT NOT NULL,
            is_archived   INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await db.execute('''
        CREATE TABLE review_sessions (
            session_id        INTEGER PRIMARY KEY AUTOINCREMENT,
            lesson_id         INTEGER NOT NULL REFERENCES lessons(lesson_id) ON DELETE CASCADE,
            start_time        TEXT NOT NULL,
            end_time          TEXT NOT NULL,
            duration_seconds  INTEGER NOT NULL,
            notes             TEXT,
            created_at        TEXT NOT NULL
        )
      ''');
      await db.insert('lessons', {
        'name': 'ریاضی',
        'created_at': '2026-01-01T08:00:00.000Z',
      });
      await db.insert('review_sessions', {
        'lesson_id': 1,
        'start_time': '2026-01-01T09:00:00.000Z',
        'end_time': '2026-01-01T09:30:00.000Z',
        'duration_seconds': 1800,
        'created_at': '2026-01-01T09:30:00.000Z',
      });
      await db.close();
    }

    test('adds the sync columns, backfills them, and keeps the data', () async {
      final path = filePath('legacy');
      await createLegacyDatabase(path);

      final upgraded = await AppDatabase.openWith(
        factory: databaseFactoryFfi,
        path: path,
      );
      addTearDown(upgraded.close);

      expect(
        await columnNames(upgraded.db, 'lessons'),
        containsAll(['sync_id', 'updated_at', 'deleted_at']),
      );
      expect(
        await columnNames(upgraded.db, 'review_sessions'),
        containsAll([
          'sync_id',
          'updated_at',
          'deleted_at',
          'counts_as_review',
          'quality',
          'review_round',
          'queue_review_no',
        ]),
      );
      expect(
        await indexNames(upgraded.db),
        containsAll(['idx_reviews_active_start', 'idx_lessons_active']),
      );

      final lesson = (await upgraded.db.query('lessons')).single;
      expect(lesson['name'], 'ریاضی');
      expect(lesson['sync_id'], isNotNull);
      // Backfilled from created_at, not left null - a null updated_at made the
      // remote copy win unconditionally during sync.
      expect(lesson['updated_at'], '2026-01-01T08:00:00.000Z');

      final review = (await upgraded.db.query('review_sessions')).single;
      expect(review['duration_seconds'], 1800);
      expect(review['sync_id'], isNotNull);
      expect(review['updated_at'], '2026-01-01T09:30:00.000Z');
      expect(
        review['counts_as_review'],
        0,
        reason: 'legacy sessions must not be guessed as reviews',
      );
      // v8 adds the nullable rating with no backfill: pre-v8 rows are
      // "unrated" by definition, never "bad".
      expect(review.containsKey('quality'), isTrue);
      expect(review['quality'], isNull);
      // v10 adds the queue badge counter with no backfill: a pre-v10 row
      // carries no proof that it came from the queue.
      expect(review['queue_review_no'], isNull);
    });

    test('is idempotent when the indexes already exist', () async {
      final path = filePath('legacy_indexed');
      await createLegacyDatabase(path);

      // A partially-migrated file: the unique sync indexes are present but the
      // recorded version is still 1. Non-idempotent CREATE INDEX failed here.
      final legacy = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(version: 1),
      );
      await legacy.execute('ALTER TABLE lessons ADD COLUMN sync_id TEXT');
      await legacy.execute(
        'CREATE UNIQUE INDEX idx_lessons_sync_id ON lessons(sync_id)',
      );
      await legacy.close();

      final upgraded = await AppDatabase.openWith(
        factory: databaseFactoryFfi,
        path: path,
      );
      addTearDown(upgraded.close);

      expect(await indexNames(upgraded.db), contains('idx_lessons_sync_id'));
      expect((await upgraded.db.query('lessons')).single['name'], 'ریاضی');
    });

    test('v9 backfill never renumbers existing rounds', () async {
      final path = filePath('rounds_stable');
      final upgraded = await AppDatabase.openWith(
        factory: databaseFactoryFfi,
        path: path,
      );
      final lessons = LessonRepository(upgraded.db);
      final reviews = ReviewRepository(upgraded.db);
      final lesson = await lessons.create('فیزیک', null, null);
      final lessonId = lesson.lessonId!;
      final base = DateTime.utc(2026, 1, 1, 10);
      for (var i = 0; i < 3; i++) {
        final start = base.add(Duration(days: i));
        await reviews.create(
          lessonId,
          start,
          start.add(const Duration(minutes: 10)),
          countsAsReview: true,
        );
      }
      // A gapped chain (1, 2, 5): the third link was assigned elsewhere.
      final flagged = await reviews.getFlaggedSessions();
      await reviews.update(
        flagged.last.sessionId!,
        lessonId,
        DateTime.parse(flagged.last.startTime),
        DateTime.parse(flagged.last.endTime),
        reviewRound: 5,
        setReviewRound: true,
      );
      await upgraded.close();

      // Simulate a downgrade-upgrade cycle: the old binary lowers the
      // recorded version but keeps the columns; the next upgrade must not
      // renumber the stable chain back to 1..3.
      final raw = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(version: 8),
      );
      await raw.close();
      final reopened = await AppDatabase.openWith(
        factory: databaseFactoryFfi,
        path: path,
      );
      addTearDown(reopened.close);

      final rows = await reopened.db.query(
        'review_sessions',
        columns: ['review_round'],
        orderBy: 'end_time ASC',
      );
      expect(
        rows.map((row) => row['review_round']).toList(),
        [1, 2, 5],
      );
    });
  });

  group('corruption is named, not guessed', () {
    /// Half a file keeps the header readable and loses the pages the tables
    /// point at: opening may still succeed, so only an integrity pass can
    /// catch it before the repositories start failing one query at a time.
    test('a truncated file fails with a Persian error naming the path',
        () async {
      final path = filePath('corrupt');
      final healthy = await AppDatabase.openWith(
        factory: databaseFactoryFfi,
        path: path,
      );
      final lessons = LessonRepository(healthy.db);
      final lesson = await lessons.create('زیست‌شناسی', null, null);
      final batch = healthy.db.batch();
      for (var i = 0; i < 400; i++) {
        batch.insert('review_sessions', {
          'lesson_id': lesson.lessonId,
          'start_time': '2026-01-01T09:00:00.000Z',
          'end_time': '2026-01-01T09:30:00.000Z',
          'duration_seconds': 1800,
          'created_at': '2026-01-01T09:30:00.000Z',
        });
      }
      await batch.commit(noResult: true);
      await healthy.close();

      final file = File(path);
      final half = (await file.length()) ~/ 2;
      final handle = await file.open(mode: FileMode.append);
      await handle.truncate(half);
      await handle.close();

      await expectLater(
        AppDatabase.openWith(factory: databaseFactoryFfi, path: path),
        throwsA(
          isA<RepositoryException>().having(
            (exception) => exception.message,
            'message',
            allOf(contains(path), contains('آسیب')),
          ),
        ),
      );
    });
  });

  test('a file with a damaged page opens but is refused by the health pass',
      () async {
    final path = filePath('damaged_page');
    final healthy = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: path,
    );
    final lessons = LessonRepository(healthy.db);
    final lesson = await lessons.create('شیمی', null, null);
    final batch = healthy.db.batch();
    for (var i = 0; i < 600; i++) {
      batch.insert('review_sessions', {
        'lesson_id': lesson.lessonId,
        'start_time': '2026-02-01T09:00:00.000Z',
        'end_time': '2026-02-01T09:30:00.000Z',
        'duration_seconds': 1800,
        'created_at': '2026-02-01T09:30:00.000Z',
      });
    }
    await batch.commit(noResult: true);
    await healthy.close();

    // Zero one page in the middle: the header and the schema stay readable, so
    // the open succeeds; only walking the pages catches it.
    final handle = await File(path).open(mode: FileMode.append);
    await handle.setPosition(4096 * 2);
    await handle.writeFrom(List<int>.filled(4096, 0));
    await handle.close();

    await expectLater(
      AppDatabase.openWith(factory: databaseFactoryFfi, path: path),
      throwsA(
        isA<RepositoryException>().having(
          (exception) => exception.message,
          'message',
          allOf(contains(path), contains('آسیب')),
        ),
      ),
    );
  });

  group('durability PRAGMAs', () {
    test(
      'a fresh on-disk database opens in WAL mode with a busy timeout',
      () async {
        final path = filePath('wal_mode');
        final appDatabase = await AppDatabase.openWith(
          factory: databaseFactoryFfi,
          path: path,
        );
        addTearDown(appDatabase.close);

        final journalMode = await appDatabase.db.rawQuery(
          'PRAGMA journal_mode',
        );
        expect(
          (journalMode.single.values.first as String).toLowerCase(),
          'wal',
        );

        final busyTimeout = await appDatabase.db.rawQuery(
          'PRAGMA busy_timeout',
        );
        expect(busyTimeout.single.values.first, greaterThan(0));
      },
    );

    test(
        'opening still succeeds when the backend cannot honor WAL '
        '(e.g. an in-memory database)', () async {
      // _onConfigure wraps the durability PRAGMAs in try/catch specifically so
      // that a backend which cannot honor them - like sqflite_common_ffi's
      // in-memory mode, used throughout the rest of this test suite - fails
      // to tune them without failing to open the database at all.
      final appDatabase = await AppDatabase.openWith(
        factory: databaseFactoryFfi,
        path: inMemoryDatabasePath,
      );
      addTearDown(appDatabase.close);

      expect(await appDatabase.db.query('lessons'), isEmpty);
    });
  });
}
