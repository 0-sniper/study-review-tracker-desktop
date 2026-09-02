// Plain data classes used to hand aggregated statistics to the UI layer.

class LessonStats {
  final int lessonId;
  final String name;
  final int reviewCount;
  final int totalSeconds;
  final double averageSeconds;
  final String? lastReviewed;

  const LessonStats({
    required this.lessonId,
    required this.name,
    required this.reviewCount,
    required this.totalSeconds,
    required this.averageSeconds,
    required this.lastReviewed,
  });
}

class PeriodSummary {
  final String label;
  final int reviewCount;
  final int totalSeconds;

  const PeriodSummary({
    required this.label,
    required this.reviewCount,
    required this.totalSeconds,
  });
}

class OverallStats {
  final int totalLessons;
  final int totalReviews;
  final int totalSeconds;
  final LessonStats? mostReviewed;
  final List<LessonStats> perLesson;
  final PeriodSummary today;
  final PeriodSummary thisWeek;
  final PeriodSummary thisMonth;

  const OverallStats({
    required this.totalLessons,
    required this.totalReviews,
    required this.totalSeconds,
    required this.mostReviewed,
    required this.perLesson,
    required this.today,
    required this.thisWeek,
    required this.thisMonth,
  });

  double get averageSessionSeconds =>
      totalReviews == 0 ? 0 : totalSeconds / totalReviews;
}

/// One calendar day's review activity - the shared data shape behind both
/// the activity heatmap and the trend line chart.
class DailyActivity {
  final DateTime date; // normalized to local midnight
  final int reviewCount;
  final int totalSeconds;

  const DailyActivity({
    required this.date,
    required this.reviewCount,
    required this.totalSeconds,
  });
}
