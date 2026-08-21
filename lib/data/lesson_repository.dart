import 'package:sqflite/sqflite.dart';

import '../models/lesson.dart';
import '../utils/sync_utils.dart';
import 'exceptions.dart';

class LessonRepository {
  LessonRepository(this.db);

  final Database db;

  Future<Lesson> create(
    String name,
    String? category,
    String? description,
  ) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw const ValidationException('Please enter a lesson name.');
    }
    if (trimmed.length > 200) {
      throw const ValidationException(
          'Lesson name is too long (200 characters max).');
    }

    final now = DateTime.now().toUtc().toIso8601String();
    final syncId = newSyncId();
    try {
      final id = await db.insert('lessons', {
        'sync_id': syncId,
        'name': trimmed,
        'category': category,
        'description': description,
        'created_at': now,
        'updated_at': now,
        'is_archived': 0,
      });
      return Lesson(
        lessonId: id,
        syncId: syncId,
        name: trimmed,
        category: category,
        description: description,
        createdAt: now,
        updatedAt: now,
      );
    } on DatabaseException catch (e) {
      if (e.isUniqueConstraintError()) {
        throw ValidationException('A lesson named "$trimmed" already exists.');
      }
      throw RepositoryException('Could not create lesson: $e');
    }
  }

  Future<void> update(
    int lessonId,
    String name,
    String? category,
    String? description,
  ) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw const ValidationException('Please enter a lesson name.');
    }
    try {
      final count = await db.update(
        'lessons',
        {
          'name': trimmed,
          'category': category,
          'description': description,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'lesson_id = ?',
        whereArgs: [lessonId],
      );
      if (count == 0) {
        throw ValidationException('Lesson with id $lessonId was not found.');
      }
    } on DatabaseException catch (e) {
      if (e.isUniqueConstraintError()) {
        throw ValidationException('A lesson named "$trimmed" already exists.');
      }
      throw RepositoryException('Could not update lesson: $e');
    }
  }

  Future<Lesson?> getById(int lessonId) async {
    final rows = await db.query('lessons',
        where: 'lesson_id = ?', whereArgs: [lessonId], limit: 1);
    if (rows.isEmpty) return null;
    return Lesson.fromMap(rows.first);
  }

  Future<List<Lesson>> getAll({bool includeArchived = false}) async {
    final rows = await db.query(
      'lessons',
      where: includeArchived ? null : 'is_archived = 0 AND deleted_at IS NULL',
      orderBy: 'name COLLATE NOCASE ASC',
    );
    return rows.map(Lesson.fromMap).toList();
  }

  Future<void> setArchived(int lessonId, bool archived) async {
    final count = await db.update(
      'lessons',
      {
        'is_archived': archived ? 1 : 0,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      where: 'lesson_id = ?',
      whereArgs: [lessonId],
    );
    if (count == 0) {
      throw ValidationException('Lesson with id $lessonId was not found.');
    }
  }

  /// A soft delete keeps a tombstone so another device can synchronize it.
  Future<void> delete(int lessonId) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final count = await db.update(
      'lessons',
      {'deleted_at': now, 'updated_at': now, 'is_archived': 1},
      where: 'lesson_id = ?',
      whereArgs: [lessonId],
    );
    if (count == 0) {
      throw ValidationException('Lesson with id $lessonId was not found.');
    }
  }
}
