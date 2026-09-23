// Plain data classes used to hand aggregated statistics to the UI layer.

class LessonStats {
  final int lessonId;
  final String name;
  final int reviewCount;
  final int totalSeconds;

  /// Seconds of sessions flagged `counts_as_review` (timed reviews and
  /// queue check-offs). The rest is plain study time.
  final int reviewSeconds;
  final double averageSeconds;
  final String? lastReviewed;

  const LessonStats({
    required this.lessonId,
    required this.name,
    required this.reviewCount,
    required this.totalSeconds,
    this.reviewSeconds = 0,
    required this.averageSeconds,
    required this.lastReviewed,
  });

  /// Seconds of unflagged sessions. Clamped because old rows predate the
  /// split and rounding must never surface a negative study time.
  int get studySeconds {
    final study = totalSeconds - reviewSeconds;
    return study < 0 ? 0 : study;
  }
}

class PeriodSummary {
  final String label;
  final int reviewCount;
  final int totalSeconds;

  /// Seconds of sessions flagged `counts_as_review` in this period.
  final int reviewSeconds;

  const PeriodSummary({
    required this.label,
    required this.reviewCount,
    required this.totalSeconds,
    this.reviewSeconds = 0,
  });

  int get studySeconds {
    final study = totalSeconds - reviewSeconds;
    return study < 0 ? 0 : study;
  }
}

class OverallStats {
  final int totalLessons;
  final int totalReviews;
  final int totalSeconds;

  /// Flagged-review seconds across all lessons (see [LessonStats]).
  final int reviewSeconds;
  final LessonStats? mostReviewed;
  final List<LessonStats> perLesson;
  final PeriodSummary today;
  final PeriodSummary thisWeek;
  final PeriodSummary thisMonth;

  const OverallStats({
    required this.totalLessons,
    required this.totalReviews,
    required this.totalSeconds,
    this.reviewSeconds = 0,
    required this.mostReviewed,
    required this.perLesson,
    required this.today,
    required this.thisWeek,
    required this.thisMonth,
  });

  double get averageSessionSeconds =>
      totalReviews == 0 ? 0 : totalSeconds / totalReviews;

  int get studySeconds {
    final study = totalSeconds - reviewSeconds;
    return study < 0 ? 0 : study;
  }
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
