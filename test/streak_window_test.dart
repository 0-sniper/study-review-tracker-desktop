import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/session_digest.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/features/statistics/services/analytics_service.dart';

/// The HUD's current/longest streak is a lifetime fact, but the analytics pass
/// used to read only the 90-day [DailyActivity] window the heatmap needs. A
/// learner active every day for longer than that was told the run stopped at
/// ninety days, and the burnout predictor compared that number to a longest
/// streak measured over the same clipped window.
void main() {
  final now = DateTime(2026, 11, 30, 18);

  DateTime addDays(DateTime date, int days) =>
      DateTime(date.year, date.month, date.day + days);

  /// Day offset from [now] (0 = today) to an active local day.
  DateTime dayAt(int offset) {
    final day = addDays(now, -offset);
    return DateTime(day.year, day.month, day.day, 12);
  }

  SessionDigest sessionAt(int offset) => SessionDigest(
        lessonId: 1,
        startedAt: dayAt(offset),
        durationSeconds: 1800,
      );

  /// The 90-day zero-filled series the app loads for the heatmap.
  List<DailyActivity> window({Set<int>? activeOffsets}) {
    return [
      for (var offset = 89; offset >= 0; offset--)
        DailyActivity(
          date: addDays(now, -offset),
          reviewCount: (activeOffsets?.contains(offset) ?? true) ? 2 : 0,
          totalSeconds: (activeOffsets?.contains(offset) ?? true) ? 3600 : 0,
        ),
    ];
  }

  OverallStats overall() {
    final summary = const PeriodSummary(
      label: 'دوره',
      reviewCount: 0,
      totalSeconds: 0,
    );
    return OverallStats(
      totalLessons: 1,
      totalReviews: 120,
      totalSeconds: 120 * 1800,
      mostReviewed: null,
      perLesson: const [],
      today: summary,
      thisWeek: summary,
      thisMonth: summary,
    );
  }

  AnalyticsInsights insights({
    required List<SessionDigest> sessions,
    required List<DailyActivity> activity,
  }) {
    return AnalyticsService().calculateInsights(
      sessions: sessions,
      dailyActivity: activity,
      overallStats: overall(),
      lessons: const [],
      now: now,
    );
  }

  test('a 120-day run is not reported as 90 because of the heatmap window', () {
    final result = insights(
      sessions: [
        for (var offset = 0; offset < 120; offset++) sessionAt(offset),
      ],
      activity: window(),
    );

    expect(result.studyStreakDays, 120);
    expect(result.longestStreakDays, 120);
  });

  test('a 100-day run that ended yesterday still counts from the full history',
      () {
    final result = insights(
      sessions: [
        for (var offset = 1; offset <= 100; offset++) sessionAt(offset),
      ],
      activity: window(
        activeOffsets: {
          for (var offset = 1; offset < 90; offset++) offset,
        },
      ),
    );

    // Today is still in progress; only a blank yesterday ends a run.
    expect(result.studyStreakDays, 100);
  });

  test('the current streak still stops at a real gap outside the window', () {
    final sessions = [
      for (var offset = 0; offset < 12; offset++) sessionAt(offset),
      for (var offset = 17; offset < 77; offset++) sessionAt(offset),
    ];
    final activity = window(
      activeOffsets: {
        for (var offset = 0; offset < 12; offset++) offset,
        for (var offset = 17; offset < 77; offset++) offset,
      },
    );
    final result = insights(sessions: sessions, activity: activity);

    expect(result.studyStreakDays, 12);
    expect(result.longestStreakDays, 60);
  });

  test('an empty today does not bridge a blank yesterday', () {
    final activity = window(
      activeOffsets: {
        for (var offset = 2; offset < 90; offset++) offset,
      },
    );
    final result = insights(sessions: const [], activity: activity);

    expect(result.studyStreakDays, 0);
    expect(result.longestStreakDays, 88);
  });
}
