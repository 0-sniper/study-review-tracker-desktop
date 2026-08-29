import 'lesson.dart';

/// A lesson recommended for review, calculated from its existing review history.
class DueReview {
  const DueReview({
    required this.lesson,
    required this.dueAt,
    required this.reviewCount,
    this.sessionId,
    this.title,
    this.lastReviewed,
  });

  final Lesson lesson;
  final DateTime dueAt;
  final int? sessionId;
  final String? title;
  final DateTime? lastReviewed;
  final int reviewCount;

  bool get isFirstReview => reviewCount == 0;

  bool get isOverdue => DateTime.now().isAfter(dueAt);
}
