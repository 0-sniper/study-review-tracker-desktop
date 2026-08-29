import 'package:sqflite/sqflite.dart';

import '../config/app_config.dart';
import '../models/review_session.dart';
import '../models/statistics.dart';
import '../utils/sync_utils.dart';
import '../utils/time_utils.dart';
import 'exceptions.dart';

class ReviewRepository {
  ReviewRepository(this.db);

  final Database db;

  Future<ReviewSession> create(
    int lessonId,
    DateTime startTime,
    DateTime endTime, {
    Duration? activeDuration,
    bool countsAsReview = true,
    String? notes,
  }) async {
    if (!endTime.isAfter(startTime)) {
      throw const ValidationException('زمان پایان باید بعد از زمان شروع باشد.');
    }
    final duration =
        activeDuration?.inSeconds ?? endTime.difference(startTime).inSeconds;
    if (duration < AppConfig.minSessionSeconds) {
      throw ValidationException(
          'هر مرور باید دست‌کم ${AppConfig.minSessionSeconds} ثانیه باشد.');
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
        'counts_as_review': countsAsReview ? 1 : 0,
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
        countsAsReview: countsAsReview,
        notes: notes,
        createdAt: now,
        updatedAt: now,
      );
    } on DatabaseException catch (e) {
      throw RepositoryException('ثبت مرور ناموفق بود: $e');
    }
  }

  /// Edits a session's lesson, time range, and title.
  ///
  /// [durationSeconds] overrides the stored duration. When it is omitted the
  /// previously recorded **active** duration is preserved (reconciled against
  /// the new range), because that value deliberately excludes paused time -
  /// recomputing it from the wall clock would silently inflate every edited
  /// session and defeat the pause feature.
  Future<void> update(
    int sessionId,
    int lessonId,
    DateTime startTime,
    DateTime endTime, {
    String? notes,
    int? durationSeconds,
  }) async {
    if (!endTime.isAfter(startTime)) {
      throw const ValidationException('زمان پایان باید بعد از زمان شروع باشد.');
    }
    final wallClock = endTime.difference(startTime);
    final Duration duration;
    if (durationSeconds != null) {
      duration = reconcileActiveDuration(
        activeDuration: Duration(seconds: durationSeconds),
        wallClockDuration: wallClock,
      );
    } else {
      final existing = await db.query(
        'review_sessions',
        columns: ['duration_seconds'],
        where: 'session_id = ?',
        whereArgs: [sessionId],
        limit: 1,
      );
      if (existing.isEmpty) {
        throw const ValidationException('مرور موردنظر پیدا نشد.');
      }
      duration = reconcileActiveDuration(
        activeDuration:
            Duration(seconds: (existing.first['duration_seconds'] as int?) ?? 0),
        wallClockDuration: wallClock,
      );
    }
    if (duration.inSeconds < AppConfig.minSessionSeconds) {
      throw ValidationException(
          'هر مرور باید دست‌کم ${AppConfig.minSessionSeconds} ثانیه باشد.');
    }
    try {
      final count = await db.update(
        'review_sessions',
        {
          'lesson_id': lessonId,
          'start_time': startTime.toUtc().toIso8601String(),
          'end_time': endTime.toUtc().toIso8601String(),
          'duration_seconds': duration.inSeconds,
          'notes': notes,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      if (count == 0) {
        throw const ValidationException('مرور موردنظر پیدا نشد.');
      }
    } on DatabaseException catch (e) {
      throw RepositoryException('به‌روزرسانی مرور ناموفق بود: $e');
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
      throw ValidationException('مرور موردنظر پیدا نشد.');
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
      LEFT JOIN review_sessions r ON r.lesson_id = l.lesson_id AND r.deleted_at IS NULL AND r.counts_as_review = 1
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
      WHERE deleted_at IS NULL AND counts_as_review = 1 AND start_time >= ? AND start_time < ?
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

  /// Buckets activity by **local** calendar day.
  ///
  /// Timestamps are stored in UTC, so grouping with SQLite's `date()` would
  /// bucket by UTC day and misfile every session that falls on the other side
  /// of the local/UTC boundary (for a +03:30 offset, everything before 03:30
  /// local lands on the previous day and late-evening sessions on the most
  /// recent day disappear from the range entirely). The range scan stays in
  /// SQL - so `idx_review_start_time` is still used - and only the day
  /// bucketing happens in Dart, where the local offset is known.
  Future<List<DailyActivity>> getDailyActivity({
    required int days,
    DateTime? now,
  }) async {
    final reference = now ?? DateTime.now();
    final todayStart = localMidnight(reference);
    final rangeStart = addLocalDays(todayStart, -(days - 1));
    final rangeEnd = addLocalDays(todayStart, 1);
    final rows = await db.rawQuery(
      '''
      SELECT start_time, duration_seconds
      FROM review_sessions
      WHERE deleted_at IS NULL AND counts_as_review = 1
        AND start_time >= ? AND start_time < ?
      ''',
      [
        rangeStart.toUtc().toIso8601String(),
        rangeEnd.toUtc().toIso8601String(),
      ],
    );

    final byDay = <String, _DayAggregate>{};
    for (final row in rows) {
      final startedAt =
          DateTime.tryParse(row['start_time'] as String? ?? '')?.toLocal();
      if (startedAt == null) continue;
      final key = _dateKey(startedAt);
      final existing = byDay[key];
      final seconds = (row['duration_seconds'] as int?) ?? 0;
      byDay[key] = _DayAggregate(
        count: (existing?.count ?? 0) + 1,
        total: (existing?.total ?? 0) + seconds,
      );
    }

    return List.generate(days, (i) {
      final date = addLocalDays(rangeStart, i);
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

  /// Every recorded start time for one lesson, as stored (UTC ISO-8601).
  ///
  /// Import used to call [existsWithStartTime] once per row, which is one
  /// round trip per session in the file. One query per lesson plus in-memory
  /// lookups gives the same duplicate-skipping guarantee.
  Future<Set<String>> startTimesForLesson(int lessonId) async {
    final rows = await db.query(
      'review_sessions',
      columns: ['start_time'],
      where: 'lesson_id = ? AND deleted_at IS NULL',
      whereArgs: [lessonId],
    );
    return {
      for (final row in rows)
        if (row['start_time'] is String) row['start_time'] as String,
    };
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
