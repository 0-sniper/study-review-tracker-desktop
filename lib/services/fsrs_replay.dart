/// The one elapsed-time contract every FSRS replay in this app measures with.
///
/// Four replays read the same graded history through FSRS, and all four have
/// to answer the same question - *how long did the learner have between two
/// reviews?* - the same way, or they describe different learners:
///
/// - the review queue's scheduler ([AdaptiveMemoryService]) - its output is
///   the due date the user acts on;
/// - the stats pass ([AnalyticsService]) - its output is the retention
///   estimate and the "at risk" count;
/// - the recommender ([SmartRecommender]) - its output is the ranking;
/// - the calibration fit ([FsrsOptimizer]) - its output is the parameters all
///   of the above run on.
///
/// **The wait between two reviews is measured completion to completion.**
/// That is the axis the schedule itself presents and advances: every queue
/// item is due at the *completion* of the session it follows
/// (`DueReview.dueAt == session.endTime + intervalDays`, see
/// [ReviewScheduleService]), the "last reviewed" readout is that same
/// completion (`DueReview.lastReviewed`), and lateness is `now - dueAt`.
/// Nothing the queue shows the user is derived from a session's *start*, and
/// when the next review is checked off the chain's next due date is anchored
/// on *its* completion - so the spacing the plan really stacks is
/// `end(n+1) - end(n)`, and that is the interval the model must advance by.
///
/// Measuring from a review's start would put the estimator on a timeline the
/// plan never uses (it silently folds the previous session's own length into
/// the wait). Measuring to the next review's start is the physically
/// unrefreshed time, but with this app's whole-day truncation it reads a day
/// short for every learner who reviews at their own rhythm rather than at the
/// due instant - it dropped the audited device's informative graded reviews
/// from 12 to 11, which is under the calibration's activation floor, and
/// refused the fit for two of three learner profiles (see
/// `tool/ai_replay_contract_audit.dart`).
library;

/// FSRS's own ceiling on an interval in days; a longer "gap" is a data
/// artefact, not history.
const int fsrsMaxElapsedDays = 36500;

/// Whole days between the completion of one review and the completion of the
/// next - the wait the schedule's own chain advances by.
int fsrsGapDays({
  required DateTime previousEnd,
  required DateTime nextEnd,
}) =>
    _wholeDays(nextEnd.difference(previousEnd));

/// Whole days from the completion of the last review to [now], on the same
/// completion axis as [fsrsGapDays] - so "how long ago was the last review"
/// cannot disagree with "how long passed between reviews".
int fsrsDaysSinceReview({
  required DateTime endedAt,
  required DateTime now,
}) =>
    _wholeDays(now.difference(endedAt));

/// Clamped to FSRS's own range: a negative gap means clock skew, not the past.
int _wholeDays(Duration gap) {
  final days = gap.inDays;
  if (days < 0) return 0;
  return days > fsrsMaxElapsedDays ? fsrsMaxElapsedDays : days;
}
