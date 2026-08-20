import 'package:sqflite/sqflite.dart';

import '../config/app_config.dart';
import '../models/review_session.dart';
import '../models/statistics.dart';
import 'exceptions.dart';

/// Data access for review_sessions, including the aggregate queries that
/// power the statistics tab. Aggregation happens in SQL, not in Dart, so it
/// scales to years of history without loading every row into memory.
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
    final duration = activeDuration?.inSeconds ?? endTime.difference(startTime).inSeconds;
    if (duration < AppConfig.minSessionSeconds) {
      throw ValidationException(
        'A review session must last at least ${AppConfig.minSessionSeconds} seconds.',
      );
    }

    final now = DateTime.now().toIso8601String();
    try {
      final id = await db.insert('review_sessions', {
        'lesson_id': lessonId,
        'start_time': startTime.toIso8601String(),
        'end_time': endTime.toIso8601String(),
        'duration_seconds': duration,
        'notes': notes,
        'created_at': now,
      });
      return ReviewSession(
        sessionId: id,
        lessonId: lessonId,
        startTime: startTime.toIso8601String(),
        endTime: endTime.toIso8601String(),
        durationSeconds: duration,
        notes: notes,
        createdAt: now,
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
        'A review session must last at least ${AppConfig.minSessionSeconds} seconds.',
      );
    }
    try {
      final count = await db.update(
        'review_sessions',
        {
          'lesson_id': lessonId,
          'start_time': startTime.toIso8601String(),
          'end_time': endTime.toIso8601String(),
          'duration_seconds': duration,
          'notes': notes,
        },
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      if (count == 0) {
        throw const ValidationException('Review session was not found.');
      }
    } on DatabaseException catch (e) {
      throw RepositoryException('Could not update review session: $e');
    }
  }

  Future<void> delete(int sessionId) async {
    final count = await db.delete(
      'review_sessions',
      where: 'session_id = ?',
      whereArgs: [sessionId],
    );
    if (count == 0) {
      throw ValidationException(
        'Review session with id $sessionId was not found.',
      );
    }
  }

  Future<List<ReviewSession>> getAll({int? lessonId, int? limit}) async {
    final args = <Object?>[];
    final buffer = StringBuffer('''
      SELECT r.*, l.name AS lesson_name
      FROM review_sessions r
      JOIN lessons l ON l.lesson_id = r.lesson_id
    ''');
    if (lessonId != null) {
      buffer.write(' WHERE r.lesson_id = ?');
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

  /// One row per lesson, including lessons with zero reviews, ranked by
  /// review count. Powers both the sidebar badges and the statistics table.
  Future<List<LessonStats>> getPerLessonStats({
    bool includeArchived = false,
  }) async {
    final buffer = StringBuffer('''
      SELECT
          l.lesson_id AS lesson_id,
          l.name AS name,
          COUNT(r.session_id) AS review_count,
          COALESCE(SUM(r.duration_seconds), 0) AS total_seconds,
          COALESCE(AVG(r.duration_seconds), 0.0) AS average_seconds,
          MAX(r.start_time) AS last_reviewed
      FROM lessons l
      LEFT JOIN review_sessions r ON r.lesson_id = l.lesson_id
    ''');
    if (!includeArchived) {
      buffer.write(' WHERE l.is_archived = 0');
    }
    buffer.write(
      ' GROUP BY l.lesson_id ORDER BY review_count DESC, l.name COLLATE NOCASE ASC',
    );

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

  /// Aggregate count and total seconds for sessions starting in [start, end).
  Future<PeriodSummary> getPeriodSummary(
    String label,
    DateTime start,
    DateTime end,
  ) async {
    final rows = await db.rawQuery(
      '''
      SELECT COUNT(*) AS cnt, COALESCE(SUM(duration_seconds), 0) AS total
      FROM review_sessions
      WHERE start_time >= ? AND start_time < ?
      ''',
      [start.toIso8601String(), end.toIso8601String()],
    );
    final row = rows.first;
    return PeriodSummary(
      label: label,
      reviewCount: row['cnt'] as int,
      totalSeconds: row['total'] as int,
    );
  }

  /// One entry per calendar day for the last [days] days (today inclusive),
  /// oldest first. Days with no reviews are still included, with zero
  /// counts - the heatmap and trend chart both need the full, dense range
  /// rather than only the days that have data.
  Future<List<DailyActivity>> getDailyActivity({required int days}) async {
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final rangeStart = todayStart.subtract(Duration(days: days - 1));

    final rows = await db.rawQuery(
      '''
      SELECT
          date(start_time) AS day,
          COUNT(*) AS cnt,
          COALESCE(SUM(duration_seconds), 0) AS total
      FROM review_sessions
      WHERE start_time >= ?
      GROUP BY date(start_time)
      ''',
      [rangeStart.toIso8601String()],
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
      final key = _dateKey(date);
      final entry = byDay[key];
      return DailyActivity(
        date: date,
        reviewCount: entry?.count ?? 0,
        totalSeconds: entry?.total ?? 0,
      );
    });
  }

  /// True if a session already exists for this lesson starting at exactly
  /// this instant - used by CSV import to skip rows already present, so
  /// re-importing the same file is a safe no-op rather than a duplicate.
  Future<bool> existsWithStartTime(int lessonId, DateTime startTime) async {
    final rows = await db.query(
      'review_sessions',
      columns: ['session_id'],
      where: 'lesson_id = ? AND start_time = ?',
      whereArgs: [lessonId, startTime.toIso8601String()],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// SQLite's date() always returns zero-padded YYYY-MM-DD - this must
  /// match that exactly to look up entries in [byDay] above.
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
