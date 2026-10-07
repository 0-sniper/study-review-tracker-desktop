// Natural language insight generator for study analytics.
//
// Generates Persian narrative summaries from AnalyticsInsights.
// Template-based (no LLM required) — fast, offline, deterministic.
// Optional: LLM polish can be added later via external service.

import '../services/analytics_service.dart'
    show
        AnalyticsInsights,
        LessonRecommendation,
        RecommendationReason,
        RetentionUrgency,
        EfficiencyTrend;
import '../core/formatting/fa_format.dart' show faNum, faDurationPlain;

/// Generates human-readable Persian summaries of study insights.
class InsightGenerator {
  const InsightGenerator();

  /// Generate a weekly summary (7-day window).
  String weeklySummary({
    required AnalyticsInsights insights,
    required int dailyGoalMinutes,
    required int totalSessions,
    required int activeDays,
    required int totalMinutes,
    required Map<int, int> lessonMinutes, // lessonId -> minutes
  }) {
    final parts = <String>[];

    // Opening
    parts.add(
      'خلاصهٔ هفته: ${faDurationPlain(totalMinutes * 60)} مطالعه در ${faNum(activeDays)} روز فعال.',
    );

    // Sessions
    if (totalSessions > 0) {
      parts.add('${faNum(totalSessions)} مرور ثبت شد.');
    }

    // Goal adherence
    final goalAdherence = dailyGoalMinutes > 0
        ? (totalMinutes / (dailyGoalMinutes * 7) * 100).round()
        : 0;
    if (goalAdherence >= 100) {
      parts.add('✅ هدف هفتگی با ${faNum(goalAdherence)}٪ تحقق یافت.');
    } else if (goalAdherence > 0) {
      final shortfall = dailyGoalMinutes * 7 - totalMinutes;
      parts.add(
        '⚠️ هدف هفتگی ${faNum(goalAdherence)}٪ محقق شد — ${faNum(shortfall)} دقیقه کمبود.',
      );
    }

    // Top lesson
    if (lessonMinutes.isNotEmpty) {
      final sorted = lessonMinutes.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      final top = sorted.first;
      parts.add(
        'بیشترین زمان مطالعه: درس ${faNum(top.key)} (${faDurationPlain(top.value * 60)}).',
      );
    }

    // Streak
    if (insights.studyStreakDays > 0) {
      parts
          .add('🔥 رکورد فعلی: ${faNum(insights.studyStreakDays)} روز متوالی.');
    }

    // Trend
    final trendText = _trendText(insights.efficiencyTrend);
    parts.add('روند کارایی: $trendText.');

    // Week-over-week
    if (insights.weekOverWeekReviewChangePercent != null) {
      final pct = insights.weekOverWeekReviewChangePercent!;
      final dir = pct >= 0 ? 'افزایش' : 'کاهش';
      parts.add('تغییر هفتگی مرورها: $dir ${faNum(pct.abs())}٪.');
    }

    // Recommendations
    if (insights.recommendations.isNotEmpty) {
      final rec = insights.recommendations.first;
      parts.add('💡 پیشنهاد: ${rec.message}');
    }

    return parts.join(' ');
  }

  /// Generate a monthly summary (28/30-day window).
  String monthlySummary({
    required AnalyticsInsights insights,
    required int totalMinutes,
    required int totalSessions,
    required int activeDays,
    required Map<int, int> lessonMinutes,
  }) {
    final parts = <String>[];

    parts.add(
      'خلاصهٔ ماه: ${faDurationPlain(totalMinutes * 60)} در ${faNum(activeDays)} روز از ${faNum(totalSessions)} مرور.',
    );

    // Monthly velocity
    if (insights.learningVelocity > 0) {
      parts.add(
        'سرعت یادگیری: ${faNum(insights.learningVelocity, fractionDigits: 1)} مرور در ساعت.',
      );
    }

    // Consistency
    if (insights.consistencyScore > 0) {
      parts.add('ثبات: ${faNum(insights.consistencyScore)}٪.');
    }

    // Peak hour
    if (insights.peakStudyHour != null) {
      parts.add('ساعت اوج: ${faNum(insights.peakStudyHour!)}:۰۰.');
    }

    // Top 3 lessons
    if (lessonMinutes.isNotEmpty) {
      final sorted = lessonMinutes.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      final top3 = sorted
          .take(3)
          .map((e) => 'درس ${faNum(e.key)} (${faDurationPlain(e.value * 60)})')
          .join('، ');
      parts.add('برترین دروس: $top3.');
    }

    // Forgetting risk
    if (insights.forgettingRiskLessons > 0) {
      parts.add(
        '⚠️ ${faNum(insights.forgettingRiskLessons)} درس در خطر فراموشی.',
      );
    }

    // Longest streak
    if (insights.longestStreakDays > 0) {
      parts.add('🏆 بهترین رکورد: ${faNum(insights.longestStreakDays)} روز.');
    }

    return parts.join(' ');
  }

  /// Generate a single-lesson detail summary.
  String lessonDetail({
    required String lessonName,
    required int totalMinutes,
    required int reviewCount,
    required int currentStreak,
    required int longestStreak,
    required int avgSessionMinutes,
    required int daysSinceLastReview,
    required double retentionEstimate,
    required int nextIntervalDays,
  }) {
    final parts = <String>[];

    parts.add(
      '$lessonName: ${faDurationPlain(totalMinutes * 60)} مجموع، ${faNum(reviewCount)} مرور.',
    );

    if (reviewCount > 0) {
      parts.add('میانگین جلسه: ${faNum(avgSessionMinutes)} دقیقه.');
    }

    parts.add(
      'رکورد فعلی: ${faNum(currentStreak)} روز (رکورد: ${faNum(longestStreak)} روز).',
    );

    if (daysSinceLastReview > 0) {
      parts.add('از آخرین مرور ${faNum(daysSinceLastReview)} روز گذشته.');
    }

    // Retention
    final retentionPct = (retentionEstimate.clamp(0.0, 1.0) * 100).round();
    if (retentionPct < 35) {
      parts.add('🔴 حفظ حافظه: ${faNum(retentionPct)}٪ — در خطر فراموشی.');
    } else if (retentionPct < 60) {
      parts.add(
        '🟡 حفظ حافظه: ${faNum(retentionPct)}٪ — نیاز به مرور به‌زودی.',
      );
    } else {
      parts.add('🟢 حفظ حافظه: ${faNum(retentionPct)}٪ — خوب.');
    }

    parts.add('مرور بعدی: ${faNum(nextIntervalDays)} روز دیگر.');

    return parts.join(' ');
  }

  /// Generate a recommendation explanation for UI display.
  String recommendationExplanation(LessonRecommendation rec) {
    final urgencyText =
        rec.urgency == RetentionUrgency.critical ? 'بحرانی' : 'متوسط';
    final reasonText = rec.reason == RecommendationReason.forgetting
        ? 'خطر فراموشی'
        : 'تعادل درس‌ها';

    return '${rec.lessonName}: اولویت $urgencyText ($reasonText). ${rec.message}';
  }

  String _trendText(EfficiencyTrend trend) => switch (trend) {
        EfficiencyTrend.improving => 'بهبودی 📈',
        EfficiencyTrend.stable => 'ثابت ➡️',
        EfficiencyTrend.declining => 'کاهشی 📉',
      };
}
