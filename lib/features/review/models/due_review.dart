import '../../../shared/models/lesson.dart';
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
    this.unclampedIntervalDays,
    this.baseIntervalDays,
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

  /// The FSRS projection before the scheduler clamped it into
  /// [0.25x, 4x] of [baseIntervalDays]. Only the FSRS path sets this; legacy
  /// items and hand-built fixtures leave it null.
  ///
  /// The workload preview needs the raw projection: scaling the clamped
  /// interval would invent due dates the scheduler cannot produce.
  final int? unclampedIntervalDays;

  /// The base interval (seed) the scheduler clamped against, or null when
  /// [intervalDays] did not come from the FSRS retention curve.
  final int? baseIntervalDays;

  /// Where [intervalDays] came from - see [AdaptiveIntervalSource].
  final AdaptiveIntervalSource? intervalSource;
}
