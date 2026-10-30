// Backtest FSRS predictions against actual recall outcomes.
//
// Replays the user's graded history through FSRS (both default and calibrated
// parameters) and compares the predicted retrievabilities against the actual
// recall grades the user reported. Produces accuracy, log-loss and Brier
// metrics for display in the UI.
//
// This is separate from the optimizer's own validation: [FsrsCalibration]
// reports held-out performance during parameter search, while this service
// measures performance on a sliding window of recent reviews for user-facing
// diagnostics.

import 'dart:math' as math;

import '../models/backtest_result.dart';
import '../models/review_session.dart';
import 'fsrs.dart';
import 'fsrs_replay.dart';

class FsrsBacktestService {
  const FsrsBacktestService();

  /// Run a backtest on recent graded reviews.
  ///
  /// [sessions] should be graded reviews (quality != null) for one or more
  /// lessons. Input order does not matter: the window anchor is the latest
  /// review time across all sessions and each lesson's chain is replayed in
  /// [ReviewSession.endTime] order regardless of how the caller received the
  /// rows from the database.
  ///
  /// Returns [BacktestResult.empty] if there are no graded reviews in the
  /// window.
  BacktestResult runBacktest({
    required List<ReviewSession> sessions,
    required FSRSParameters defaultParams,
    required FSRSParameters calibratedParams,
    int windowDays = 30,
  }) {
    // Keep only rows the replay can actually read: a usable recall grade
    // (exactly what the optimizer fits on) and a parseable completion time.
    // A malformed timestamp or an out-of-range quality must never abort the
    // whole backtest - those rows simply cannot grade recall.
    final valid = <({ReviewSession session, DateTime end})>[];
    for (final s in sessions) {
      if (FSRSGrade.fromQuality(s.quality) == null) continue;
      final end = DateTime.tryParse(s.endTime);
      if (end == null) continue;
      valid.add((session: s, end: end));
    }

    if (valid.isEmpty) {
      return BacktestResult.empty;
    }

    // Anchor the window on the most recent review, not the last list
    // element: the repository's ORDER BY is a courtesy, not a contract the
    // service may rely on.
    var lastReview = valid.first.end;
    for (final v in valid) {
      if (v.end.isAfter(lastReview)) lastReview = v.end;
    }
    final windowStart = lastReview.subtract(Duration(days: windowDays));
    bool inWindow(DateTime end) => end.isAfter(windowStart);

    if (!valid.any((v) => inWindow(v.end))) {
      return BacktestResult.empty;
    }

    // Replay through both parameter sets.
    final defaultMetrics = _computeMetrics(
      valid: valid,
      inWindow: inWindow,
      params: defaultParams,
    );

    final calibratedMetrics = _computeMetrics(
      valid: valid,
      inWindow: inWindow,
      params: calibratedParams,
    );

    return BacktestResult(
      totalReviews: defaultMetrics.scored,
      defaultPredictedCorrect: defaultMetrics.expectedCorrect,
      calibratedPredictedCorrect: calibratedMetrics.expectedCorrect,
      actualCorrect: defaultMetrics.actualCorrect,
      defaultLogLoss: defaultMetrics.logLoss,
      calibratedLogLoss: calibratedMetrics.logLoss,
      defaultBrier: defaultMetrics.brier,
      calibratedBrier: calibratedMetrics.brier,
      windowDays: windowDays,
    );
  }

  /// Compute accuracy metrics for one parameter set.
  _Metrics _computeMetrics({
    required List<({ReviewSession session, DateTime end})> valid,
    required bool Function(DateTime) inWindow,
    required FSRSParameters params,
  }) {
    final fsrs = FSRS(params);
    var scored = 0;
    var actualCorrect = 0;
    var expectedCorrect = 0.0;
    var logLossSum = 0.0;
    var brierSum = 0.0;

    // Group by lesson for stateful replay.
    final byLesson = <int, List<({ReviewSession session, DateTime end})>>{};
    for (final v in valid) {
      byLesson.putIfAbsent(v.session.lessonId, () => []).add(v);
    }

    for (final entry in byLesson.entries) {
      // Replay each lesson chronologically no matter how the rows arrived.
      final chain = entry.value..sort((a, b) => a.end.compareTo(b.end));
      var state = fsrs.initState();
      DateTime? prevEnd;

      for (final step in chain) {
        final elapsedDays = prevEnd == null
            ? 0
            : fsrsGapDays(previousEnd: prevEnd, nextEnd: step.end);
        state = state.copyWith(elapsedDays: elapsedDays);

        // Validated upfront, so a grade always exists here.
        final grade = FSRSGrade.fromQuality(step.session.quality)!;

        // Get retrievability BEFORE updating state.
        final r = fsrs.getRetrievability(state, elapsedDays);

        // Score in-window reviews, except the chain's first: a fresh card
        // has stability 0 (so R == 0 under every parameter set) and no
        // elapsed-time information, which would price every recalled
        // first review at -log(1e-15) for both models alike. It still
        // advances the chain below.
        if (inWindow(step.end) && state.reps > 0) {
          // One two-sided-clamped probability per review, used for every
          // score - the same clamp the optimizer fits with, so a
          // sure-but-wrong model pays 9.21, not infinity.
          final p = r.clamp(1e-4, 1 - 1e-4).toDouble();
          final recalled = step.session.quality! > 0; // any non-forget grade
          final outcome = recalled ? 1.0 : 0.0;
          final q = recalled ? p : 1.0 - p;
          expectedCorrect += p;
          logLossSum += -math.log(q);
          brierSum += math.pow(p - outcome, 2).toDouble();
          scored++;
          if (recalled) actualCorrect++;
        }

        // Update state for next review.
        state = fsrs.repeat(state, grade, now: step.end).state;
        prevEnd = step.end;
      }
    }

    return _Metrics(
      scored: scored,
      actualCorrect: actualCorrect,
      expectedCorrect: expectedCorrect,
      logLoss: scored > 0 ? logLossSum / scored : 0.0,
      brier: scored > 0 ? brierSum / scored : 0.0,
    );
  }
}

class _Metrics {
  const _Metrics({
    required this.scored,
    required this.actualCorrect,
    required this.expectedCorrect,
    required this.logLoss,
    required this.brier,
  });

  final int scored;
  final int actualCorrect;
  final double expectedCorrect;
  final double logLoss;
  final double brier;
}
