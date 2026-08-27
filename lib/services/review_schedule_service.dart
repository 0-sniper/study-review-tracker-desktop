import '../models/due_review.dart';
import '../models/lesson.dart';
import '../models/statistics.dart';

/// Builds a simple, inspectable spaced-review queue from recorded sessions.
class ReviewScheduleService {
  const ReviewScheduleService();

  /// The gap after each completed review. The final interval is reused for
  /// later reviews until adaptive scheduling data is introduced.
  static const _reviewIntervals = <Duration>[
    Duration(days: 1),
    Duration(days: 3),
    Duration(days: 7),
    Duration(days: 14),
    Duration(days: 30),
  ];

  List<DueReview> buildQueue({
    required List<Lesson> lessons,
    required Map<int, LessonStats> statsByLessonId,
    DateTime? now,
  }) {
    final referenceTime = now ?? DateTime.now();
    final queue = <DueReview>[];

    for (final lesson in lessons) {
      final lessonId = lesson.lessonId;
      if (lessonId == null) continue;

      final stats = statsByLessonId[lessonId];
      final reviewCount = stats?.reviewCount ?? 0;
      final lastReviewed = stats?.lastReviewed == null
          ? null
          : DateTime.parse(stats!.lastReviewed!);
      final dueAt = _dueAt(
        lesson: lesson,
        reviewCount: reviewCount,
        lastReviewed: lastReviewed,
      );

      if (!dueAt.isAfter(referenceTime)) {
        queue.add(
          DueReview(
            lesson: lesson,
            dueAt: dueAt,
            lastReviewed: lastReviewed,
            reviewCount: reviewCount,
          ),
        );
      }
    }

    queue.sort((a, b) => a.dueAt.compareTo(b.dueAt));
    return queue;
  }

  DateTime _dueAt({
    required Lesson lesson,
    required int reviewCount,
    required DateTime? lastReviewed,
  }) {
    if (reviewCount == 0 || lastReviewed == null) {
      return DateTime.parse(lesson.createdAt);
    }

    final intervalIndex =
        (reviewCount - 1).clamp(0, _reviewIntervals.length - 1);
    return lastReviewed.add(_reviewIntervals[intervalIndex]);
  }
}
