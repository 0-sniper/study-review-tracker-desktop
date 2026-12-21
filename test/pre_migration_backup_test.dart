import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/core/config/app_config.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/shared/data/pre_migration_backup.dart';

/// A migration is the one moment the app rewrites the user's only copy of
/// their data. The pre-upgrade snapshot is the net under it.
void main() {
  sqfliteFfiInit();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('srt_premig');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  String filePath(String name) => p.join(tempDir.path, '$name.db');

  /// Builds a file recorded as [version] with one lesson and one review.
  Future<String> olderFile({int? version}) async {
    final path = filePath('older');
    final database = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: path,
      version: version ?? AppConfig.dbVersion - 1,
    );
    final lesson = await LessonRepository(database.db).create(
      'حساب دیفرانسیل',
      'ریاضی',
      null,
    );
    await database.db.insert('review_sessions', {
      'sync_id': 'review-1',
      'lesson_id': lesson.lessonId,
      'start_time': '2026-03-01T08:00:00.000Z',
      'end_time': '2026-03-01T08:30:00.000Z',
      'duration_seconds': 1800,
      'created_at': '2026-03-01T08:30:00.000Z',
      'updated_at': '2026-03-01T08:30:00.000Z',
    });
    await database.close();
    return path;
  }

  test('a pending upgrade copies the file before the schema is rewritten',
      () async {
    final path = await olderFile();
    final copy = await PreMigrationBackup.copyIfUpgradePending(
      factory: databaseFactoryFfi,
      path: path,
      targetVersion: AppConfig.dbVersion,
    );

    expect(copy, isNotNull);
    expect(File(copy!).existsSync(), isTrue);
    // The name carries the version found on disk, not the target: derive it
    // from the config so a schema bump renames the snapshot instead of
    // silently disagreeing with this expectation.
    expect(
      p.basename(copy),
      'older.db.pre-v${AppConfig.dbVersion - 1}.bak',
    );

    // The copy is a real snapshot of the old shape, not an empty file: it
    // still records the old version and still holds the rows.
    final snapshot = await databaseFactoryFfi.openDatabase(
      copy,
      options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
    );
    addTearDown(snapshot.close);
    expect(await snapshot.getVersion(), AppConfig.dbVersion - 1);
    expect((await snapshot.query('lessons')).single['name'], 'حساب دیفرانسیل');
    expect(await snapshot.query('review_sessions'), hasLength(1));
  });

  test('a file already at the target version is not copied', () async {
    final path = await olderFile(version: AppConfig.dbVersion);
    final copy = await PreMigrationBackup.copyIfUpgradePending(
      factory: databaseFactoryFfi,
      path: path,
      targetVersion: AppConfig.dbVersion,
    );
    expect(copy, isNull);
    expect(
      Directory(tempDir.path)
          .listSync()
          .where((entry) => entry.path.contains('.pre-v')),
      isEmpty,
    );
  });

  test('a missing file is not a pending upgrade', () async {
    final copy = await PreMigrationBackup.copyIfUpgradePending(
      factory: databaseFactoryFfi,
      path: p.join(tempDir.path, 'absent.db'),
      targetVersion: AppConfig.dbVersion,
    );
    expect(copy, isNull);
  });

  test('a retried upgrade overwrites its one copy instead of piling up',
      () async {
    final path = await olderFile();
    for (var attempt = 0; attempt < 3; attempt++) {
      final copy = await PreMigrationBackup.copyIfUpgradePending(
        factory: databaseFactoryFfi,
        path: path,
        targetVersion: AppConfig.dbVersion,
      );
      expect(copy, isNotNull);
    }
    final copies = Directory(tempDir.path)
        .listSync()
        .where((entry) => entry.path.contains('.pre-v'))
        .toList();
    expect(copies, hasLength(1));
  });

  test('the production open copies first, then upgrades, and keeps the data',
      () async {
    final path = await olderFile();

    final upgraded = await AppDatabase.openAt(
      factory: databaseFactoryFfi,
      path: path,
    );
    addTearDown(upgraded.close);

    expect(await upgraded.db.getVersion(), AppConfig.dbVersion);
    final lessons = await upgraded.db.query('lessons');
    expect(lessons.single['name'], 'حساب دیفرانسیل');
    expect(await upgraded.db.query('review_sessions'), hasLength(1));

    final copy = File(
      PreMigrationBackup.copyPathFor(path, AppConfig.dbVersion - 1),
    );
    expect(copy.existsSync(), isTrue, reason: 'the upgrade was not silent');
    final snapshot = await databaseFactoryFfi.openDatabase(
      copy.path,
      options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
    );
    addTearDown(snapshot.close);
    expect(await snapshot.getVersion(), AppConfig.dbVersion - 1);
  });
}
