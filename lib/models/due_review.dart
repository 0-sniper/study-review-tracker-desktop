import 'lesson.dart';

/// A lesson recommended for review, calculated from its existing review history.
class DueReview {
  const DueReview({
    required this.lesson,
    required this.dueAt,
    required this.reviewCount,
    this.lastReviewed,
  });

  final Lesson lesson;
  final DateTime dueAt;
  final DateTime? lastReviewed;
  final int reviewCount;

  bool get isFirstReview => reviewCount == 0;

  bool get isOverdue => DateTime.now().isAfter(dueAt);
}
