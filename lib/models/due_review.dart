import 'lesson.dart';
import '../services/adaptive_memory_service.dart';

/// A lesson recommended for review, calculated from its existing review history.
///
/// With the per-lesson replacement model there is exactly one of these per
/// lesson: anchored to the lesson's latest flagged session, carrying that
/// session's identity so the queue can open or remove the exact row.
class DueReview {
  const DueReview({
    required this.lesson,
    required this.dueAt,
    required this.reviewCount,
    this.sessionId,
    this.title,
    this.lastReviewed,
    this.intervalDays,
    this.intervalSource,
  });

  final Lesson lesson;
  final DateTime dueAt;
  final int? sessionId;
  final String? title;
  final DateTime? lastReviewed;
  final int reviewCount;

  /// The adaptive interval (in days) that produced [dueAt], when the plan was
  /// built with the adaptive service. Null in hand-built test fixtures.
  final int? intervalDays;

  /// Where [intervalDays] came from - see [AdaptiveIntervalSource].
  final AdaptiveIntervalSource? intervalSource;
}
