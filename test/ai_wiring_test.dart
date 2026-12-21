import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/features/statistics/models/range_stats.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/shared/models/session_digest.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/features/review/services/adaptive_memory_service.dart';
import 'package:study_review_tracker/features/statistics/services/analytics_service.dart';
import 'package:study_review_tracker/features/statistics/services/anomaly_detector.dart';
import 'package:study_review_tracker/features/review/services/fsrs.dart';
import 'package:study_review_tracker/features/statistics/services/study_archetype_service.dart';
import 'package:study_review_tracker/features/statistics/services/smart_recommender.dart';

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

    test('the insights pass ranks on the clock it is given', () {
      const stats = OverallStats(
        totalLessons: 1,
        totalReviews: 2,
        totalSeconds: 3600,
        mostReviewed: null,
        perLesson: [],
        today: PeriodSummary(label: 'x', reviewCount: 0, totalSeconds: 0),
        thisWeek: PeriodSummary(label: 'x', reviewCount: 0, totalSeconds: 0),
        thisMonth: PeriodSummary(label: 'x', reviewCount: 0, totalSeconds: 0),
      );
      final sessions = [
        SessionDigest(
          lessonId: 1,
          startedAt: DateTime(2026, 9, 1),
          durationSeconds: 1800,
        ),
        SessionDigest(
          lessonId: 1,
          startedAt: DateTime(2026, 9, 3),
          durationSeconds: 1800,
        ),
      ];
      final graded = [
        session('2026-09-01T09:00:00', quality: 0),
        session('2026-09-03T09:00:00', quality: 0),
      ];

      // The caller's reference is the only clock in the pass: AppViewModel
      // passes its own injectable clock, and the recommendation must read the
      // same instant the rest of the insights were computed at.
      double dueAt(DateTime now) => AnalyticsService()
          .calculateInsights(
            sessions: sessions,
            dailyActivity: const [],
            overallStats: stats,
            lessons: [lessons.first],
            now: now,
            baseIntervalsDays: const [7],
            fsrs: const FSRS(),
            ratedSessions: graded,
          )
          .smartRecommendations
          .single
          .signals['dueSoon']!;

      // Mid-day references: the elapsed measure is whole days, so a reference
      // earlier in the day than the last review still reads as zero days.
      final dayOne = dueAt(DateTime(2026, 9, 4, 12));
      final daySixty = dueAt(DateTime(2026, 11, 2, 12));
      expect(dayOne, greaterThan(0));
      expect(daySixty, greaterThan(dayOne));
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

  group('anomaly wiring', () {
    test('the insights pass reports the day that broke its baseline', () {
      const stats = OverallStats(
        totalLessons: 1,
        totalReviews: 21,
        totalSeconds: 45 * 60 * 20 + 210 * 60,
        mostReviewed: null,
        perLesson: [],
        today: PeriodSummary(label: 'x', reviewCount: 0, totalSeconds: 0),
        thisWeek: PeriodSummary(label: 'x', reviewCount: 0, totalSeconds: 0),
        thisMonth: PeriodSummary(label: 'x', reviewCount: 0, totalSeconds: 0),
      );
      const lastDayMinutes = 210;
      final daily = [
        for (var i = 0; i < 21; i++)
          DailyActivity(
            date: DateTime(2026, 9, 1 + i),
            reviewCount: 1,
            totalSeconds: (i == 20 ? lastDayMinutes : 45) * 60,
          ),
      ];
      final sessions = [
        for (var i = 0; i < 21; i++)
          SessionDigest(
            lessonId: 1,
            startedAt: DateTime(2026, 9, 1 + i, 21),
            durationSeconds: (i == 20 ? lastDayMinutes : 45) * 60,
          ),
      ];

      final insights = AnalyticsService().calculateInsights(
        sessions: sessions,
        dailyActivity: daily,
        overallStats: stats,
        lessons: const [
          Lesson(lessonId: 1, name: 'ریاضی', createdAt: '2026-01-01'),
        ],
        now: DateTime(2026, 9, 23),
      );

      expect(insights.studyAnomalies, hasLength(1));
      expect(
        insights.studyAnomalies.first.kind,
        StudyAnomalyKind.unusuallyLong,
      );
      expect(insights.studyAnomalies.first.date, DateTime(2026, 9, 21));
      expect(insights.studyArchetype, isNotNull);
      expect(
        insights.studyArchetype!.kind,
        ArchetypeKind.habitual,
      );
    });

    test('a calm history leaves the anomalies list empty', () {
      const stats = OverallStats(
        totalLessons: 1,
        totalReviews: 21,
        totalSeconds: 45 * 60 * 21,
        mostReviewed: null,
        perLesson: [],
        today: PeriodSummary(label: 'x', reviewCount: 0, totalSeconds: 0),
        thisWeek: PeriodSummary(label: 'x', reviewCount: 0, totalSeconds: 0),
        thisMonth: PeriodSummary(label: 'x', reviewCount: 0, totalSeconds: 0),
      );
      final daily = [
        for (var i = 0; i < 21; i++)
          DailyActivity(
            date: DateTime(2026, 9, 1 + i),
            reviewCount: 1,
            totalSeconds: 45 * 60,
          ),
      ];
      final sessions = [
        for (var i = 0; i < 21; i++)
          SessionDigest(
            lessonId: 1,
            startedAt: DateTime(2026, 9, 1 + i, 21),
            durationSeconds: 45 * 60,
          ),
      ];

      final insights = AnalyticsService().calculateInsights(
        sessions: sessions,
        dailyActivity: daily,
        overallStats: stats,
        lessons: const [
          Lesson(lessonId: 1, name: 'ریاضی', createdAt: '2026-01-01'),
        ],
        now: DateTime(2026, 9, 23),
      );

      expect(insights.studyAnomalies, isEmpty);
      // Twenty-one calm days of 45 minutes is the textbook habitual
      // pattern, so the archetype is present - the null cases are the
      // too-short histories, pinned in study_archetype_test.dart.
      expect(insights.studyArchetype, isNotNull);
      expect(insights.studyArchetype!.kind, ArchetypeKind.habitual);
    });
  });
}
