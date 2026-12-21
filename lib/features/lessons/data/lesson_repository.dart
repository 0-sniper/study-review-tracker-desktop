import 'package:sqflite/sqflite.dart';

import '../../../core/text/fa_search.dart';
import '../../../shared/models/lesson.dart';
import '../../../shared/utils/sync_utils.dart';
import '../../../shared/data/exceptions.dart';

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
      throw const ValidationException('نام درس را وارد کنید.');
    }
    if (trimmed.length > 200) {
      throw const ValidationException('نام درس نباید بیشتر از ۲۰۰ نویسه باشد.');
    }
    await _refuseLookAlike(trimmed);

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
        throw ValidationException('درسی با نام «$trimmed» از قبل وجود دارد.');
      }
      throw RepositoryException('ساخت درس ناموفق بود: $e');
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
      throw const ValidationException('نام درس را وارد کنید.');
    }
    if (trimmed.length > 200) {
      throw const ValidationException('نام درس نباید بیشتر از ۲۰۰ نویسه باشد.');
    }
    await _refuseLookAlike(trimmed, exceptLessonId: lessonId);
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
        throw const ValidationException('درس موردنظر پیدا نشد.');
      }
    } on DatabaseException catch (e) {
      if (e.isUniqueConstraintError()) {
        throw ValidationException('درسی با نام «$trimmed» از قبل وجود دارد.');
      }
      throw RepositoryException('به‌روزرسانی درس ناموفق بود: $e');
    }
  }

  /// Refuses a title that another live lesson already reads as, using the same
  /// folding the history search applies (`fa_search.dart`).
  ///
  /// `lessons.name` is `UNIQUE COLLATE NOCASE`, and NOCASE folds the 26 ASCII
  /// letters and nothing else: «ریاضی» typed with an Arabic yeh, a keheh
  /// spelled with an Arabic kaf, or a half-space instead of a join is a
  /// different string to the index, so the editor could store a second lesson
  /// that reads exactly like the first - two histories, two queue entries and
  /// two rows in every statistic for one subject. An exact duplicate is left
  /// to the index so its own message keeps naming the title the user typed.
  Future<void> _refuseLookAlike(String name, {int? exceptLessonId}) async {
    final rows = await db.rawQuery(
      'SELECT name FROM lessons '
      'WHERE deleted_at IS NULL '
      'AND lower(${faSearchSql('lessons.name')}) = lower(?)'
      '${exceptLessonId == null ? '' : ' AND lesson_id != ?'}',
      [normalizeFaSearch(name), if (exceptLessonId != null) exceptLessonId],
    );
    for (final row in rows) {
      final stored = row['name'] as String? ?? '';
      if (stored == name) continue;
      throw ValidationException(
        'درسی با نام مشابه «$stored» از قبل وجود دارد؛ همان درس را انتخاب کنید.',
      );
    }
  }

  Future<Lesson?> getById(int lessonId) async {
    final rows = await db.query(
      'lessons',
      where: 'lesson_id = ?',
      whereArgs: [lessonId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Lesson.fromMap(rows.first);
  }

  /// Lessons for a listing. Archived rows are hidden from the active lists
  /// but keep their history, so the JSON backup asks for them with
  /// [includeArchived]; tombstones stay out unless [includeDeleted] is set.
  Future<List<Lesson>> getAll({
    bool includeArchived = false,
    bool includeDeleted = false,
  }) async {
    final filters = <String>[
      if (!includeArchived) 'is_archived = 0',
      if (!includeDeleted) 'deleted_at IS NULL',
    ];
    final rows = await db.query(
      'lessons',
      where: filters.isEmpty ? null : filters.join(' AND '),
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
      throw const ValidationException('درس موردنظر پیدا نشد.');
    }
  }

  /// A soft delete keeps a tombstone so another device can synchronize it.
  ///
  /// Only the lesson row is tombstoned - its sessions stay untouched. Every
  /// read path joins lessons with `deleted_at IS NULL` (see
  /// [ReviewRepository]'s `_activeSessions`), so the sessions vanish from
  /// history, statistics, and the queue together with their lesson, and sync
  /// carries the same lesson tombstone to other devices where the same join
  /// hides them. Deleting the sessions too would destroy restorable history
  /// for no visible difference.
  Future<void> delete(int lessonId) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final count = await db.update(
      'lessons',
      {'deleted_at': now, 'updated_at': now, 'is_archived': 1},
      where: 'lesson_id = ?',
      whereArgs: [lessonId],
    );
    if (count == 0) {
      throw const ValidationException('درس موردنظر پیدا نشد.');
    }
  }
}
