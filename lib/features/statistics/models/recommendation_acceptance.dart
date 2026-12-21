/// Counts from the local recommendation-event log over its retention window.
///
/// Acceptance is reported against recorded exposures (`shown`), never against
/// sessions or study outcomes. It says how often a shown suggestion was acted
/// on, not whether acting on it improved learning.
class RecommendationAcceptance {
  const RecommendationAcceptance({
    required this.shown,
    required this.started,
    required this.completed,
    required this.dismissed,
  });

  static const RecommendationAcceptance empty = RecommendationAcceptance(
    shown: 0,
    started: 0,
    completed: 0,
    dismissed: 0,
  );

  final int shown;
  final int started;
  final int completed;
  final int dismissed;

  /// Started suggestions per shown suggestion, or null when nothing was shown
  /// yet - an empty denominator is not a zero rate.
  double? get startRate => shown == 0 ? null : started / shown;

  /// Completed suggestions per shown suggestion, or null when nothing was
  /// shown yet.
  double? get completionRate => shown == 0 ? null : completed / shown;

  /// Dismissed suggestions per shown suggestion, or null when nothing was
  /// shown yet.
  double? get dismissRate => shown == 0 ? null : dismissed / shown;

  @override
  bool operator ==(Object other) =>
      other is RecommendationAcceptance &&
      other.shown == shown &&
      other.started == started &&
      other.completed == completed &&
      other.dismissed == dismissed;

  @override
  int get hashCode => Object.hash(shown, started, completed, dismissed);

  @override
  String toString() =>
      'RecommendationAcceptance(shown: $shown, started: $started, '
      'completed: $completed, dismissed: $dismissed)';
}
