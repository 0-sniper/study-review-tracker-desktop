import '../models/due_review.dart';
import '../models/lesson.dart';
import '../models/review_session.dart';

/// Builds an inspectable spaced-review plan from recorded sessions.
class ReviewScheduleService {
  const ReviewScheduleService();

  /// Builds one next-review item for every checked recorded session.
  ///
  /// This is intentionally session-level, not lesson-level: the product
  /// requirement is to show every explicitly selected review session for the
  /// selected lesson, preserving its original title and allowing that exact
  /// session to be removed from the plan. An unchecked session and a lesson
  /// with no checked sessions must not create a queue item.
  ///
  /// Each item keeps the source session title and ID, so the queue can open or
  /// remove the exact session rather than collapsing a lesson into one row.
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
      for (var index = 0; index < ordered.length; index++) {
        final session = ordered[index];
        final completedAt = DateTime.tryParse(session.endTime);
        if (completedAt == null) continue;
        final interval =
            safeIntervals[index.clamp(0, safeIntervals.length - 1)];
        plan.add(
          DueReview(
            lesson: lesson,
            dueAt: completedAt.add(Duration(days: interval)),
            sessionId: session.sessionId,
            title: session.notes,
            lastReviewed: completedAt,
            reviewCount: index + 1,
          ),
        );
      }
    }

    plan.sort((a, b) => a.dueAt.compareTo(b.dueAt));
    return plan;
  }

  /// Preserves the existing due-only API for other callers.
  List<DueReview> buildQueue({
    required List<Lesson> lessons,
    required List<ReviewSession> sessions,
    List<int> intervalsDays = const [1, 3, 7, 14, 30],
    DateTime? now,
  }) {
    final referenceTime = now ?? DateTime.now();
    return buildSchedule(
      lessons: lessons,
      sessions: sessions,
      intervalsDays: intervalsDays,
    ).where((review) => !review.dueAt.isAfter(referenceTime)).toList();
  }
}
