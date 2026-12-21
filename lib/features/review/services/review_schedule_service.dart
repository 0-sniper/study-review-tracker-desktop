import '../models/due_review.dart';
import '../../../shared/models/lesson.dart';
import '../../../shared/models/review_session.dart';
import './adaptive_memory_service.dart';
import './chain_rounds.dart';

/// Builds an inspectable spaced-review plan from recorded sessions.
///
/// The plan is **per session, chained by round**: every flagged session
/// carries its own explicit chain link ([ReviewSession.reviewRound]), and
/// each link produces exactly one queue item - due at the session's end
/// plus the adaptive interval for its round. An overdue debt is therefore
/// never swallowed by newer reviews of the same lesson: it stays in the
/// queue until it is checked off (which unflags it) or removed, and checking
/// it off records round r+1, so the next item always follows the configured
/// schedule instead of jumping positionally.
///
/// Sessions without a round (synced from older clients) continue their
/// lesson's chain after the highest explicit round, oldest first - old
/// unreviewed material surfaces as overdue rather than queuing at "round
/// null".
class ReviewScheduleService {
  const ReviewScheduleService({AdaptiveMemoryService? adaptiveMemoryService})
      : adaptiveMemoryService =
            adaptiveMemoryService ?? const AdaptiveMemoryService();

  /// Adapts each lesson's interval from its ratings / real review gaps,
  /// seeded by [intervalsDays]. Exposed for tests that want to observe the
  /// handoff; callers never need to touch it.
  final AdaptiveMemoryService adaptiveMemoryService;

  /// Builds one queue item per flagged session, each on its own chain link.
  ///
  /// A lesson with no flagged sessions produces no item (an unchecked
  /// session must not create a queue entry). Each item's due date is the
  /// session's end plus the adaptive interval for its round; the ease model
  /// only ever sees the history up to and including that session, so an
  /// old debt is judged by what was known when it came due - never by
  /// reviews recorded after it.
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

      // One shared rule (see assignChainRounds): explicit rounds stand,
      // round-less rows continue after the highest explicit round. Computed
      // once over the FULL history so every prefix agrees about a session's
      // link - deriving it per prefix inverted old round-less debts.
      final rounds = assignChainRounds(ordered);

      // One pass over the lesson, not one replay per session: the adaptive
      // service used to be asked per prefix, so the lesson's whole rated
      // history was replayed once for every review in it. The batch call is
      // pinned to the per-prefix result index by index.
      final intervals = adaptiveMemoryService.intervalsForHistory(
        flaggedSessions: ordered,
        baseIntervalsDays: safeIntervals,
        rounds: rounds,
        // The calibration's per-lesson model (when this lesson owns one)
        // is resolved inside the adaptive service; unlisted lessons run
        // the aggregate fit exactly as they always have.
        lessonId: entry.key,
      );

      for (var index = 0; index < ordered.length; index++) {
        final session = ordered[index];
        final completedAt = DateTime.tryParse(session.endTime);
        if (completedAt == null) continue;
        final interval = intervals[index];
        plan.add(
          DueReview(
            lesson: lesson,
            dueAt: completedAt.add(Duration(days: interval.intervalDays)),
            sessionId: session.sessionId,
            title: session.notes,
            lastReviewed: completedAt,
            reviewCount: rounds[index],
            intervalDays: interval.intervalDays,
            unclampedIntervalDays: interval.unclampedIntervalDays,
            baseIntervalDays: interval.baseIntervalDays,
            intervalSource: interval.source,
          ),
        );
      }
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
