import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/models/lesson.dart';
import 'package:study_review_tracker/models/range_stats.dart';
import 'package:study_review_tracker/models/review_session.dart';
import 'package:study_review_tracker/models/session_digest.dart';
import 'package:study_review_tracker/models/statistics.dart';
import 'package:study_review_tracker/services/adaptive_memory_service.dart';
import 'package:study_review_tracker/services/analytics_service.dart';
import 'package:study_review_tracker/services/fsrs.dart';
import 'package:study_review_tracker/services/smart_recommender.dart';

// Wiring tests: the FSRS instance must actually drive scheduling (real
// elapsed gaps, clamped outputs), the recommender must surface FSRS
// due-signals, and AnalyticsService must forward the caller's persona
// instead of hardcoding it.
void main() {
  ReviewSession session(String end, {int quality = 1}) {
    return ReviewSession(
      lessonId: 1,
      startTime: end,
      endTime: end,
      durationSeconds: 900,
      countsAsReview: true,
      quality: quality,
      createdAt: end,
    );
  }

  group('FSRS replay', () {
    test('honors real elapsed gaps between sessions', () {
      const svc = AdaptiveMemoryService(fsrs: FSRS());
      const sameDay = '2026-10-01T09:00:00';
      const monthAgo = '2026-09-01T09:00:00';
      final backToBack = svc.nextInterval(
        flaggedSessions: [session(sameDay), session(sameDay)],
        baseIntervalsDays: const [7],
        nextIndex: 1,
      );
      final spaced = svc.nextInterval(
        flaggedSessions: [session(monthAgo), session(sameDay)],
        baseIntervalsDays: const [7],
        nextIndex: 1,
      );
      expect(
        spaced.intervalDays,
        isNot(equals(backToBack.intervalDays)),
      );
    });

    test('clamps the reported ease into the legacy range', () {
      const svc = AdaptiveMemoryService(fsrs: FSRS());
      final manyEasy = List.generate(
        8,
        (i) => session(
          '2026-10-0${i + 1}T09:00:00',
          quality: 2,
        ),
      );
      final result = svc.nextInterval(
        flaggedSessions: manyEasy,
        baseIntervalsDays: const [7],
        nextIndex: 1,
      );
      expect(result.easeFactor.isFinite, isTrue);
      expect(result.easeFactor, lessThanOrEqualTo(2.0));
    });

    test('never quotes a zero-day interval on a degenerate seed', () {
      const svc = AdaptiveMemoryService(fsrs: FSRS());
      final result = svc.nextInterval(
        flaggedSessions: [
          session('2026-10-01T09:00:00'),
          session('2026-10-02T09:00:00'),
        ],
        baseIntervalsDays: const [0],
        nextIndex: 0,
      );
      expect(result.intervalDays, greaterThanOrEqualTo(1));
      expect(result.easeFactor.isFinite, isTrue);
    });
  });

  group('smart recommender', () {
    final lessons = [
      const Lesson(lessonId: 1, name: 'ریاضی', createdAt: '2026-01-01'),
      const Lesson(lessonId: 2, name: 'شیمی', createdAt: '2026-01-01'),
    ];
    final rangeStats = RangeStats.forRange(
      range: StatsRange.quarter,
      digests: [
        SessionDigest(
          lessonId: 2,
          startedAt: DateTime(2026, 8, 1),
          durationSeconds: 1800,
        ),
        SessionDigest(
          lessonId: 2,
          startedAt: DateTime(2026, 8, 3),
          durationSeconds: 1800,
        ),
      ],
      lessons: lessons,
      now: DateTime(2026, 10, 1),
    );
    const insights = AnalyticsInsights(
      learningVelocity: 0,
      consistencyScore: 0,
      peakStudyHour: null,
      forgettingRiskLessons: 0,
      efficiencyTrend: EfficiencyTrend.stable,
      averageSessionMinutes: 0,
      studyStreakDays: 0,
      longestStreakDays: 0,
      weekOverWeekReviewChangePercent: null,
      observedDays: 0,
      recommendations: [],
    );

    test('FSRS due-signal is non-zero for an overdue lesson', () {
      final recommender = SmartRecommender(
        persona: StudyPersona.balanced,
        fsrs: const FSRS(),
      );
      final out = recommender.recommend(
        lessons: lessons,
        sessions: [
          SessionDigest(
            lessonId: 2,
            startedAt: DateTime(2026, 8, 1),
            durationSeconds: 1800,
          ),
          SessionDigest(
            lessonId: 2,
            startedAt: DateTime(2026, 8, 3),
            durationSeconds: 1800,
          ),
        ],
        dailyActivity: const [],
        rangeStats: rangeStats,
        insights: insights,
        baseIntervalsDays: const [7],
      );
      final chem = out.where((e) => e.lesson.lessonId == 2);
      expect(chem, isNotEmpty);
      expect(chem.first.signals['dueSoon'], greaterThan(0.0));
    });

    test('persona changes the composite score for the same input', () {
      const stats = OverallStats(
        totalLessons: 2,
        totalReviews: 4,
        totalSeconds: 7200,
        mostReviewed: null,
        perLesson: [],
        today: PeriodSummary(label: 'x', reviewCount: 0, totalSeconds: 0),
        thisWeek: PeriodSummary(label: 'x', reviewCount: 0, totalSeconds: 0),
        thisMonth: PeriodSummary(
          label: 'x',
          reviewCount: 0,
          totalSeconds: 0,
        ),
      );
      final daily = List.generate(
        30,
        (i) => DailyActivity(
          date: DateTime(2026, 9, 2 + i),
          reviewCount: 1,
          totalSeconds: 3600,
        ),
      );
      final sessions = [
        SessionDigest(
          lessonId: 1,
          startedAt: DateTime(2026, 10, 1),
          durationSeconds: 1800,
        ),
        SessionDigest(
          lessonId: 2,
          startedAt: DateTime(2026, 8, 1),
          durationSeconds: 1800,
        ),
        SessionDigest(
          lessonId: 2,
          startedAt: DateTime(2026, 8, 3),
          durationSeconds: 1800,
        ),
      ];

      double scoreFor(StudyPersona persona) {
        final insights = AnalyticsService().calculateInsights(
          sessions: sessions,
          dailyActivity: daily,
          overallStats: stats,
          lessons: lessons,
          now: DateTime(2026, 10, 1),
          baseIntervalsDays: const [7],
          persona: persona,
        );
        return insights.smartRecommendations
            .firstWhere((e) => e.lesson.lessonId == 2)
            .score;
      }

      expect(
        scoreFor(StudyPersona.goalOriented),
        isNot(equals(scoreFor(StudyPersona.balanced))),
      );
    });
  });
}
