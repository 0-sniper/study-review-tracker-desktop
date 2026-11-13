import 'dart:math' as math;

import '../models/due_review.dart';
import 'adaptive_memory_service.dart';

/// The estimated review load for one retention target.
class RetentionWorkload {
  const RetentionWorkload({
    required this.horizonDays,
    required this.reviews,
    required this.baselineReviews,
    required this.fixedReviews,
    required this.averageSessionMinutes,
  });

  final int horizonDays;

  /// Reviews inside the horizon at the candidate target.
  final int reviews;

  /// Reviews inside the horizon at the current target - the plan as built.
  final int baselineReviews;

  /// Of [reviews], the ones whose interval does not move with the target.
  /// Legacy ease items have no retention curve, so their load is fixed.
  final int fixedReviews;

  final double averageSessionMinutes;

  /// Candidate minus current. Positive means the target adds reviews.
  int get reviewDelta => reviews - baselineReviews;

  double get reviewsPerDay => horizonDays <= 0 ? 0 : reviews / horizonDays;

  double get minutesPerDay => reviewsPerDay * averageSessionMinutes;
}

/// Estimates how many scheduled reviews fall in the next [horizonDays] if the
/// FSRS target retention moves from [currentRetention] to
/// [candidateRetention].
///
/// This is a preview, not a reschedule: [DueReview.intervalDays] is the
/// interval the current plan already produced. For FSRS items the projection
/// must start from [DueReview.unclampedIntervalDays] and then be clamped with
/// the scheduler's own `[0.25x, 4x]` base bounds; scaling the already-clamped
/// interval would predict due dates the scheduler can never produce. The
/// retention curve is `I(r) = S / factor * (r^(1/decay) - 1)`. Stability and
/// the curve constant cancel, so the ratio below depends only on the two
/// targets. Legacy items, and items without a raw FSRS projection, keep their
/// current interval - they have no retention curve to move.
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
    final ratio = _intervalRatio(current, candidate);
    var reviews = 0;
    var baselineReviews = 0;
    var fixedReviews = 0;

    for (final item in schedule) {
      final interval = item.intervalDays;
      if (interval == null || interval < 1) continue;
      final base = item.baseIntervalDays;
      final raw = item.unclampedIntervalDays;
      final movable = base != null && base > 0 && raw != null;
      final projected = movable ? _clampProjection(raw, base, ratio) : interval;

      if (!item.dueAt.isAfter(end)) baselineReviews++;

      final due = item.lastReviewed != null
          ? item.lastReviewed!.add(Duration(days: projected))
          : item.dueAt.add(Duration(days: projected - interval));
      if (!due.isAfter(end)) {
        reviews++;
        if (!movable) fixedReviews++;
      }
    }

    return RetentionWorkload(
      horizonDays: horizon,
      reviews: reviews,
      baselineReviews: baselineReviews,
      fixedReviews: fixedReviews,
      averageSessionMinutes:
          averageSessionMinutes.isFinite && averageSessionMinutes > 0
              ? averageSessionMinutes
              : 0,
    );
  }

  /// The FSRS projection for the candidate target, clamped exactly like
  /// `AdaptiveMemoryService._nextIntervalFSRS`: round the raw projection, then
  /// hold it inside the scheduler's base bounds.
  int _clampProjection(int raw, int base, double ratio) {
    final projected = (raw * ratio).round();
    final lo = (base * AdaptiveMemoryService.minIntervalScale).round();
    final hi = (base * AdaptiveMemoryService.maxIntervalScale).round();
    return math.max(1, math.min(hi, math.max(lo, projected)));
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
