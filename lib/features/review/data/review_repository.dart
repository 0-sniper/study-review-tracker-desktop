import 'package:sqflite/sqflite.dart';

import '../../../core/config/app_config.dart';
import '../../../core/text/fa_search.dart';
import '../../../shared/models/review_session.dart';
import '../../../shared/models/session_digest.dart';
import '../../../shared/models/statistics.dart';
import '../services/chain_rounds.dart';
import '../../../shared/utils/sync_utils.dart';
import '../../../shared/utils/time_utils.dart';
import '../../../shared/data/exceptions.dart';

/// Sort keys the history table exposes. Ordering is pushed into SQL so a page
/// is sorted against the whole table, not just the rows currently in memory.
enum SessionSort { lesson, startTime, duration, title }

class ReviewRepository {
  ReviewRepository(this.db);

  final Database db;

  /// The single definition of a session that counts anywhere in the app: not
  /// soft-deleted, and belonging to a lesson that is not soft-deleted.
  ///
  /// Every read path must use this. `getPeriodSummary` and `getDailyActivity`
  /// previously filtered only `review_sessions.deleted_at`, so a deleted
  /// lesson's sessions stayed in the today/week/month cards, the daily-goal
  /// ring, the heatmap, and the trend chart while disappearing from history and
  /// from the all-time totals - the app showed a daily figure larger than its
  /// own lifetime figure.
  static const String _activeSessions = '''
    FROM review_sessions r
    JOIN lessons l ON l.lesson_id = r.lesson_id
    WHERE r.deleted_at IS NULL AND l.deleted_at IS NULL
  ''';

  /// Inserts a recorded session. [fromQueue] marks a row born from the review
  /// queue and [sourceSessionId] names the exact item it settles; together
  /// they continue that item's own badge chain. A timer started from the
  /// queue passes both; the recorder passes neither.
  Future<ReviewSession> create(
    int lessonId,
    DateTime startTime,
    DateTime endTime, {
    Duration? activeDuration,
    bool countsAsReview = false,
    bool fromQueue = false,
    int? sourceSessionId,
    int? quality,
    int? reviewRound,
    String? notes,
    SessionSource? source,
  }) async {
    if (!endTime.isAfter(startTime)) {
      throw const ValidationException('زمان پایان باید بعد از زمان شروع باشد.');
    }
    if (!isValidQuality(quality)) {
      throw const ValidationException('بازخورد ثبت‌شده معتبر نیست.');
    }
    if (!isValidReviewRound(reviewRound)) {
      throw const ValidationException('شمارهٔ راند مرور معتبر نیست.');
    }
    final duration =
        activeDuration?.inSeconds ?? endTime.difference(startTime).inSeconds;
    if (duration < AppConfig.minSessionSeconds) {
      throw const ValidationException(
        'هر مرور باید دست‌کم ${AppConfig.minSessionSeconds} ثانیه باشد.',
      );
    }

    final now = DateTime.now().toUtc().toIso8601String();
    final syncId = newSyncId();
    // Max-round lookup and insert run in ONE transaction: two concurrent
    // creates used to read the same max and claim the same chain link.
    return db.transaction((txn) async {
      // A flagged session without an explicit round continues its lesson's
      // chain, so no caller can strand a queue item at "round null".
      final round = reviewRound ??
          (countsAsReview
              ? await _maxReviewRoundInTxn(txn, lessonId) + 1
              : null);
      // Only the queue writes this: a recorder session stays unbadged even
      // when the user ticked it into the queue. A queue review continues the
      // exact source item's own chain, so two sessions of one lesson keep
      // independent counts.
      final queueReviewNo = fromQueue
          ? await _nextQueueReviewNoInTxn(txn, sourceSessionId)
          : null;
      try {
        final id = await txn.insert('review_sessions', {
          'sync_id': syncId,
          'lesson_id': lessonId,
          'start_time': startTime.toUtc().toIso8601String(),
          'end_time': endTime.toUtc().toIso8601String(),
          'duration_seconds': duration,
          'counts_as_review': countsAsReview ? 1 : 0,
          'quality': quality,
          'review_round': round,
          'queue_review_no': queueReviewNo,
          'source': source?.dbValue,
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
          quality: quality,
          reviewRound: round,
          queueReviewNo: queueReviewNo,
          notes: notes,
          source: source,
          createdAt: now,
          updatedAt: now,
        );
      } on DatabaseException catch (e) {
        throw RepositoryException('ثبت مرور ناموفق بود: $e');
      }
    });
  }

  /// Edits a session's lesson, time range, title, and review flag.
  ///
  /// [durationSeconds] overrides the stored duration. When it is omitted the
  /// previously recorded **active** duration is preserved (reconciled against
  /// the new range), because that value deliberately excludes paused time -
  /// recomputing it from the wall clock would silently inflate every edited
  /// session and defeat the pause feature.
  ///
  /// [countsAsReview] is omitted from the update entirely when null, so callers
  /// that do not manage the flag cannot reset it by accident.
  Future<void> update(
    int sessionId,
    int lessonId,
    DateTime startTime,
    DateTime endTime, {
    String? notes,
    int? durationSeconds,
    bool? countsAsReview,
    int? quality,
    bool setQuality = false,
    int? reviewRound,
    bool setReviewRound = false,
  }) async {
    if (!endTime.isAfter(startTime)) {
      throw const ValidationException('زمان پایان باید بعد از زمان شروع باشد.');
    }
    if (setQuality && !isValidQuality(quality)) {
      throw const ValidationException('بازخورد ثبت‌شده معتبر نیست.');
    }
    if (setReviewRound && !isValidReviewRound(reviewRound)) {
      throw const ValidationException('شمارهٔ راند مرور معتبر نیست.');
    }
    final Duration duration;
    if (durationSeconds != null) {
      duration = Duration(seconds: durationSeconds);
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
      duration = Duration(
        seconds: (existing.first['duration_seconds'] as int?) ?? 0,
      );
    }
    if (duration.inSeconds < AppConfig.minSessionSeconds) {
      throw const ValidationException(
        'هر مرور باید دست‌کم ${AppConfig.minSessionSeconds} ثانیه باشد.',
      );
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
          if (countsAsReview != null)
            'counts_as_review': countsAsReview ? 1 : 0,
          // Same "omit unless managed" contract as [countsAsReview]: a
          // caller that does not deal with ratings must not be able to wipe
          // one by accident. [setQuality] makes a deliberate null (clear the
          // rating) expressible.
          if (setQuality) 'quality': quality,
          // Same contract for the chain link: rounds are assigned, never
          // guessed by editors.
          if (setReviewRound) 'review_round': reviewRound,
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

  /// Records or clears the post-session self-rating for one session.
  ///
  /// Separate from [update] because the rating dialog touches exactly one
  /// column after the session is already saved - bumping [updated_at] is
  /// enough for sync; rewriting start/end times again would only risk
  /// drift.
  Future<void> setQuality(int sessionId, int? quality) async {
    if (!isValidQuality(quality)) {
      throw const ValidationException('بازخورد ثبت‌شده معتبر نیست.');
    }
    try {
      final count = await db.update(
        'review_sessions',
        {
          'quality': quality,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      if (count == 0) {
        throw const ValidationException('مرور موردنظر پیدا نشد.');
      }
    } on DatabaseException catch (e) {
      throw RepositoryException('ثبت بازخورد ناموفق بود: $e');
    }
  }

  /// Highest chain round among a lesson's live flagged sessions, 0 when the
  /// lesson has no chain yet. Every new flagged row continues from here.
  Future<int> maxReviewRound(int lessonId) async {
    final rows = await db.rawQuery(
      '''
      SELECT MAX(review_round) AS max_round FROM review_sessions
       WHERE lesson_id = ? AND deleted_at IS NULL AND counts_as_review = 1
      ''',
      [lessonId],
    );
    return (rows.first['max_round'] as int?) ?? 0;
  }

  /// Same lookup inside an existing transaction (see [create]).
  Future<int> _maxReviewRoundInTxn(Transaction txn, int lessonId) async {
    final rows = await txn.rawQuery(
      '''
      SELECT MAX(review_round) AS max_round FROM review_sessions
       WHERE lesson_id = ? AND deleted_at IS NULL AND counts_as_review = 1
      ''',
      [lessonId],
    );
    return (rows.first['max_round'] as int?) ?? 0;
  }

  /// The tag of a review that continues [sourceSessionId]'s own chain: one
  /// more than the source item's tag. A source that never came from the queue
  /// (null tag) starts its chain at 1, so two sessions of one lesson can each
  /// begin at 1 instead of sharing the lesson's counter. A missing source
  /// falls back to 1; the completion's unflag check rolls the insert back when
  /// the source is stale.
  Future<int> _nextQueueReviewNoInTxn(
    Transaction txn,
    int? sourceSessionId,
  ) async {
    if (sourceSessionId == null) return 1;
    final rows = await txn.query(
      'review_sessions',
      columns: ['queue_review_no'],
      where: 'session_id = ?',
      whereArgs: [sourceSessionId],
      limit: 1,
    );
    final current = rows.isEmpty ? null : rows.first['queue_review_no'] as int?;
    return (current ?? 0) + 1;
  }

  /// Flags or unflags many sessions at once.
  ///
  /// Without this the review queue was only reachable through one switch on the
  /// start panel: imported history, manually entered sessions, and every row
  /// the v5/v7 migrations reset to 0 could never enter the plan. Returns the
  /// number of rows actually changed.
  Future<int> setCountsAsReview(
    Iterable<int> sessionIds, {
    required bool countsAsReview,
  }) async {
    final ids = sessionIds.toList(growable: false);
    if (ids.isEmpty) return 0;

    final now = DateTime.now().toUtc().toIso8601String();
    var updated = 0;
    await db.transaction((txn) async {
      // Chunked so a large selection cannot exceed SQLite's bound-variable
      // limit (999 by default).
      const chunkSize = 400;
      for (var start = 0; start < ids.length; start += chunkSize) {
        final end =
            start + chunkSize > ids.length ? ids.length : start + chunkSize;
        final chunk = ids.sublist(start, end);
        final placeholders = List.filled(chunk.length, '?').join(', ');
        updated += await txn.rawUpdate(
          '''
          UPDATE review_sessions
             SET counts_as_review = ?, updated_at = ?
           WHERE session_id IN ($placeholders) AND deleted_at IS NULL
          ''',
          [countsAsReview ? 1 : 0, now, ...chunk],
        );
      }
      if (countsAsReview) {
        // Newly flagged rows join their lesson's chain instead of queuing
        // at "round null". Rows that already carry a round (an undo
        // re-flag, a previous bulk flag) keep it - the chain is stable.
        final flagged = await txn.rawQuery(
          '''
          SELECT session_id, lesson_id, end_time FROM review_sessions
           WHERE counts_as_review = 1 AND deleted_at IS NULL
             AND review_round IS NULL
        ''',
        );
        final byLesson = <int, List<Map<String, Object?>>>{};
        for (final row in flagged) {
          final lessonId = row['lesson_id'] as int?;
          if (lessonId == null) continue;
          byLesson.putIfAbsent(lessonId, () => []).add(row);
        }
        for (final entry in byLesson.entries) {
          final maxRows = await txn.rawQuery(
            '''
            SELECT MAX(review_round) AS max_round FROM review_sessions
             WHERE lesson_id = ? AND deleted_at IS NULL
               AND counts_as_review = 1
            ''',
            [entry.key],
          );
          var round = (maxRows.first['max_round'] as int?) ?? 0;
          final ordered = [...entry.value]..sort(
              (a, b) => (a['end_time'] as String? ?? '').compareTo(
                b['end_time'] as String? ?? '',
              ),
            );
          for (final row in ordered) {
            round += 1;
            await txn.update(
              'review_sessions',
              {'review_round': round, 'updated_at': now},
              where: 'session_id = ?',
              whereArgs: [row['session_id']],
            );
          }
        }
      }
    });
    return updated;
  }

  /// A soft delete preserves a synchronizable tombstone.
  Future<void> delete(int sessionId) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final count = await db.update(
      'review_sessions',
      {'counts_as_review': 0, 'deleted_at': now, 'updated_at': now},
      where: 'session_id = ?',
      whereArgs: [sessionId],
    );
    if (count == 0) {
      throw const ValidationException('مرور موردنظر پیدا نشد.');
    }
  }

  /// Records a queue completion as ONE atomic step: the new flagged session
  /// at [nextRound], its queue badge one past the settled item's own badge,
  /// and unflagging the settled [sourceSessionId]. Split across two calls
  /// these could interleave into duplicates (both flagged) or a lost item;
  /// inside one transaction the queue moves exactly one chain link per tap.
  Future<ReviewSession> recordCompletion({
    required int lessonId,
    required DateTime startTime,
    required DateTime endTime,
    required int durationSeconds,
    required int nextRound,
    required int sourceSessionId,
    String? notes,
    SessionSource? source,
  }) async {
    if (!endTime.isAfter(startTime)) {
      throw const ValidationException('زمان پایان باید بعد از زمان شروع باشد.');
    }
    if (!isValidReviewRound(nextRound)) {
      throw const ValidationException('شمارهٔ راند مرور معتبر نیست.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final syncId = newSyncId();
    return db.transaction((txn) async {
      final queueReviewNo = await _nextQueueReviewNoInTxn(txn, sourceSessionId);
      final id = await txn.insert('review_sessions', {
        'sync_id': syncId,
        'lesson_id': lessonId,
        'start_time': startTime.toUtc().toIso8601String(),
        'end_time': endTime.toUtc().toIso8601String(),
        'duration_seconds': durationSeconds,
        'counts_as_review': 1,
        'review_round': nextRound,
        'queue_review_no': queueReviewNo,
        'source': source?.dbValue,
        'notes': notes,
        'created_at': now,
        'updated_at': now,
      });
      // The source must still be flagged: a stale queue object (double tap,
      // or a row already settled by the timed session) unflags zero rows,
      // and throwing rolls the insert back instead of forking the chain.
      final settled = await txn.update(
        'review_sessions',
        {'counts_as_review': 0, 'updated_at': now},
        where: 'session_id = ? AND deleted_at IS NULL '
            'AND counts_as_review = 1',
        whereArgs: [sourceSessionId],
      );
      if (settled == 0) {
        throw const ValidationException('این مرور قبلاً ثبت شده است.');
      }
      return ReviewSession(
        sessionId: id,
        syncId: syncId,
        lessonId: lessonId,
        startTime: startTime.toUtc().toIso8601String(),
        endTime: endTime.toUtc().toIso8601String(),
        durationSeconds: durationSeconds,
        countsAsReview: true,
        reviewRound: nextRound,
        queueReviewNo: queueReviewNo,
        notes: notes,
        source: source,
        createdAt: now,
        updatedAt: now,
      );
    });
  }

  /// Reverts [recordCompletion] atomically: tombstones the recorded session
  /// and re-flags the source, restoring the exact pre-tap chain state.
  Future<void> revertCompletion({
    required int completedSessionId,
    required int sourceSessionId,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final deleted = await txn.update(
        'review_sessions',
        {'counts_as_review': 0, 'deleted_at': now, 'updated_at': now},
        where: 'session_id = ? AND deleted_at IS NULL',
        whereArgs: [completedSessionId],
      );
      if (deleted == 0) {
        throw const ValidationException('مرور موردنظر پیدا نشد.');
      }
      // Re-flag only when still unflagged: if the source was re-flagged by
      // other means in between, touching it would rewrite its updated_at
      // and confuse sync for no reason.
      await txn.update(
        'review_sessions',
        {'counts_as_review': 1, 'updated_at': now},
        where: 'session_id = ? AND deleted_at IS NULL '
            'AND counts_as_review = 0',
        whereArgs: [sourceSessionId],
      );
    });
  }

  /// Every active session, newest first. Used by export, which genuinely needs
  /// the whole set; the history UI uses [getPage] instead.
  Future<List<ReviewSession>> getAll({int? lessonId, int? limit}) async {
    final args = <Object?>[];
    final buffer = StringBuffer('''
      SELECT r.*, l.name AS lesson_name
      $_activeSessions
    ''');
    if (lessonId != null) {
      buffer.write(' AND r.lesson_id = ?');
      args.add(lessonId);
    }
    // The row id breaks ties, so an export is byte-for-byte repeatable even
    // when several sessions share a start time.
    buffer.write(' ORDER BY r.start_time DESC, r.session_id DESC');
    if (limit != null) {
      buffer.write(' LIMIT ?');
      args.add(limit);
    }
    final rows = await db.rawQuery(buffer.toString(), args);
    return rows.map(ReviewSession.fromMap).toList();
  }

  String _orderBy(SessionSort sort, bool ascending) {
    final direction = ascending ? 'ASC' : 'DESC';
    // [getPage] reads this ordering with LIMIT/OFFSET, so it must end in a key
    // that is unique per row. Without one, two rows that tie on the sort column
    // can swap places between two queries, and a page boundary then serves one
    // row twice while another is never served at all. The id follows the same
    // direction as the sort it breaks the tie for.
    final tieBreak = 'r.session_id $direction';
    return switch (sort) {
      SessionSort.lesson =>
        'l.name COLLATE NOCASE $direction, r.start_time DESC, $tieBreak',
      SessionSort.startTime => 'r.start_time $direction, $tieBreak',
      SessionSort.duration =>
        'r.duration_seconds $direction, r.start_time DESC, $tieBreak',
      SessionSort.title =>
        'r.notes COLLATE NOCASE $direction, r.start_time DESC, $tieBreak',
    };
  }

  /// Builds the shared WHERE tail for the paged history query and its count.
  (String, List<Object?>) _historyFilter({
    int? lessonId,
    String? query,
    DateTime? from,
    DateTime? to,
  }) {
    final args = <Object?>[];
    final buffer = StringBuffer();
    if (lessonId != null) {
      buffer.write(' AND r.lesson_id = ?');
      args.add(lessonId);
    }
    // trim() first, matching the old LIKE path: a query padded by a paste
    // (\t, NBSP) still matches, and a whitespace-only query stays "no query".
    final normalized = normalizeFaSearch((query ?? '').trim());
    if (normalized.isNotEmpty) {
      // One normalized pattern, four fields: the note, the lesson name, and
      // the lesson's category and description all answer to the same
      // folding (see fa_search.dart). instr() keeps % and _ literal - LIKE
      // treated them as wildcards - and lower() preserves the ASCII
      // case-insensitivity LIKE provided.
      buffer.write(
        ' AND (instr(lower(${faSearchSql('r.notes')}), lower(?)) > 0'
        ' OR instr(lower(${faSearchSql('l.name')}), lower(?)) > 0'
        ' OR instr(lower(${faSearchSql('l.category')}), lower(?)) > 0'
        ' OR instr(lower(${faSearchSql('l.description')}), lower(?)) > 0)',
      );
      args.addAll([normalized, normalized, normalized, normalized]);
    }
    if (from != null) {
      buffer.write(' AND r.start_time >= ?');
      args.add(from.toUtc().toIso8601String());
    }
    if (to != null) {
      buffer.write(' AND r.start_time < ?');
      args.add(to.toUtc().toIso8601String());
    }
    return (buffer.toString(), args);
  }

  Future<int> countSessions({
    int? lessonId,
    String? query,
    DateTime? from,
    DateTime? to,
  }) async {
    final (where, args) = _historyFilter(
      lessonId: lessonId,
      query: query,
      from: from,
      to: to,
    );
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS cnt $_activeSessions$where',
      args,
    );
    return (rows.first['cnt'] as int?) ?? 0;
  }

  /// One page of history. [limit] and [offset] keep the working set bounded no
  /// matter how large the table grows; sorting and filtering happen in SQL so
  /// a page is correct against the whole table, not just the rows in memory.
  Future<List<ReviewSession>> getPage({
    required int limit,
    int offset = 0,
    int? lessonId,
    String? query,
    DateTime? from,
    DateTime? to,
    SessionSort sort = SessionSort.startTime,
    bool ascending = false,
  }) async {
    final (where, args) = _historyFilter(
      lessonId: lessonId,
      query: query,
      from: from,
      to: to,
    );
    final rows = await db.rawQuery(
      '''
      SELECT r.*, l.name AS lesson_name
      $_activeSessions$where
      ORDER BY ${_orderBy(sort, ascending)}
      LIMIT ? OFFSET ?
      ''',
      [...args, limit, offset],
    );
    return rows.map(ReviewSession.fromMap).toList();
  }

  /// Only the sessions the review plan needs: flagged and active, oldest first
  /// so `ReviewScheduleService.buildSchedule` can index intervals directly.
  Future<List<ReviewSession>> getFlaggedSessions() async {
    final rows = await db.rawQuery('''
      SELECT r.*, l.name AS lesson_name
      $_activeSessions AND r.counts_as_review = 1
      ORDER BY r.end_time ASC
    ''');
    return rows.map(ReviewSession.fromMap).toList();
  }

  /// A small analytics projection instead of loading each full session row.
  Future<List<SessionDigest>> getSessionDigests() async {
    final rows = await db.rawQuery('''
      SELECT r.lesson_id AS lesson_id, r.start_time AS start_time,
             r.end_time AS end_time, r.duration_seconds AS duration_seconds,
             r.counts_as_review AS counts_as_review, r.source AS source
      $_activeSessions
    ''');
    final digests = <SessionDigest>[];
    for (final row in rows) {
      final startedAt = DateTime.tryParse(row['start_time'] as String? ?? '');
      final completedAt = DateTime.tryParse(row['end_time'] as String? ?? '');
      final lessonId = row['lesson_id'] as int?;
      if (startedAt == null || lessonId == null) continue;
      digests.add(
        SessionDigest(
          lessonId: lessonId,
          startedAt: startedAt.toLocal(),
          durationSeconds: row['duration_seconds'] as int? ?? 0,
          completedAt: completedAt?.toLocal(),
          countsAsReview: (row['counts_as_review'] as int? ?? 0) != 0,
          source: SessionSource.fromDb(row['source'] as String?),
        ),
      );
    }
    return digests;
  }

  Future<List<LessonStats>> getPerLessonStats({
    bool includeArchived = false,
  }) async {
    final buffer = StringBuffer('''
      SELECT
          l.lesson_id AS lesson_id,
          l.name AS name,
          COUNT(r.session_id) AS review_count,
          COALESCE(SUM(r.duration_seconds), 0) AS total_seconds,
          COALESCE(
            SUM(
              CASE WHEN r.counts_as_review = 1 THEN r.duration_seconds ELSE 0 END
            ),
            0
          ) AS review_seconds,
          COALESCE(AVG(r.duration_seconds), 0.0) AS average_seconds,
          MAX(r.end_time) AS last_reviewed
      FROM lessons l
      LEFT JOIN review_sessions r ON r.lesson_id = l.lesson_id AND r.deleted_at IS NULL
      WHERE l.deleted_at IS NULL
    ''');
    if (!includeArchived) buffer.write(' AND l.is_archived = 0');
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
            reviewSeconds: row['review_seconds'] as int,
            averageSeconds: (row['average_seconds'] as num).toDouble(),
            lastReviewed: row['last_reviewed'] as String?,
          ),
        )
        .toList();
  }

  Future<PeriodSummary> getPeriodSummary(
    String label,
    DateTime start,
    DateTime end,
  ) async {
    final rows = await db.rawQuery(
      '''
      SELECT COUNT(*) AS cnt,
             COALESCE(SUM(r.duration_seconds), 0) AS total,
             COALESCE(
               SUM(
                 CASE WHEN r.counts_as_review = 1
                   THEN r.duration_seconds ELSE 0 END
               ),
               0
             ) AS review_total
      $_activeSessions
        AND r.start_time >= ? AND r.start_time < ?
      ''',
      [start.toUtc().toIso8601String(), end.toUtc().toIso8601String()],
    );
    final row = rows.first;
    return PeriodSummary(
      label: label,
      reviewCount: row['cnt'] as int,
      totalSeconds: row['total'] as int,
      reviewSeconds: row['review_total'] as int,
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
      SELECT r.start_time AS start_time, r.duration_seconds AS duration_seconds
      $_activeSessions
        AND r.start_time >= ? AND r.start_time < ?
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

  /// Every recorded start time for one lesson, as stored (UTC ISO-8601).
  ///
  /// Import used to query once per lesson plus in-memory lookups for the same
  /// duplicate-skipping guarantee, instead of one round trip per session.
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
