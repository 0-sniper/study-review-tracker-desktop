import '../models/due_review.dart';
import '../models/lesson.dart';
import '../models/statistics.dart';

/// Builds an inspectable spaced-review plan from recorded sessions.
class ReviewScheduleService {
  const ReviewScheduleService();

  /// Builds the complete plan from lessons that have at least one recorded
  /// review session, including reviews scheduled for later.
  /// The final interval is reused after the last configured stage.
  List<DueReview> buildSchedule({
    required List<Lesson> lessons,
    required Map<int, LessonStats> statsByLessonId,
    required List<int> intervalsDays,
  }) {
    final safeIntervals = intervalsDays.isEmpty ? <int>[1] : intervalsDays;
    final plan = <DueReview>[];

    for (final lesson in lessons) {
      final lessonId = lesson.lessonId;
      if (lessonId == null) continue;

      final stats = statsByLessonId[lessonId];
      final reviewCount = stats?.reviewCount ?? 0;
      // A lesson is not due for spaced review until the user records its
      // first completed session. Creating a lesson alone must not create a
      // false "first review" item in the queue.
      if (reviewCount == 0) continue;
      final lastReviewed = stats?.lastReviewed == null
          ? null
          : DateTime.tryParse(stats!.lastReviewed!);
      final dueAt = _dueAt(
        lesson: lesson,
        reviewCount: reviewCount,
        lastReviewed: lastReviewed,
        intervalsDays: safeIntervals,
      );

      plan.add(
        DueReview(
          lesson: lesson,
          dueAt: dueAt,
          lastReviewed: lastReviewed,
          reviewCount: reviewCount,
        ),
      );
    }

    plan.sort((a, b) => a.dueAt.compareTo(b.dueAt));
    return plan;
  }

  /// Preserves the existing due-only API for other callers.
  List<DueReview> buildQueue({
    required List<Lesson> lessons,
    required Map<int, LessonStats> statsByLessonId,
    List<int> intervalsDays = const [1, 3, 7, 14, 30],
    DateTime? now,
  }) {
    final referenceTime = now ?? DateTime.now();
    return buildSchedule(
      lessons: lessons,
      statsByLessonId: statsByLessonId,
      intervalsDays: intervalsDays,
    ).where((review) => !review.dueAt.isAfter(referenceTime)).toList();
  }

  DateTime _dueAt({
    required Lesson lesson,
    required int reviewCount,
    required DateTime? lastReviewed,
    required List<int> intervalsDays,
  }) {
    if (reviewCount == 0 || lastReviewed == null) {
      return DateTime.parse(lesson.createdAt);
    }

    final intervalIndex = (reviewCount - 1).clamp(0, intervalsDays.length - 1);
    return lastReviewed.add(Duration(days: intervalsDays[intervalIndex]));
  }
}
