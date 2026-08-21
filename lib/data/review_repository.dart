import 'package:sqflite/sqflite.dart';

import '../config/app_config.dart';
import '../models/review_session.dart';
import '../models/statistics.dart';
import '../utils/sync_utils.dart';
import 'exceptions.dart';

class ReviewRepository {
  ReviewRepository(this.db);

  final Database db;

  Future<ReviewSession> create(
    int lessonId,
    DateTime startTime,
    DateTime endTime, {
    Duration? activeDuration,
    String? notes,
  }) async {
    if (!endTime.isAfter(startTime)) {
      throw const ValidationException('End time must be after start time.');
    }
    final duration =
        activeDuration?.inSeconds ?? endTime.difference(startTime).inSeconds;
    if (duration < AppConfig.minSessionSeconds) {
      throw ValidationException(
          'A review session must last at least ${AppConfig.minSessionSeconds} seconds.');
    }

    final now = DateTime.now().toUtc().toIso8601String();
    final syncId = newSyncId();
    try {
      final id = await db.insert('review_sessions', {
        'sync_id': syncId,
        'lesson_id': lessonId,
        'start_time': startTime.toUtc().toIso8601String(),
        'end_time': endTime.toUtc().toIso8601String(),
        'duration_seconds': duration,
        'notes': notes,
        'created_at': now,
        'updated_at': now,
      });
      return ReviewSession(
        sessionId: id,
        syncId: syncId,
        lessonId: lessonId,
        startTime: startTime.toUtc().toIso8601String(),
        endTime: endTime.toUtc().toIso8601String(),
        durationSeconds: duration,
        notes: notes,
        createdAt: now,
        updatedAt: now,
      );
    } on DatabaseException catch (e) {
      throw RepositoryException('Could not save review session: $e');
    }
  }

  Future<void> update(
    int sessionId,
    int lessonId,
    DateTime startTime,
    DateTime endTime, {
    String? notes,
  }) async {
    if (!endTime.isAfter(startTime)) {
      throw const ValidationException('End time must be after start time.');
    }
    final duration = endTime.difference(startTime).inSeconds;
    if (duration < AppConfig.minSessionSeconds) {
      throw ValidationException(
          'A review session must last at least ${AppConfig.minSessionSeconds} seconds.');
    }
    try {
      final count = await db.update(
        'review_sessions',
        {
          'lesson_id': lessonId,
          'start_time': startTime.toUtc().toIso8601String(),
          'end_time': endTime.toUtc().toIso8601String(),
          'duration_seconds': duration,
          'notes': notes,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      if (count == 0) {
        throw ValidationException('Review session was not found.');
      }
    } on DatabaseException catch (e) {
      throw RepositoryException('Could not update review session: $e');
    }
  }

  /// A soft delete preserves a synchronizable tombstone.
  Future<void> delete(int sessionId) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final count = await db.update(
      'review_sessions',
      {'deleted_at': now, 'updated_at': now},
      where: 'session_id = ?',
      whereArgs: [sessionId],
    );
    if (count == 0) {
      throw ValidationException(
          'Review session with id $sessionId was not found.');
    }
  }

  Future<List<ReviewSession>> getAll({int? lessonId, int? limit}) async {
    final args = <Object?>[];
    final buffer = StringBuffer('''
      SELECT r.*, l.name AS lesson_name
      FROM review_sessions r
      JOIN lessons l ON l.lesson_id = r.lesson_id
      WHERE r.deleted_at IS NULL AND l.deleted_at IS NULL
    ''');
    if (lessonId != null) {
      buffer.write(' AND r.lesson_id = ?');
      args.add(lessonId);
    }
    buffer.write(' ORDER BY r.start_time DESC');
    if (limit != null) {
      buffer.write(' LIMIT ?');
      args.add(limit);
    }
    final rows = await db.rawQuery(buffer.toString(), args);
    return rows.map(ReviewSession.fromMap).toList();
  }

  Future<List<LessonStats>> getPerLessonStats(
      {bool includeArchived = false}) async {
    final buffer = StringBuffer('''
      SELECT
          l.lesson_id AS lesson_id,
          l.name AS name,
          COUNT(r.session_id) AS review_count,
          COALESCE(SUM(r.duration_seconds), 0) AS total_seconds,
          COALESCE(AVG(r.duration_seconds), 0.0) AS average_seconds,
          MAX(r.start_time) AS last_reviewed
      FROM lessons l
      LEFT JOIN review_sessions r ON r.lesson_id = l.lesson_id AND r.deleted_at IS NULL
      WHERE l.deleted_at IS NULL
    ''');
    if (!includeArchived) buffer.write(' AND l.is_archived = 0');
    buffer.write(
        ' GROUP BY l.lesson_id ORDER BY review_count DESC, l.name COLLATE NOCASE ASC');
    final rows = await db.rawQuery(buffer.toString());
    return rows
        .map(
          (row) => LessonStats(
            lessonId: row['lesson_id'] as int,
            name: row['name'] as String,
            reviewCount: row['review_count'] as int,
            totalSeconds: row['total_seconds'] as int,
            averageSeconds: (row['average_seconds'] as num).toDouble(),
            lastReviewed: row['last_reviewed'] as String?,
          ),
        )
        .toList();
  }

  Future<PeriodSummary> getPeriodSummary(
      String label, DateTime start, DateTime end) async {
    final rows = await db.rawQuery(
      '''
      SELECT COUNT(*) AS cnt, COALESCE(SUM(duration_seconds), 0) AS total
      FROM review_sessions
      WHERE deleted_at IS NULL AND start_time >= ? AND start_time < ?
      ''',
      [start.toUtc().toIso8601String(), end.toUtc().toIso8601String()],
    );
    final row = rows.first;
    return PeriodSummary(
      label: label,
      reviewCount: row['cnt'] as int,
      totalSeconds: row['total'] as int,
    );
  }

  Future<List<DailyActivity>> getDailyActivity({required int days}) async {
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final rangeStart = todayStart.subtract(Duration(days: days - 1));
    final rows = await db.rawQuery(
      '''
      SELECT date(start_time) AS day, COUNT(*) AS cnt, COALESCE(SUM(duration_seconds), 0) AS total
      FROM review_sessions
      WHERE deleted_at IS NULL AND start_time >= ?
      GROUP BY date(start_time)
      ''',
      [rangeStart.toUtc().toIso8601String()],
    );
    final byDay = <String, _DayAggregate>{
      for (final row in rows)
        row['day'] as String: _DayAggregate(
          count: row['cnt'] as int,
          total: row['total'] as int,
        ),
    };
    return List.generate(days, (i) {
      final date = rangeStart.add(Duration(days: i));
      final entry = byDay[_dateKey(date)];
      return DailyActivity(
        date: date,
        reviewCount: entry?.count ?? 0,
        totalSeconds: entry?.total ?? 0,
      );
    });
  }

  Future<bool> existsWithStartTime(int lessonId, DateTime startTime) async {
    final rows = await db.query(
      'review_sessions',
      columns: ['session_id'],
      where: 'lesson_id = ? AND start_time = ? AND deleted_at IS NULL',
      whereArgs: [lessonId, startTime.toUtc().toIso8601String()],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  String _dateKey(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}

class _DayAggregate {
  final int count;
  final int total;
  const _DayAggregate({required this.count, required this.total});
}
