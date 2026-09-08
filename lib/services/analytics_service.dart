import 'dart:math' as math;

import '../models/review_session.dart';
import '../models/statistics.dart';

/// Thresholds and constants for analytics calculations.
class _AnalyticsConstants {
  const _AnalyticsConstants._();

  static const int forgettingRiskThresholdDays = 7;
  static const double efficiencyImprovementThreshold = 1.1;
  static const double efficiencyDeclineThreshold = 0.9;
  static const int minDaysForTrendAnalysis = 4;
  static const int secondsPerHour = 3600;
  static const int secondsPerMinute = 60;
}

/// Trend direction for study efficiency.
enum EfficiencyTrend { improving, declining, stable }

/// Comprehensive learning analytics derived from study data.
class AnalyticsInsights {
  const AnalyticsInsights({
    required this.learningVelocity,
    required this.consistencyScore,
    required this.peakStudyHour,
    required this.forgettingRiskLessons,
    required this.efficiencyTrend,
    required this.averageSessionMinutes,
    required this.studyStreakDays,
  });

  final double learningVelocity;
  final int consistencyScore;
  final int? peakStudyHour;
  final int forgettingRiskLessons;
  final EfficiencyTrend efficiencyTrend;
  final double averageSessionMinutes;
  final int studyStreakDays;
}

/// Calculates advanced learning analytics from study data.
class AnalyticsService {
  /// Analyzes study patterns and returns comprehensive insights.
  AnalyticsInsights calculateInsights({
    required List<ReviewSession> sessions,
    required List<DailyActivity> dailyActivity,
    required OverallStats overallStats,
    DateTime? now,
  }) {
    final totalHours = overallStats.totalSeconds / _AnalyticsConstants.secondsPerHour;
    final velocity = totalHours > 0 ? overallStats.totalReviews / totalHours : 0.0;

    return AnalyticsInsights(
      learningVelocity: _roundToTwoDecimals(velocity),
      consistencyScore: _calculateConsistency(dailyActivity),
      peakStudyHour: _findPeakHour(sessions),
      forgettingRiskLessons: _calculateForgettingRisk(sessions, now: now),
      efficiencyTrend: _calculateEfficiencyTrend(dailyActivity),
      averageSessionMinutes: _calculateAverageSessionMinutes(overallStats),
      studyStreakDays: _calculateStreak(dailyActivity),
    );
  }

  /// Rounds to 2 decimal places without string parsing.
  double _roundToTwoDecimals(double value) {
    return (value * 100).roundToDouble() / 100;
  }

  /// Calculates consistency score (0-100) based on coefficient of variation
  /// of daily study time. Lower variation = higher consistency.
  int _calculateConsistency(List<DailyActivity> dailyActivity) {
    if (dailyActivity.length < 2) return 0;

    final secondsList = dailyActivity.map((d) => d.totalSeconds.toDouble()).toList();
    final mean = _mean(secondsList);

    if (mean == 0) return 0;

    final stdDev = _standardDeviation(secondsList, mean);
    final coefficientOfVariation = stdDev / mean;

    // CV of 0 => 100 score, CV >= 1 => 0 score
    return ((1 - coefficientOfVariation) * 100).round().clamp(0, 100);
  }

  /// Finds the hour of day (0-23) with the most review sessions.
  ///
  /// Timestamps are stored in UTC, and the result is rendered as a local
  /// clock time in the UI, so the bucket has to be the **local** hour.
  int? _findPeakHour(List<ReviewSession> sessions) {
    if (sessions.isEmpty) return null;

    final hourCounts = <int, int>{};
    for (final session in sessions) {
      final startedAt = DateTime.tryParse(session.startTime);
      if (startedAt == null) continue;
      final hour = startedAt.toLocal().hour;
      hourCounts.update(hour, (count) => count + 1, ifAbsent: () => 1);
    }
    if (hourCounts.isEmpty) return null;

    return hourCounts.entries
        .reduce((a, b) => a.value > b.value ? a : b)
        .key;
  }

  /// Counts lessons whose last review was more than [thresholdDays] ago.
  int _calculateForgettingRisk(
    List<ReviewSession> sessions, {
    DateTime? now,
  }) {
    final referenceTime = now ?? DateTime.now();
    final threshold = referenceTime.subtract(
      const Duration(days: _AnalyticsConstants.forgettingRiskThresholdDays),
    );

    final lastReviewByLesson = _buildLastReviewMap(sessions);

    return lastReviewByLesson.values
        .where((date) => date.isBefore(threshold))
        .length;
  }

  /// Builds a map of lessonId -> most recent review date.
  Map<int, DateTime> _buildLastReviewMap(List<ReviewSession> sessions) {
    final lastReviewByLesson = <int, DateTime>{};
    for (final session in sessions) {
      final date = DateTime.tryParse(session.startTime);
      if (date == null) continue;
      final existing = lastReviewByLesson[session.lessonId];
      if (existing == null || date.isAfter(existing)) {
        lastReviewByLesson[session.lessonId] = date;
      }
    }
    return lastReviewByLesson;
  }

  /// Compares first half vs second half of daily activity to detect trend.
  EfficiencyTrend _calculateEfficiencyTrend(List<DailyActivity> dailyActivity) {
    if (dailyActivity.length < _AnalyticsConstants.minDaysForTrendAnalysis) {
      return EfficiencyTrend.stable;
    }

    final mid = dailyActivity.length ~/ 2;
    final firstHalf = dailyActivity.sublist(0, mid);
    final secondHalf = dailyActivity.sublist(mid);

    final firstAvg = _mean(firstHalf.map((d) => d.reviewCount.toDouble()).toList());
    final secondAvg = _mean(secondHalf.map((d) => d.reviewCount.toDouble()).toList());

    if (secondAvg > firstAvg * _AnalyticsConstants.efficiencyImprovementThreshold) {
      return EfficiencyTrend.improving;
    }
    if (secondAvg < firstAvg * _AnalyticsConstants.efficiencyDeclineThreshold) {
      return EfficiencyTrend.declining;
    }
    return EfficiencyTrend.stable;
  }

  double _calculateAverageSessionMinutes(OverallStats stats) {
    if (stats.totalReviews == 0) return 0.0;
    return (stats.totalSeconds / stats.totalReviews) / _AnalyticsConstants.secondsPerMinute;
  }

  /// Counts consecutive days with reviews from the most recent day.
  int _calculateStreak(List<DailyActivity> dailyActivity) {
    if (dailyActivity.isEmpty) return 0;

    var streak = 0;
    for (var i = dailyActivity.length - 1; i >= 0; i--) {
      if (dailyActivity[i].reviewCount > 0) {
        streak++;
      } else {
        break;
      }
    }
    return streak;
  }

  // --- Math helpers ---

  double _mean(List<double> values) {
    if (values.isEmpty) return 0.0;
    return values.reduce((a, b) => a + b) / values.length;
  }

  double _standardDeviation(List<double> values, double mean) {
    if (values.length < 2) return 0.0;
    final variance = values
        .map((v) => (v - mean) * (v - mean))
        .reduce((a, b) => a + b) / values.length;
    return math.sqrt(variance);
  }
}
