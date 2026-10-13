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
    // Filter to graded sessions only.
    final graded = sessions.where((s) => s.quality != null).toList();

    if (graded.isEmpty) {
      return BacktestResult.empty;
    }

    // Anchor the window on the most recent review, not the last list
    // element: the repository's ORDER BY is a courtesy, not a contract the
    // service may rely on.
    var lastReview = DateTime.parse(graded.last.endTime);
    for (final s in graded) {
      final end = DateTime.parse(s.endTime);
      if (end.isAfter(lastReview)) lastReview = end;
    }
    final windowStart = lastReview.subtract(Duration(days: windowDays));
    final windowSessions = graded
        .where((s) => DateTime.parse(s.endTime).isAfter(windowStart))
        .toList();

    if (windowSessions.isEmpty) {
      return BacktestResult.empty;
    }

    // Replay through both parameter sets.
    final defaultMetrics = _computeMetrics(
      sessions: graded,
      windowSessions: windowSessions,
      params: defaultParams,
    );

    final calibratedMetrics = _computeMetrics(
      sessions: graded,
      windowSessions: windowSessions,
      params: calibratedParams,
    );

    return BacktestResult(
      totalReviews: windowSessions.length,
      defaultPredictedCorrect: defaultMetrics.expectedCorrect,
      calibratedPredictedCorrect: calibratedMetrics.expectedCorrect,
      actualCorrect: windowSessions.where((s) => s.quality! > 0).length,
      defaultLogLoss: defaultMetrics.logLoss,
      calibratedLogLoss: calibratedMetrics.logLoss,
      defaultBrier: defaultMetrics.brier,
      calibratedBrier: calibratedMetrics.brier,
      windowDays: windowDays,
    );
  }

  /// Compute accuracy metrics for one parameter set.
  _Metrics _computeMetrics({
    required List<ReviewSession> sessions,
    required List<ReviewSession> windowSessions,
    required FSRSParameters params,
  }) {
    final fsrs = FSRS(params);
    double expectedCorrect = 0.0;
    double logLossSum = 0.0;
    double brierSum = 0.0;

    // Group by lesson for stateful replay.
    final byLesson = <int, List<ReviewSession>>{};
    for (final s in sessions) {
      byLesson.putIfAbsent(s.lessonId, () => []).add(s);
    }

    final windowSet = windowSessions.toSet();

    for (final entry in byLesson.entries) {
      // Replay each lesson chronologically no matter how the rows arrived.
      final lessonSessions = entry.value
        ..sort(
          (a, b) =>
              DateTime.parse(a.endTime).compareTo(DateTime.parse(b.endTime)),
        );
      FSRSState state = fsrs.initState();

      for (int i = 0; i < lessonSessions.length; i++) {
        final session = lessonSessions[i];
        final grade = FSRSGrade.fromQuality(session.quality!);
        if (grade == null) continue; // Should not happen (filtered above)

        // Compute elapsed days from previous review.
        int elapsedDays = 0;
        if (i > 0) {
          elapsedDays = fsrsGapDays(
            previousEnd: DateTime.parse(lessonSessions[i - 1].endTime),
            nextEnd: DateTime.parse(session.endTime),
          );
        }

        // Update state.elapsedDays before getting retrievability.
        state = FSRSState(
          stability: state.stability,
          difficulty: state.difficulty,
          elapsedDays: elapsedDays,
          scheduledDays: state.scheduledDays,
          reps: state.reps,
          lapses: state.lapses,
          lastReview: state.lastReview,
        );

        // Get retrievability BEFORE updating state.
        final r = fsrs.getRetrievability(state, elapsedDays);

        // If this session is in the backtest window, score it.
        if (windowSet.contains(session)) {
          expectedCorrect += r;

          // Log-loss: -log(p) where p is the predicted probability of the
          // observed outcome (recall or lapse).
          final recalled = session.quality! > 0; // quality 1 or 2
          final p = recalled ? r : (1.0 - r);
          logLossSum += -math.log(math.max(p, 1e-15));

          // Brier score: squared error.
          final outcome = recalled ? 1.0 : 0.0;
          brierSum += math.pow(r - outcome, 2).toDouble();
        }

        // Update state for next review.
        final info = fsrs.repeat(
          state,
          grade,
          now: DateTime.parse(session.endTime),
        );
        state = info.state;
      }
    }

    final count = windowSessions.length;
    return _Metrics(
      expectedCorrect: expectedCorrect,
      logLoss: count > 0 ? logLossSum / count : 0.0,
      brier: count > 0 ? brierSum / count : 0.0,
    );
  }
}

class _Metrics {
  const _Metrics({
    required this.expectedCorrect,
    required this.logLoss,
    required this.brier,
  });

  final double expectedCorrect;
  final double logLoss;
  final double brier;
}
