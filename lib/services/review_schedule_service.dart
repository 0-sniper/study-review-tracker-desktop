import '../models/due_review.dart';
import '../models/lesson.dart';
import '../models/review_session.dart';
import 'adaptive_memory_service.dart';

/// Builds an inspectable spaced-review plan from recorded sessions.
///
/// The plan is **per lesson, not per session**: each lesson contributes at
/// most ONE active item, anchored to its most recent flagged session. That is
/// the replacement model - reviewing a lesson replaces its old queue item
/// with the next due date instead of stacking a new row beside the stale one.
/// (The previous per-session plan kept an item for every flagged session
/// forever, so the row the user just reviewed from stayed behind as an
/// "overdue" entry and the queue grew without bound as history grew.)
///
/// Session identity is still preserved on the item ([DueReview.sessionId] is
/// the lesson's latest flagged session), so the queue can open or remove the
/// exact row behind it.
class ReviewScheduleService {
  const ReviewScheduleService({AdaptiveMemoryService? adaptiveMemoryService})
      : adaptiveMemoryService =
            adaptiveMemoryService ?? const AdaptiveMemoryService();

  /// Adapts each lesson's interval from its ratings / real review gaps,
  /// seeded by [intervalsDays]. Exposed for tests that want to observe the
  /// handoff; callers never need to touch it.
  final AdaptiveMemoryService adaptiveMemoryService;

  /// Builds one next-review item per lesson from its latest flagged session.
  ///
  /// A lesson with no flagged sessions produces no item (an unchecked
  /// session must not create a queue entry). Each item's due date is the
  /// end of the lesson's latest flagged session plus the adaptive interval
  /// for the round that next review would be.
  List<DueReview> buildSchedule({
    required List<Lesson> lessons,
    required List<ReviewSession> sessions,
    required List<int> intervalsDays,
  }) {
    final safeIntervals = intervalsDays.isEmpty ? <int>[1] : intervalsDays;
    final lessonsById = {
      for (final lesson in lessons)
        if (lesson.lessonId != null) lesson.lessonId!: lesson,
    };
    final sessionsByLesson = <int, List<ReviewSession>>{};
    for (final session in sessions) {
      if (!session.countsAsReview) continue;
      if (session.sessionId == null) continue;
      if (!lessonsById.containsKey(session.lessonId)) continue;
      sessionsByLesson.putIfAbsent(session.lessonId, () => []).add(session);
    }

    final plan = <DueReview>[];
    for (final entry in sessionsByLesson.entries) {
      final lesson = lessonsById[entry.key]!;
      final ordered = [...entry.value]
        ..sort((a, b) => a.endTime.compareTo(b.endTime));

      // The plan item rides on the LATEST flagged session. Everything older
      // is history that has already been reviewed - it must not resurrect a
      // stale queue row.
      var latest = ordered.last;
      var latestEnd = DateTime.tryParse(latest.endTime);
      for (final session in ordered.reversed) {
        final end = DateTime.tryParse(session.endTime);
        if (end == null) continue;
        latest = session;
        latestEnd = end;
        break;
      }
      if (latestEnd == null) continue;

      final interval = adaptiveMemoryService.nextInterval(
        flaggedSessions: ordered,
        baseIntervalsDays: safeIntervals,
        nextIndex: ordered.length,
      );
      plan.add(
        DueReview(
          lesson: lesson,
          dueAt: latestEnd.add(Duration(days: interval.intervalDays)),
          sessionId: latest.sessionId,
          title: latest.notes,
          lastReviewed: latestEnd,
          reviewCount: ordered.length,
          intervalDays: interval.intervalDays,
          intervalSource: interval.source,
        ),
      );
    }

    plan.sort((a, b) => a.dueAt.compareTo(b.dueAt));
    return plan;
  }

  /// Convenience view of the plan filtered to items due at or before
  /// [referenceTime] - what the UI used to call "the queue".
  List<DueReview> dueItems({
    required List<DueReview> schedule,
    DateTime? now,
  }) {
    final referenceTime = now ?? DateTime.now();
    return schedule
        .where((review) => !review.dueAt.isAfter(referenceTime))
        .toList();
  }
}
