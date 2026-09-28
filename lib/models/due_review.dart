import 'lesson.dart';
import '../services/adaptive_memory_service.dart';

/// A single due review item: one flagged session on its own chain link.
///
/// With the per-session chain model there is one of these per flagged
/// session (not one per lesson): anchored to that session's explicit
/// [reviewCount] round, carrying the session's identity so the queue can
/// complete or remove the exact row. Checking off round k records round
/// k + 1, so an overdue debt is never swallowed by newer reviews.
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
