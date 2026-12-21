import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../../../core/logging/app_logger.dart';
import '../../../shared/utils/time_utils.dart';
import '../models/recommendation_acceptance.dart';

/// What a learner did with a shown suggestion. The first event opens an
/// exposure for that lesson on the local day; the outcomes close it.
enum RecommendationEventKind {
  shown('shown'),
  started('started'),
  completed('completed'),
  dismissed('dismissed');

  const RecommendationEventKind(this.dbValue);

  final String dbValue;
}

/// Local-only log of the smart recommendation lifecycle: shown -> started ->
/// completed, or shown -> dismissed.
///
/// The rows stay on this device. They hold ids, rank, a reason code, the
/// persona name and an algorithm tag - never a lesson name, a note or the
/// Persian explanation - so a stored row cannot carry free text. Writes are
/// serialized and checked against the existing rows for the lesson and local
/// day, so one exposure can produce each outcome at most once. Logging obeys
/// the opt-out preference and is pruned to [retentionDays] on every write.
class RecommendationEventService {
  RecommendationEventService({
    required Database db,
    DateTime Function()? clock,
  })  : _db = db,
        _now = clock ?? DateTime.now;

  static const int retentionDays = 90;

  /// How long a dismissal keeps demoting its lesson. A dismissal today counts
  /// 1, one [feedbackWindowDays] old counts 0, and the weight falls linearly
  /// in between; an older dismissal no longer changes the ranking.
  static const int feedbackWindowDays = 30;
  static const String table = 'recommendation_events';
  static const String enabledKey = 'recommendation_events_enabled';

  /// The algorithm tag stored on new rows. v2 is the ranking that reads the
  /// local dismiss feedback through [dismissalPenalties].
  static const String algorithmVersion = 'smart-recommender-v2';

  final Database _db;
  final DateTime Function() _now;
  Future<void> _serial = Future<void>.value();

  /// Opt-out preference. Missing means on; a preferences failure is logged and
  /// treated as off so a broken read cannot silently keep logging.
  Future<bool> loadEnabled() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      return preferences.getBool(enabledKey) ?? true;
    } catch (error) {
      AppLogger.instance.warning(
        'Reading the recommendation log preference failed',
        error: error,
      );
      return false;
    }
  }

  Future<void> setEnabled(bool enabled) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(enabledKey, enabled);
  }

  /// Logs the top suggestion once for this lesson on the local day. A lesson
  /// that already has any event today is not shown again.
  Future<bool> recordShown({
    required int lessonId,
    required int rank,
    required String reason,
    String? persona,
  }) =>
      _write(() async {
        final now = _now();
        final current = await _eventsOnDay(lessonId, now);
        if (current.isNotEmpty) return false;
        await _insert(
          kind: RecommendationEventKind.shown,
          at: now,
          lessonId: lessonId,
          rank: rank,
          reason: reason,
          persona: persona,
        );
        return true;
      });

  /// Only a shown suggestion can be started, and only once.
  Future<bool> recordStarted(int lessonId) => _write(() async {
        final now = _now();
        final current = await _eventsOnDay(lessonId, now);
        final shown = _shownRow(current);
        if (shown == null || current.any((row) => row['kind'] != 'shown')) {
          return false;
        }
        await _insertFromShown(
          kind: RecommendationEventKind.started,
          at: now,
          lessonId: lessonId,
          shown: shown,
        );
        return true;
      });

  /// Only a started suggestion can be completed, and only once.
  Future<bool> recordCompleted(int lessonId) => _write(() async {
        final now = _now();
        final current = await _eventsOnDay(lessonId, now);
        Map<String, Object?>? started;
        for (final row in current) {
          if (row['kind'] == RecommendationEventKind.started.dbValue) {
            started = row;
            break;
          }
        }
        if (started == null) return false;
        if (current.any(
          (row) =>
              row['kind'] == RecommendationEventKind.completed.dbValue ||
              row['kind'] == RecommendationEventKind.dismissed.dbValue,
        )) {
          return false;
        }
        await _insertFromRow(
          kind: RecommendationEventKind.completed,
          at: now,
          lessonId: lessonId,
          source: started,
        );
        return true;
      });

  /// Only a shown suggestion that has not been started or resolved can be
  /// dismissed.
  Future<bool> recordDismissed(int lessonId) => _write(() async {
        final now = _now();
        final current = await _eventsOnDay(lessonId, now);
        final shown = _shownRow(current);
        if (shown == null || current.any((row) => row['kind'] != 'shown')) {
          return false;
        }
        await _insertFromShown(
          kind: RecommendationEventKind.dismissed,
          at: now,
          lessonId: lessonId,
          shown: shown,
        );
        return true;
      });

  /// Lessons whose top suggestion was dismissed on [day]'s local calendar.
  /// Empty when the table cannot be read, so the page still renders.
  Future<Set<int>> dismissedLessonIdsOn(DateTime day) async {
    try {
      await _serial;
      final dayStart = localMidnight(day);
      final rows = await _db.query(
        table,
        columns: const ['lesson_id'],
        where: 'kind = ? AND lesson_id IS NOT NULL '
            'AND occurred_at >= ? AND occurred_at < ?',
        whereArgs: [
          RecommendationEventKind.dismissed.dbValue,
          _iso(dayStart),
          _iso(addLocalDays(dayStart, 1)),
        ],
      );
      return {
        for (final row in rows) row['lesson_id']! as int,
      };
    } catch (error) {
      AppLogger.instance.warning(
        'Reading dismissed recommendations failed',
        error: error,
      );
      return <int>{};
    }
  }

  /// Per-lesson demotion weights in `[0, 1]` from recent dismissals: the sum
  /// of linearly decaying weights, clamped to 1 per lesson. Empty when logging
  /// is off (an opt-out also stops the ranking from reading old rows) or when
  /// the table cannot be read, so ranking never fails on this input.
  Future<Map<int, double>> dismissalPenalties({DateTime? now}) async {
    try {
      await _serial;
      if (!await loadEnabled()) return const <int, double>{};
      final reference = now ?? _now();
      final cutoff =
          reference.subtract(const Duration(days: feedbackWindowDays));
      final rows = await _db.query(
        table,
        columns: const ['lesson_id', 'occurred_at'],
        where: 'kind = ? AND lesson_id IS NOT NULL AND occurred_at >= ?',
        whereArgs: [
          RecommendationEventKind.dismissed.dbValue,
          _iso(cutoff),
        ],
      );
      final sums = <int, double>{};
      for (final row in rows) {
        final at = DateTime.tryParse(row['occurred_at'] as String? ?? '');
        final lessonId = row['lesson_id'] as int?;
        if (at == null || lessonId == null) continue;
        final ageDays =
            reference.toUtc().difference(at.toUtc()).inMinutes / (24 * 60);
        final weight = (1 - ageDays / feedbackWindowDays).clamp(0.0, 1.0);
        if (weight <= 0) continue;
        sums[lessonId] = (sums[lessonId] ?? 0) + weight;
      }
      return {
        for (final entry in sums.entries)
          entry.key: entry.value.clamp(0.0, 1.0).toDouble(),
      };
    } catch (error) {
      AppLogger.instance.warning(
        'Reading recommendation dismiss feedback failed',
        error: error,
      );
      return const <int, double>{};
    }
  }

  /// Acceptance over the retention window with `shown` as the exposure
  /// denominator. Rates stay null until at least one suggestion was shown.
  Future<RecommendationAcceptance> acceptance() async {
    try {
      await _serial;
      final cutoff =
          _now().toUtc().subtract(const Duration(days: retentionDays));
      final rows = await _db.rawQuery(
        'SELECT kind, COUNT(*) AS c FROM $table WHERE occurred_at >= ? '
        'GROUP BY kind',
        [_iso(cutoff)],
      );
      int count(RecommendationEventKind kind) {
        for (final row in rows) {
          if (row['kind'] == kind.dbValue) return (row['c'] as num).toInt();
        }
        return 0;
      }

      return RecommendationAcceptance(
        shown: count(RecommendationEventKind.shown),
        started: count(RecommendationEventKind.started),
        completed: count(RecommendationEventKind.completed),
        dismissed: count(RecommendationEventKind.dismissed),
      );
    } catch (error) {
      AppLogger.instance.warning(
        'Reading recommendation acceptance failed',
        error: error,
      );
      return RecommendationAcceptance.empty;
    }
  }

  Future<bool> _write(Future<bool> Function() action) {
    final completer = Completer<bool>();
    _serial = _serial.then((_) async {
      try {
        if (!await loadEnabled()) {
          completer.complete(false);
          return;
        }
        await _pruneExpired();
        completer.complete(await action());
      } catch (error, stackTrace) {
        AppLogger.instance.warning(
          'Recording a recommendation event failed',
          error: error,
        );
        AppLogger.instance.debug(stackTrace.toString());
        completer.complete(false);
      }
    });
    return completer.future;
  }

  Future<void> _pruneExpired() async {
    final cutoff = _now().toUtc().subtract(const Duration(days: retentionDays));
    await _db.delete(
      table,
      where: 'occurred_at < ?',
      whereArgs: [_iso(cutoff)],
    );
  }

  Future<List<Map<String, Object?>>> _eventsOnDay(
    int lessonId,
    DateTime now,
  ) {
    final dayStart = localMidnight(now);
    return _db.query(
      table,
      where: 'lesson_id = ? AND occurred_at >= ? AND occurred_at < ?',
      whereArgs: [
        lessonId,
        _iso(dayStart),
        _iso(addLocalDays(dayStart, 1)),
      ],
      orderBy: 'event_id ASC',
    );
  }

  Map<String, Object?>? _shownRow(List<Map<String, Object?>> rows) {
    for (final row in rows) {
      if (row['kind'] == RecommendationEventKind.shown.dbValue) return row;
    }
    return null;
  }

  Future<void> _insert({
    required RecommendationEventKind kind,
    required DateTime at,
    required int lessonId,
    int? rank,
    String? reason,
    String? persona,
    String? algorithm,
  }) async {
    final timestamp = _iso(at);
    await _db.insert(table, {
      'occurred_at': timestamp,
      'kind': kind.dbValue,
      'lesson_id': lessonId,
      'rank': rank,
      'reason': reason,
      'persona': persona,
      'algorithm_version': algorithm ?? algorithmVersion,
      'created_at': timestamp,
    });
  }

  Future<void> _insertFromShown({
    required RecommendationEventKind kind,
    required DateTime at,
    required int lessonId,
    required Map<String, Object?> shown,
  }) =>
      _insertFromRow(
        kind: kind,
        at: at,
        lessonId: lessonId,
        source: shown,
      );

  Future<void> _insertFromRow({
    required RecommendationEventKind kind,
    required DateTime at,
    required int lessonId,
    required Map<String, Object?> source,
  }) =>
      _insert(
        kind: kind,
        at: at,
        lessonId: lessonId,
        rank: source['rank'] as int?,
        reason: source['reason'] as String?,
        persona: source['persona'] as String?,
        algorithm: source['algorithm_version'] as String?,
      );

  /// UTC ISO-8601 at millisecond precision, so string range comparisons stay
  /// exact regardless of whether a timestamp has microseconds.
  static String _iso(DateTime time) => DateTime.fromMillisecondsSinceEpoch(
        time.toUtc().millisecondsSinceEpoch,
        isUtc: true,
      ).toIso8601String();
}
