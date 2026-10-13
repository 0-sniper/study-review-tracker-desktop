// Outcome of running a backtest: comparing FSRS predictions against actual
// recall outcomes the user reported.
//
// This is NOT the optimizer's own training/holdout split (that validation
// lives in [FsrsCalibration]). A backtest replays the user's graded history
// through FSRS and counts how many times the model's retention estimate
// matched the user's actual recall grade.
//
// Honest scoring: the "predicted" count is not just "how many times R > 0.5"
// - it's the expected number of successful recalls given the predicted
// retrievabilities, summed over all reviews. This makes default vs calibrated
// comparable even when their predictions differ on only a few reviews.

class BacktestResult {
  const BacktestResult({
    required this.totalReviews,
    required this.defaultPredictedCorrect,
    required this.calibratedPredictedCorrect,
    required this.actualCorrect,
    required this.defaultLogLoss,
    required this.calibratedLogLoss,
    required this.defaultBrier,
    required this.calibratedBrier,
    required this.windowDays,
  });

  /// Total number of graded reviews in the backtest window.
  final int totalReviews;

  /// Expected correct recalls under default parameters (sum of R values).
  final double defaultPredictedCorrect;

  /// Expected correct recalls under calibrated parameters (sum of R values).
  final double calibratedPredictedCorrect;

  /// Actual successful recalls the user reported (quality 1 or 2).
  final int actualCorrect;

  /// Mean log-loss under default parameters (lower is better).
  final double defaultLogLoss;

  /// Mean log-loss under calibrated parameters (lower is better).
  final double calibratedLogLoss;

  /// Mean Brier score under default parameters (lower is better).
  final double defaultBrier;

  /// Mean Brier score under calibrated parameters (lower is better).
  final double calibratedBrier;

  /// How many days the backtest window covers (for display context).
  final int windowDays;

  /// Accuracy under default parameters: expected correct / total.
  double get defaultAccuracy =>
      totalReviews > 0 ? defaultPredictedCorrect / totalReviews : 0.0;

  /// Accuracy under calibrated parameters: expected correct / total.
  double get calibratedAccuracy =>
      totalReviews > 0 ? calibratedPredictedCorrect / totalReviews : 0.0;

  /// Whether the calibrated model beat the defaults on this backtest.
  ///
  /// Strictly on BOTH displayed penalties (log-loss and Brier), so the card
  /// can never declare a winner the user cannot see the basis of.
  bool get calibratedIsBetter =>
      calibratedLogLoss < defaultLogLoss && calibratedBrier < defaultBrier;

  /// Whether the defaults beat the calibrated model - the exact mirror of
  /// [calibratedIsBetter], so "calibrated better or not" plus
  /// "default better or not" pins the "no measurable difference" state as
  /// the case where both are false.
  bool get defaultIsBetter =>
      defaultLogLoss < calibratedLogLoss && defaultBrier < calibratedBrier;

  /// True when there was no graded history in the window to score.
  bool get isEmpty => totalReviews == 0;

  /// Empty result when no graded history exists.
  static const empty = BacktestResult(
    totalReviews: 0,
    defaultPredictedCorrect: 0,
    calibratedPredictedCorrect: 0,
    actualCorrect: 0,
    defaultLogLoss: 0,
    calibratedLogLoss: 0,
    defaultBrier: 0,
    calibratedBrier: 0,
    windowDays: 0,
  );
}
