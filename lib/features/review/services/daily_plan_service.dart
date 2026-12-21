import '../../../core/formatting/fa_format.dart';
import '../models/daily_plan.dart';
import '../models/due_review.dart';
import '../../../shared/utils/time_utils.dart';
import '../../statistics/services/analytics_service.dart';
import '../../statistics/services/anomaly_detector.dart';
import '../../statistics/services/burnout_predictor.dart';
import '../../statistics/services/smart_recommender.dart';

/// Turns the analytics pass and the review queue into one small, explainable
/// plan for today.
///
/// This is deliberately a composition, not a new model: it reads the due rows
/// the schedule already produced, the goal the user set, and the burnout /
/// anomaly / recommendation outputs the insights pass already computed.
class DailyPlanService {
  const DailyPlanService();

  static const int maxItems = 5;
  static const int fallbackMinutes = 15;
  static const int defaultReviewMinutes = 10;
  static const int minReviewMinutes = 5;
  static const int maxReviewMinutes = 30;

  /// [dueReviews] is the whole schedule, not only rows already due: rows
  /// after today are filtered out here, while rows later today are kept.
  DailyPlan build({
    required List<DueReview> dueReviews,
    required AnalyticsInsights? insights,
    required int dailyGoalMinutes,
    required DateTime now,
    Set<int> excludedLessonIds = const <int>{},
  }) {
    final todayStart = localMidnight(now);
    final tomorrowStart = addLocalDays(todayStart, 1);
    final due = dueReviews
        .where((review) => review.dueAt.isBefore(tomorrowStart))
        .toList(growable: false);
    final minutesPerReview = _reviewMinutes(insights);
    final goal = dailyGoalMinutes > 0 ? dailyGoalMinutes : 30;
    final highBurnout = insights?.burnoutRisk?.level == BurnoutRiskLevel.high;
    final recovery = _hasRecentDrop(insights, todayStart);
    final tone = highBurnout
        ? DailyPlanTone.light
        : recovery
            ? DailyPlanTone.recovery
            : DailyPlanTone.normal;
    final cap = highBurnout ? (goal * 0.6).round() : goal;

    final items = <DailyPlanItem>[];
    var totalMinutes = 0;
    for (final review in due) {
      if (items.length >= maxItems) break;
      final lessonId = review.lesson.lessonId;
      if (lessonId == null) continue;
      // Always keep the first due row, even when a single review costs more
      // than the whole budget - an empty plan would hide the debt entirely.
      if (items.isNotEmpty && totalMinutes + minutesPerReview > cap) break;
      final overdue = review.dueAt.isBefore(todayStart);
      items.add(
        DailyPlanItem(
          lessonId: lessonId,
          lessonName: review.lesson.name,
          dueAt: review.dueAt,
          isOverdue: overdue,
          reason: _reason(review.dueAt, todayStart, overdue),
          estimatedMinutes: minutesPerReview,
          review: review,
        ),
      );
      totalMinutes += minutesPerReview;
      if (totalMinutes >= cap) break;
    }

    if (items.isNotEmpty) {
      return DailyPlan(
        items: List.unmodifiable(items),
        totalMinutes: totalMinutes,
        tone: tone,
        dueReviewCount: due.length,
      );
    }

    final dueLessonIds =
        due.map((review) => review.lesson.lessonId).whereType<int>().toSet();
    final fallback =
        _fallbackRecommendation(insights, dueLessonIds, excludedLessonIds);
    if (fallback != null) {
      return DailyPlan(
        items: const [],
        totalMinutes: fallbackMinutes,
        tone: tone,
        dueReviewCount: due.length,
        fallbackLessonId: fallback.lesson.lessonId,
        fallbackLessonName: fallback.lesson.name,
        fallbackReason: fallback.explanation,
        fallbackMinutes: fallbackMinutes,
      );
    }
    return DailyPlan.empty;
  }

  int _reviewMinutes(AnalyticsInsights? insights) {
    final average = insights?.averageSessionMinutes ?? 0;
    if (average <= 0) return defaultReviewMinutes;
    return average.round().clamp(minReviewMinutes, maxReviewMinutes);
  }

  String _reason(DateTime dueAt, DateTime todayStart, bool overdue) {
    if (!overdue) return 'امروز سررسید';
    final days = todayStart.difference(localMidnight(dueAt)).inDays;
    if (days == 1) return '۱ روز عقب‌افتاده';
    return '${faNum(days)} روز عقب‌افتاده';
  }

  bool _hasRecentDrop(AnalyticsInsights? insights, DateTime todayStart) {
    // Today and yesterday: "دو روز اخیر" is the recovery window, not a
    // week-long shadow that would keep the light tone on the plan forever.
    final cutoff = addLocalDays(todayStart, -1);
    for (final anomaly in insights?.studyAnomalies ?? const <StudyAnomaly>[]) {
      if (anomaly.kind != StudyAnomalyKind.suddenDrop) continue;
      if (!localMidnight(anomaly.date).isBefore(cutoff)) return true;
    }
    return false;
  }

  SmartRecommendation? _fallbackRecommendation(
    AnalyticsInsights? insights,
    Set<int> dueLessonIds,
    Set<int> excludedLessonIds,
  ) {
    for (final recommendation
        in insights?.smartRecommendations ?? const <SmartRecommendation>[]) {
      final lessonId = recommendation.lesson.lessonId;
      if (lessonId == null ||
          dueLessonIds.contains(lessonId) ||
          excludedLessonIds.contains(lessonId)) {
        continue;
      }
      return recommendation;
    }
    return null;
  }
}
