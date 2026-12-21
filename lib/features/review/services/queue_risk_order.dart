// The queue's order, but only inside a due class.
//
// The review plan's own order is `dueAt`: oldest debt first, per session and
// chained by round. That order is the product decision AGENTS.md records
// ("overdue first"), and it stays the plan's order everywhere. What this file
// adds is a *reading* order: inside the same due class, the item whose lesson
// is closest to being forgotten comes first, so a calibrated user's queue
// opens on the review that is about to decay rather than on whichever debt
// happens to be two days older.
//
// The forgetting score itself is not computed here. It is the one
// `SmartRecommender.forgettingRiskByLesson` already produces from each
// lesson's own fitted model (or the aggregate model where none was
// verified), so the queue and "what to study next" cannot disagree about
// which lesson is at risk.
//
// Silence is part of the contract. An uncalibrated memory model, fewer than
// [minimumDue] due items, or no scores at all returns null and the caller
// keeps the plan's `dueAt` order: a ranking signal that cannot be trusted
// must not reshuffle the user's queue. Notably the due class is the *first*
// sort key, never the risk - a low-risk overdue item still comes before a
// fresh one.
import '../models/due_review.dart';
import '../../../shared/utils/time_utils.dart';

/// Due items below this count keep the plan's order as-is: with fewer
/// candidates the risk reorder is a coin flip on the reader's attention.
const int defaultMinimumDue = 5;

/// Returns [schedule] reordered by forgetting risk *inside each due class*,
/// or null when the signal is not trustworthy enough to reorder anything.
///
/// Classes use the same boundaries as the review tab's buckets
/// (`review_tab.dart` `_rebucket`): overdue is before local midnight today,
/// today is before tomorrow's midnight, everything else is upcoming. Only the
/// two due classes are risk-ordered - the upcoming list is a planning list and
/// stays chronological, because "what comes nearest" is its whole job. The
/// sort is fully deterministic - risk descending, then `dueAt` ascending
/// (oldest debt first within one lesson), then the input position - so equal
/// scores never depend on `List.sort`'s unstable order.
List<DueReview>? riskOrderSchedule({
  required List<DueReview> schedule,
  required Map<int, double> forgettingRiskByLesson,
  required bool calibrated,
  required DateTime now,
  int minimumDue = defaultMinimumDue,
}) {
  if (!calibrated) return null;
  if (forgettingRiskByLesson.isEmpty) return null;

  final startOfToday = localMidnight(now);
  final startOfTomorrow = addLocalDays(startOfToday, 1);

  int classOf(DueReview review) {
    if (review.dueAt.isBefore(startOfToday)) return 0;
    if (review.dueAt.isBefore(startOfTomorrow)) return 1;
    return 2;
  }

  final dueCount = schedule.where((review) => classOf(review) < 2).length;
  if (dueCount < minimumDue) return null;

  double riskOf(DueReview review) {
    final lessonId = review.lesson.lessonId;
    if (lessonId == null) return 0;
    return forgettingRiskByLesson[lessonId] ?? 0;
  }

  final decorated = [
    for (var index = 0; index < schedule.length; index++)
      (review: schedule[index], index: index),
  ];
  decorated.sort((a, b) {
    final classA = classOf(a.review);
    final classB = classOf(b.review);
    if (classA != classB) return classA.compareTo(classB);
    if (classA < 2) {
      final byRisk = riskOf(b.review).compareTo(riskOf(a.review));
      if (byRisk != 0) return byRisk;
    }
    final byDue = a.review.dueAt.compareTo(b.review.dueAt);
    if (byDue != 0) return byDue;
    return a.index.compareTo(b.index);
  });
  return [for (final entry in decorated) entry.review];
}
