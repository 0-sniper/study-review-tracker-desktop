/// Database bootstrap: picks the right sqflite factory for the current
/// platform, opens (or creates) the database file in the app's data
/// directory, and creates the schema on first run.
library;

import 'package:sqflite/sqflite.dart';

import '../config/app_config.dart';
import '../utils/sync_utils.dart';
import 'app_directory.dart';
import 'database_factory.dart';
import 'exceptions.dart';

class AppDatabase {
  AppDatabase._(this.db);

  final Database db;

  static Future<AppDatabase> open() async {
    try {
      final factory = getDatabaseFactory();
      final dbPath = await getAppDatabasePath(AppConfig.dbFileName);
      final db = await factory.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: AppConfig.dbVersion,
          onConfigure: _onConfigure,
          onCreate: _onCreate,
          onUpgrade: _onUpgrade,
        ),
      );
      await _backfillSyncMetadata(db);
      return AppDatabase._(db);
    } catch (e) {
      throw RepositoryException('Could not open the database: $e');
    }
  }

  Future<void> close() => db.close();

  static Future<void> _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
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
          notes             TEXT,
          created_at        TEXT NOT NULL,
          updated_at        TEXT,
          deleted_at        TEXT
      )
    ''');
    await _createSyncTables(db);
    await db.execute(
        'CREATE INDEX idx_review_lesson_id ON review_sessions(lesson_id)');
    await db.execute(
        'CREATE INDEX idx_review_start_time ON review_sessions(start_time)');
    await db
        .execute('CREATE UNIQUE INDEX idx_lessons_sync_id ON lessons(sync_id)');
    await db.execute(
        'CREATE UNIQUE INDEX idx_reviews_sync_id ON review_sessions(sync_id)');
  }

  static Future<void> _onUpgrade(
      Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute('ALTER TABLE lessons ADD COLUMN sync_id TEXT');
      await db.execute('ALTER TABLE lessons ADD COLUMN updated_at TEXT');
      await db.execute('ALTER TABLE lessons ADD COLUMN deleted_at TEXT');
      await db.execute('ALTER TABLE review_sessions ADD COLUMN sync_id TEXT');
      await db
          .execute('ALTER TABLE review_sessions ADD COLUMN updated_at TEXT');
      await db
          .execute('ALTER TABLE review_sessions ADD COLUMN deleted_at TEXT');
      await _createSyncTables(db);
      await db.execute(
          'CREATE UNIQUE INDEX idx_lessons_sync_id ON lessons(sync_id)');
      await db.execute(
          'CREATE UNIQUE INDEX idx_reviews_sync_id ON review_sessions(sync_id)');
    }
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

  static Future<void> _backfillSyncMetadata(Database db) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final lessons = await db.query(
      'lessons',
      columns: ['lesson_id', 'sync_id', 'created_at', 'updated_at'],
    );
    for (final lesson in lessons) {
      if (lesson['sync_id'] == null || lesson['updated_at'] == null) {
        await db.update(
          'lessons',
          {
            if (lesson['sync_id'] == null) 'sync_id': newSyncId(),
            if (lesson['updated_at'] == null)
              'updated_at': lesson['created_at'] ?? now,
          },
          where: 'lesson_id = ?',
          whereArgs: [lesson['lesson_id']],
        );
      }
    }

    final reviews = await db.query(
      'review_sessions',
      columns: ['session_id', 'sync_id', 'created_at', 'updated_at'],
    );
    for (final review in reviews) {
      if (review['sync_id'] == null || review['updated_at'] == null) {
        await db.update(
          'review_sessions',
          {
            if (review['sync_id'] == null) 'sync_id': newSyncId(),
            if (review['updated_at'] == null)
              'updated_at': review['created_at'] ?? now,
          },
          where: 'session_id = ?',
          whereArgs: [review['session_id']],
        );
      }
    }

    final device = await db.query(
      'sync_meta',
      where: 'key = ?',
      whereArgs: ['device_id'],
      limit: 1,
    );
    if (device.isEmpty) {
      await db.insert('sync_meta', {'key': 'device_id', 'value': newSyncId()});
    }
  }
}
