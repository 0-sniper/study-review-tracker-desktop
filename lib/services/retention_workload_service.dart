import 'dart:math' as math;

import '../models/due_review.dart';
import 'adaptive_memory_service.dart';

/// The estimated review load for one retention target.
class RetentionWorkload {
  const RetentionWorkload({
    required this.horizonDays,
    required this.reviews,
    required this.averageSessionMinutes,
  });

  final int horizonDays;
  final int reviews;
  final double averageSessionMinutes;

  double get reviewsPerDay => horizonDays <= 0 ? 0 : reviews / horizonDays;

  double get minutesPerDay => reviewsPerDay * averageSessionMinutes;
}

/// Estimates how many scheduled reviews fall in the next [horizonDays] if the
/// FSRS target retention moves from [currentRetention] to
/// [candidateRetention].
///
/// This is a preview, not a reschedule: [DueReview.intervalDays] is the
/// interval the current plan already produced. For FSRS-rated items the
/// interval scales with the retention curve
/// `I(r) = S / factor * (r^(1/decay) - 1)`. Stability and the curve constant
/// cancel, so the ratio below depends only on the two targets. Legacy items,
/// and items whose interval source is unknown, keep their current interval -
/// they have no retention curve to move.
class RetentionWorkloadService {
  const RetentionWorkloadService();

  static const int defaultHorizonDays = 7;
  static const double minimumTargetRetention = 0.70;
  static const double maximumTargetRetention = 0.97;

  RetentionWorkload estimate({
    required List<DueReview> schedule,
    required double currentRetention,
    required double candidateRetention,
    required DateTime now,
    required double averageSessionMinutes,
    int horizonDays = defaultHorizonDays,
  }) {
    final current = _sanitize(currentRetention);
    final candidate = _sanitize(candidateRetention);
    final horizon = horizonDays < 1 ? 1 : horizonDays;
    final end = now.add(Duration(days: horizon));
    var reviews = 0;

    for (final item in schedule) {
      final interval = item.intervalDays;
      if (interval == null || interval < 1) continue;
      final projected = item.intervalSource == AdaptiveIntervalSource.rated
          ? math.max(1, (interval * _intervalRatio(current, candidate)).round())
          : interval;
      final due = item.lastReviewed != null
          ? item.lastReviewed!.add(Duration(days: projected))
          : item.dueAt.add(Duration(days: projected - interval));
      if (!due.isAfter(end)) reviews++;
    }

    return RetentionWorkload(
      horizonDays: horizon,
      reviews: reviews,
      averageSessionMinutes:
          averageSessionMinutes.isFinite && averageSessionMinutes > 0
              ? averageSessionMinutes
              : 0,
    );
  }

  double _sanitize(double value) {
    if (!value.isFinite) return 0.90;
    return value
        .clamp(minimumTargetRetention, maximumTargetRetention)
        .toDouble();
  }

  double _intervalRatio(double current, double candidate) {
    final currentCurve = _curve(current);
    if (currentCurve <= 0) return 1;
    return _curve(candidate) / currentCurve;
  }

  /// `r^(1/decay) - 1` with FSRS-5's decay of -0.5, i.e. `r^-2 - 1`.
  double _curve(double retention) => (math.pow(retention, -2.0) - 1).toDouble();
}
