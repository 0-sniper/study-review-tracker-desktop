/// Database bootstrap: picks the right sqflite factory for the current
/// platform, opens (or creates) the database file in the app's data
/// directory, and creates the schema on first run.
///
/// Desktop platforms (Windows/Linux/macOS) don't have a native sqflite
/// plugin, so they go through sqflite_common_ffi, which talks to SQLite via
/// dart:ffi. Mobile keeps using the default plugin-based factory. This
/// mirrors the pattern in Flutter's own app-architecture SQL cookbook.
library;

import 'package:sqflite/sqflite.dart';

import '../config/app_config.dart';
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
        ),
      );

      return AppDatabase._(db);
    } catch (e) {
      throw RepositoryException('Could not open the database: $e');
    }
  }

  Future<void> close() => db.close();

  static Future<void> _onConfigure(Database db) async {
    // Off by default in SQLite; must be set per-connection.
    await db.execute('PRAGMA foreign_keys = ON');
  }

  static Future<void> _onCreate(Database db, int version) async {
    // sqflite's execute() runs exactly one statement per call, so the
    // schema is split into separate calls rather than one script.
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

    await db.execute(
      'CREATE INDEX idx_review_lesson_id ON review_sessions(lesson_id)',
    );
    await db.execute(
      'CREATE INDEX idx_review_start_time ON review_sessions(start_time)',
    );
  }
}