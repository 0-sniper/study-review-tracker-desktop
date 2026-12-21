/// Database bootstrap: picks the right sqflite factory for the current
/// platform, opens (or creates) the database file in the app's data
/// directory, and creates the schema on first run.
library;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sqflite/sqflite.dart';

import '../../core/config/app_config.dart';
import '../../core/logging/app_logger.dart';
import '../utils/sync_utils.dart';
import './app_directory.dart';
import './database_factory.dart';
import './exceptions.dart';
import './pre_migration_backup.dart';

class AppDatabase {
  AppDatabase._(this.db);

  /// Marks that the one-time sync-metadata backfill has already run.
  static const String _backfillMarkerKey = 'sync_backfill_completed_at';

  final Database db;

  static Future<AppDatabase> open() async {
    final factory = getDatabaseFactory();
    final dbPath = await getAppDatabasePath(AppConfig.dbFileName);
    return openAt(factory: factory, path: dbPath);
  }

  /// The production open, in the order that protects the user: if the file on
  /// disk is older than [AppConfig.dbVersion], copy it aside first, then run the
  /// upgrade. Visible so a test can drive that whole sequence against a temp
  /// file - `open()` resolves the real application-support path, which a test
  /// must never touch.
  @visibleForTesting
  static Future<AppDatabase> openAt({
    required DatabaseFactory factory,
    required String path,
  }) async {
    await PreMigrationBackup.copyIfUpgradePending(
      factory: factory,
      path: path,
      targetVersion: AppConfig.dbVersion,
    );
    return openWith(factory: factory, path: path);
  }

  /// Opens a database at an explicit path with an explicit factory. Lets tests
  /// exercise the schema, migrations, and backfill against an in-memory
  /// database without touching the real application support directory.
  @visibleForTesting
  static Future<AppDatabase> openWith({
    required DatabaseFactory factory,
    required String path,
    int version = AppConfig.dbVersion,
  }) async {
    Database? db;
    try {
      db = await factory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: version,
          onConfigure: _onConfigure,
          onCreate: _onCreate,
          onUpgrade: _onUpgrade,
          onDowngrade: _onDowngrade,
        ),
      );
      await _assertHealthy(db, path);
      await _backfillSyncMetadata(db);
      return AppDatabase._(db);
    } on RepositoryException {
      await _closeAfterFailedOpen(db);
      rethrow;
    } catch (e) {
      await _closeAfterFailedOpen(db);
      // A corrupt file used to reach the user as "باز کردن پایگاه داده انجام
      // نشد" followed by a raw sqflite dump: no path, no next step, and no
      // hint that the data is still on disk. Name the file and the recovery.
      if (_looksLikeCorruption(e)) {
        throw RepositoryException(_corruptDatabaseMessage(path));
      }
      throw RepositoryException('باز کردن پایگاه داده انجام نشد ($path): $e');
    }
  }

  /// Releases the handle an abandoned open is still holding.
  ///
  /// The health gate and the backfill run *after* the file is open, so refusing
  /// the open used to leave the database - and its `-wal`/`-shm` sidecars -
  /// open for the rest of the process. On Windows that locks the file, which
  /// defeats the recovery the error message itself recommends: the user is told
  /// to move the damaged database aside, and the leaked handle is exactly what
  /// makes that impossible.
  static Future<void> _closeAfterFailedOpen(Database? db) async {
    if (db == null) return;
    try {
      await db.close();
    } catch (error) {
      // A handle that will not close has nothing left to release; the startup
      // failure the caller is about to see is the error worth reporting.
      AppLogger.instance.warning(
        'Closing a database after a failed open failed',
        error: error,
      );
    }
  }

  /// `quick_check` walks every page but skips the much slower index/row
  /// consistency pass, which is the right trade for a startup gate. Opening a
  /// truncated file can succeed (the header is intact and sqflite reads lazily),
  /// so without this the repositories would fail one query at a time with
  /// opaque `database disk image is malformed` errors and a half-drawn screen.
  static Future<void> _assertHealthy(Database db, String path) async {
    final rows = await db.rawQuery('PRAGMA quick_check');
    final verdict = rows.isEmpty ? 'unknown' : '${rows.first.values.first}';
    if (verdict.toLowerCase() == 'ok') return;
    throw RepositoryException(
      '${_corruptDatabaseMessage(path)}\n\n'
      'نتیجهٔ بررسی سلامت: $verdict',
    );
  }

  /// SQLite's corruption codes, as they surface through sqflite's text.
  static bool _looksLikeCorruption(Object error) {
    final text = error.toString().toLowerCase();
    return text.contains('malformed') ||
        text.contains('not a database') ||
        text.contains('corrupt') ||
        text.contains('code 11');
  }

  static String _corruptDatabaseMessage(String path) =>
      'فایل پایگاه دادهٔ برنامه آسیب دیده است.\n\n'
      'مسیر: $path\n\n'
      'داده‌ها را پاک نکنید: از همین فایل یک کپی نگه دارید و اگر پشتیبان '
      '(JSON) دارید، فایل آسیب‌دیده را جابه‌جا کنید، برنامه را دوباره باز '
      'کنید تا پایگاه دادهٔ تازه ساخته شود، سپس پشتیبان را بازیابی کنید.';

  Future<void> close() => db.close();

  static Future<void> _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
    // WAL survives a hard kill mid-write far better than the default rollback
    // journal and lets the statistics reads run while a session is being
    // written. `busy_timeout` stops a transient lock (an antivirus scan, a
    // backup tool) from surfacing as a startup failure.
    // These PRAGMAs return a row, so they go through rawQuery rather than
    // execute. An in-memory database (the one the tests use) reports
    // `journal_mode = memory` and simply ignores the request, which is fine.
    try {
      await db.rawQuery('PRAGMA journal_mode = WAL');
      await db.rawQuery('PRAGMA busy_timeout = 5000');
      await db.execute('PRAGMA synchronous = NORMAL');
    } catch (_) {
      // Durability tuning is best-effort: a backend that rejects it must not
      // stop the database from opening.
    }
  }

  /// Running an older build against a newer file would otherwise throw and
  /// leave the app permanently unable to start. The schema is additive, so an
  /// older version can read a newer file; only the recorded version is lowered.
  static Future<void> _onDowngrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    await _createSyncTables(db);
    await _createRecommendationEvents(db);
    await _createIndexes(db);
  }

  static Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE lessons (
          lesson_id     INTEGER PRIMARY KEY AUTOINCREMENT,
          sync_id       TEXT,
          name          TEXT NOT NULL COLLATE NOCASE UNIQUE,
          category      TEXT,
          description   TEXT,
          created_at    TEXT NOT NULL,
          updated_at    TEXT,
          deleted_at    TEXT,
          is_archived   INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE review_sessions (
          session_id        INTEGER PRIMARY KEY AUTOINCREMENT,
          sync_id           TEXT,
          lesson_id         INTEGER NOT NULL REFERENCES lessons(lesson_id) ON DELETE CASCADE,
          start_time        TEXT NOT NULL,
          end_time          TEXT NOT NULL,
          duration_seconds  INTEGER NOT NULL,
          counts_as_review  INTEGER NOT NULL DEFAULT 0,
          quality           INTEGER,
          review_round      INTEGER,
          queue_review_no   INTEGER,
          source            TEXT,
          notes             TEXT,
          created_at        TEXT NOT NULL,
          updated_at        TEXT,
          deleted_at        TEXT
      )
    ''');
    await _createSyncTables(db);
    await _createRecommendationEvents(db);
    await _createIndexes(db);
  }

  /// `IF NOT EXISTS` throughout so the same helper is safe from onCreate,
  /// onUpgrade, and onDowngrade - a partially-migrated file would otherwise
  /// fail the whole migration on an already-present index.
  static Future<void> _createIndexes(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_review_lesson_id ON review_sessions(lesson_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_review_start_time ON review_sessions(start_time)',
    );
    await db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_lessons_sync_id ON lessons(sync_id)',
    );
    await db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_reviews_sync_id ON review_sessions(sync_id)',
    );
    // Every read path filters on deleted_at, and the statistics aggregates add
    // counts_as_review + a start_time range on top of it.
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_reviews_active_start ON review_sessions(deleted_at, counts_as_review, start_time)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_reviews_lesson_start ON review_sessions(lesson_id, start_time)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_lessons_active ON lessons(deleted_at, is_archived)',
    );
  }

  static Future<void> _onUpgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      await _addColumnIfMissing(db, 'lessons', 'sync_id', 'TEXT');
      await _addColumnIfMissing(db, 'lessons', 'updated_at', 'TEXT');
      await _addColumnIfMissing(db, 'lessons', 'deleted_at', 'TEXT');
      await _addColumnIfMissing(db, 'review_sessions', 'sync_id', 'TEXT');
      await _addColumnIfMissing(db, 'review_sessions', 'updated_at', 'TEXT');
      await _addColumnIfMissing(db, 'review_sessions', 'deleted_at', 'TEXT');
      await _createSyncTables(db);
    }
    if (oldVersion < 3) {
      await _addColumnIfMissing(
        db,
        'review_sessions',
        'counts_as_review',
        'INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (oldVersion < 5) {
      // Version 5 introduced the explicit review flag. This branch originally
      // reset every existing session to 0, which made all prior reviews vanish
      // from the review queue even though the rows remained in history.
      await db.update(
        'review_sessions',
        {
          'counts_as_review': 0,
        },
        where: 'deleted_at IS NULL',
      );
    }
    if (oldVersion < 7) {
      // There is no reliable way to infer whether a legacy study session was
      // intended as a review. Keep every historical row in history, but make
      // the review queue opt-in: only a new session explicitly marked by the
      // user can enter it.
      await db.update(
        'review_sessions',
        {
          'counts_as_review': 0,
        },
        where: 'deleted_at IS NULL',
      );
    }
    if (oldVersion < 8) {
      // v8 introduces the optional post-session self-rating (0 = forgot,
      // 1 = normal, 2 = easy) that the adaptive review plan reads. Nullable,
      // no backfill: every pre-v8 row is "unrated" by definition, and the
      // model treats null as "no signal" rather than "bad".
      //
      // Runs BEFORE v9 on purpose: both branches only ever add their own
      // column, so a v7 file ends up with both regardless of order - but
      // keeping version order makes the chain auditable.
      await _addColumnIfMissing(
        db,
        'review_sessions',
        'quality',
        'INTEGER',
      );
    }
    if (oldVersion < 9) {
      // v9 introduces the explicit review round: each flagged session knows
      // its own chain link, so completing round k always schedules round
      // k+1 from the configured intervals instead of jumping positionally.
      // Backfills ONLY rows that still lack a round, ordered by end time
      // (1..n); rows that already carry one (a re-run after an interrupted
      // upgrade, or a downgrade-upgrade cycle) keep it, so stable chains are
      // never renumbered. Unflagged rows stay NULL - outside the chain.
      await _addColumnIfMissing(
        db,
        'review_sessions',
        'review_round',
        'INTEGER',
      );
      final lessons = await db.query(
        'lessons',
        columns: ['lesson_id'],
        where: 'deleted_at IS NULL',
      );
      for (final lesson in lessons) {
        final lessonId = lesson['lesson_id'] as int?;
        if (lessonId == null) continue;
        final maxRows = await db.rawQuery(
          '''
          SELECT MAX(review_round) AS max_round FROM review_sessions
           WHERE lesson_id = ? AND deleted_at IS NULL
             AND counts_as_review = 1
          ''',
          [lessonId],
        );
        var round = (maxRows.first['max_round'] as int?) ?? 0;
        final unnumbered = await db.query(
          'review_sessions',
          columns: ['session_id'],
          where: 'lesson_id = ? AND deleted_at IS NULL '
              'AND counts_as_review = 1 AND review_round IS NULL',
          whereArgs: [lessonId],
          orderBy: 'end_time ASC, session_id ASC',
        );
        for (final row in unnumbered) {
          round += 1;
          await db.update(
            'review_sessions',
            {'review_round': round},
            where: 'session_id = ? AND review_round IS NULL',
            whereArgs: [row['session_id']],
          );
        }
      }
    }
    if (oldVersion < 10) {
      // v10 answers "was this row a queue review?" separately from
      // review_round, which the recorder also assigns to a flagged session.
      // queue_review_no is the 1-based count of a session's own queue chain:
      // each completion continues its source's number. Only the queue writes
      // it, so history can badge a real review and stay silent on a reading
      // merely ticked into the queue. Pre-v10 rows have no proof and stay
      // null.
      //
      // No backfill on purpose: a pre-v10 row carries no proof of where it was
      // recorded, and guessing is the bug this column exists to fix.
      await _addColumnIfMissing(
        db,
        'review_sessions',
        'queue_review_no',
        'INTEGER',
      );
    }
    if (oldVersion < 11) {
      // v11 records two things the app could not answer before.
      //
      // `source` is provenance: a timed sitting versus a queue check-off
      // settled with the synthetic quick-review credit. No backfill on
      // purpose - a pre-v11 row cannot prove which it was, and guessing is
      // the bug a provenance column exists to prevent. Every replay already
      // ignores check-offs (they carry no grade), so this changes no model.
      await _addColumnIfMissing(db, 'review_sessions', 'source', 'TEXT');
      // The recommendation-event log. Local only: it never joins the sync
      // payload and never leaves the device. Kept free of free text (no
      // lesson name, no note) so a stored row cannot become a leak.
      await _createRecommendationEvents(db);
    }
    // Version 4 adds no columns, only the composite indexes below.
    await _createIndexes(db);
  }

  /// SQLite has no `ADD COLUMN IF NOT EXISTS`. A file whose columns were added
  /// by an interrupted migration but whose user_version was never bumped would
  /// otherwise fail the whole upgrade on every subsequent launch.
  static Future<void> _addColumnIfMissing(
    Database db,
    String table,
    String column,
    String type,
  ) async {
    final columns = await db.rawQuery('PRAGMA table_info($table)');
    final exists = columns.any((row) => row['name'] == column);
    if (exists) return;
    await db.execute('ALTER TABLE $table ADD COLUMN $column $type');
  }

  /// The local recommendation log: which suggestion was shown, at which rank,
  /// with which reason, and what the learner did with it (shown / started /
  /// completed / dismissed).
  ///
  /// Deliberately narrow. It holds no lesson name, no note and no free text -
  /// only ids, numbers and the algorithm's own reason code - so the table can
  /// answer "did the suggestion work?" without ever storing what the learner
  /// studied. `IF NOT EXISTS` keeps it safe from onCreate, onUpgrade and
  /// onDowngrade alike.
  static Future<void> _createRecommendationEvents(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS recommendation_events (
          event_id          INTEGER PRIMARY KEY AUTOINCREMENT,
          occurred_at       TEXT NOT NULL,
          kind              TEXT NOT NULL,
          lesson_id         INTEGER,
          rank              INTEGER,
          reason            TEXT,
          persona           TEXT,
          algorithm_version TEXT,
          created_at        TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_recommendation_events_time '
      'ON recommendation_events(occurred_at)',
    );
  }

  static Future<void> _createSyncTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_meta (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_backups (
          backup_id TEXT PRIMARY KEY,
          created_at TEXT NOT NULL,
          state TEXT NOT NULL,
          summary TEXT NOT NULL,
          payload TEXT NOT NULL
      )
    ''');
  }

  /// Fills in sync_id/updated_at for rows written before the sync columns
  /// existed, and mints the per-device id.
  ///
  /// This used to scan both tables on every launch and issue one UPDATE per
  /// row, so startup cost grew with history forever. Now it runs inside a
  /// single transaction, only touches rows that actually need it, and records a
  /// marker so subsequent launches skip the scan entirely.
  static Future<void> _backfillSyncMetadata(Database db) async {
    final now = DateTime.now().toUtc().toIso8601String();

    await db.transaction((txn) async {
      final device = await txn.query(
        'sync_meta',
        where: 'key = ?',
        whereArgs: ['device_id'],
        limit: 1,
      );
      if (device.isEmpty) {
        await txn.insert('sync_meta', {
          'key': 'device_id',
          'value': newSyncId(),
        });
      }

      final marker = await txn.query(
        'sync_meta',
        where: 'key = ?',
        whereArgs: [_backfillMarkerKey],
        limit: 1,
      );
      if (marker.isNotEmpty) return;

      for (final table in const ['lessons', 'review_sessions']) {
        final idColumn = table == 'lessons' ? 'lesson_id' : 'session_id';
        final rows = await txn.query(
          table,
          columns: [idColumn, 'sync_id', 'created_at', 'updated_at'],
          where: 'sync_id IS NULL OR updated_at IS NULL',
        );
        for (final row in rows) {
          await txn.update(
            table,
            {
              if (row['sync_id'] == null) 'sync_id': newSyncId(),
              if (row['updated_at'] == null)
                'updated_at': row['created_at'] ?? now,
            },
            where: '$idColumn = ?',
            whereArgs: [row[idColumn]],
          );
        }
      }

      await txn.insert('sync_meta', {'key': _backfillMarkerKey, 'value': now});
    });
  }
}
