import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/shared/models/session_digest.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/features/statistics/services/analytics_service.dart';

void main() {
  final service = AnalyticsService();
  final referenceNow = DateTime(2026, 10, 6, 12);

  // calculateInsights takes a SessionDigest - lessonId, local start time, and
  // duration - rather than a full ReviewSession, since that's all the
  // analytics pass ever needs. duration defaults to 0 since most of these
  // calculations (peak-hour, streak, retention) never read it; only the
  // balance-recommendation tests below pass a real value.
  SessionDigest session({
    required int lessonId,
    required DateTime start,
    int duration = 0,
    DateTime? completedAt,
  }) {
    return SessionDigest(
      lessonId: lessonId,
      startedAt: start,
      durationSeconds: duration,
      completedAt: completedAt,
    );
  }

  Lesson lesson(int id, String name) {
    return Lesson(
      lessonId: id,
      name: name,
      createdAt: DateTime(2026, 1, 1).toUtc().toIso8601String(),
    );
  }

  OverallStats stats({required int reviews, required int totalSeconds}) {
    const summary = PeriodSummary(
      label: 'Today',
      reviewCount: 0,
      totalSeconds: 0,
    );
    return OverallStats(
      totalLessons: 3,
      totalReviews: reviews,
      totalSeconds: totalSeconds,
      mostReviewed: null,
      perLesson: const [],
      today: summary,
      thisWeek: summary,
      thisMonth: summary,
    );
  }

  test('derives actionable insights from study history', () {
    final now = DateTime(2026, 8, 28, 14);
    final dailyActivity = List.generate(
      7,
      (index) => DailyActivity(
        date: DateTime(
          now.year,
          now.month,
          now.day,
        ).subtract(Duration(days: 6 - index)),
        reviewCount: 2,
        totalSeconds: 30 * 60,
      ),
    );
    final peakHour = now.subtract(const Duration(hours: 1));
    final insights = service.calculateInsights(
      sessions: [
        session(lessonId: 1, start: peakHour),
        session(lessonId: 1, start: peakHour.add(const Duration(minutes: 10))),
        session(lessonId: 2, start: now.subtract(const Duration(days: 8))),
      ],
      dailyActivity: dailyActivity,
      overallStats: stats(reviews: 4, totalSeconds: 2 * 60 * 60),
      lessons: [lesson(1, 'ریاضی'), lesson(2, 'زیست‌شناسی')],
      now: now,
    );

    expect(insights.learningVelocity, 2.0);
    expect(insights.consistencyScore, 100);
    // The peak hour is rendered as a local clock time. ReviewRepository
    // converts to local before building a SessionDigest, so peakHour (already
    // local here) needs no further conversion for this comparison.
    expect(insights.peakStudyHour, peakHour.hour);
    // Lesson 1 was just reviewed twice (healthy - excluded); lesson 2's only
    // review was 8 days ago, which the retention model marks critical.
    expect(insights.forgettingRiskLessons, 1);
    expect(insights.efficiencyTrend, EfficiencyTrend.stable);
    expect(insights.averageSessionMinutes, 30.0);
    expect(insights.studyStreakDays, 7);

    expect(insights.recommendations, hasLength(1));
    final recommendation = insights.recommendations.single;
    expect(recommendation.lessonId, 2);
    expect(recommendation.lessonName, 'زیست‌شناسی');
    expect(recommendation.urgency, RetentionUrgency.critical);
    expect(recommendation.daysSinceLastReview, 8);
    expect(recommendation.reviewCount, 1);
    expect(recommendation.message, contains('زیست‌شناسی'));
    expect(recommendation.retentionEstimate, lessThan(0.35));
  });

  test('fallback retention measures elapsed time from recorded completion', () {
    final start = referenceNow.subtract(const Duration(days: 8));
    final completedAt = referenceNow.subtract(const Duration(days: 7));
    final insights = service.calculateInsights(
      sessions: [
        session(
          lessonId: 1,
          start: start,
          duration: 1800,
          completedAt: completedAt,
        ),
      ],
      dailyActivity: const [],
      overallStats: stats(reviews: 1, totalSeconds: 1800),
      lessons: [lesson(1, 'ریاضی')],
      now: referenceNow,
    );

    final recommendation = insights.recommendations.single;
    final stabilityDays = 2.0 * (1 + math.sqrt(1));
    expect(recommendation.daysSinceLastReview, 7);
    expect(
      recommendation.retentionEstimate,
      closeTo(math.exp(-7 / stabilityDays), 1e-9),
    );
  });

  test('buckets the peak study hour in local time, not UTC', () {
    // 22:00 local on a machine at a non-zero UTC offset falls on a different
    // UTC hour (and often a different UTC day).
    final lateEvening = DateTime(2026, 8, 28, 22);
    final insights = service.calculateInsights(
      sessions: [
        session(lessonId: 1, start: lateEvening),
        session(
          lessonId: 1,
          start: lateEvening.add(const Duration(minutes: 5)),
        ),
      ],
      dailyActivity: const [],
      overallStats: stats(reviews: 2, totalSeconds: 1200),
      lessons: [lesson(1, 'ریاضی')],
    );

    expect(insights.peakStudyHour, 22);
  });

  test('returns a calm empty state when no reviews have been logged', () {
    final now = DateTime(2026, 8, 28, 14);
    final insights = service.calculateInsights(
      sessions: const [],
      dailyActivity: List.generate(
        7,
        (index) => DailyActivity(
          date: DateTime(
            now.year,
            now.month,
            now.day,
          ).subtract(Duration(days: 6 - index)),
          reviewCount: 0,
          totalSeconds: 0,
        ),
      ),
      overallStats: stats(reviews: 0, totalSeconds: 0),
      lessons: [lesson(1, 'ریاضی'), lesson(2, 'زیست‌شناسی')],
    );

    expect(insights.learningVelocity, 0.0);
    expect(insights.consistencyScore, 0);
    expect(insights.peakStudyHour, isNull);
    expect(insights.forgettingRiskLessons, 0);
    expect(insights.averageSessionMinutes, 0.0);
    expect(insights.studyStreakDays, 0);
    expect(
      insights.recommendations,
      isEmpty,
      reason: 'a lesson with no sessions is "not started", not "at risk"',
    );
  });

  group('recommendations', () {
    final now = DateTime(2026, 8, 28, 14);

    test('never recommends a lesson that was just reviewed', () {
      final insights = service.calculateInsights(
        sessions: [session(lessonId: 1, start: now)],
        dailyActivity: const [],
        overallStats: stats(reviews: 1, totalSeconds: 600),
        lessons: [lesson(1, 'ریاضی')],
        now: now,
      );

      expect(insights.recommendations, isEmpty);
    });

    test(
        'a lesson reviewed many times is flagged less urgently than one '
        'reviewed only once, given the identical idle gap', () {
      // Same 10-day gap since the last review; the only difference is prior
      // review count. This is the exact distinction the flat 7-day threshold
      // could not make - a well-established lesson gets a gentle nudge where
      // a barely-reviewed one gets flagged critical.
      final tenDaysAgo = now.subtract(const Duration(days: 10));
      final insights = service.calculateInsights(
        sessions: [
          for (var i = 0; i < 20; i++)
            session(
              lessonId: 1,
              start: tenDaysAgo.subtract(Duration(days: i * 3)),
            ),
          session(lessonId: 2, start: tenDaysAgo),
        ],
        dailyActivity: const [],
        overallStats: stats(reviews: 21, totalSeconds: 21 * 600),
        lessons: [lesson(1, 'ریاضی'), lesson(2, 'زیست‌شناسی')],
        now: now,
      );

      final byLesson = {
        for (final r in insights.recommendations) r.lessonId: r,
      };
      expect(
        byLesson[2]?.urgency,
        RetentionUrgency.critical,
        reason: 'reviewed once, 10 days idle',
      );
      expect(
        byLesson[1]?.urgency,
        RetentionUrgency.moderate,
        reason: 'reviewed 20 times - the same idle gap is a gentle nudge, '
            'not urgent',
      );
      expect(
        byLesson[1]!.retentionEstimate,
        greaterThan(byLesson[2]!.retentionEstimate),
      );
    });

    test('ranks the most urgent (lowest retention) lesson first', () {
      final insights = service.calculateInsights(
        sessions: [
          session(lessonId: 1, start: now.subtract(const Duration(days: 20))),
          session(lessonId: 2, start: now.subtract(const Duration(days: 6))),
        ],
        dailyActivity: const [],
        overallStats: stats(reviews: 2, totalSeconds: 1200),
        lessons: [lesson(1, 'ریاضی'), lesson(2, 'زیست‌شناسی')],
        now: now,
      );

      expect(
        insights.recommendations.first.lessonId,
        1,
        reason: 'idle 20 days is more urgent than idle 6 days',
      );
    });

    test('caps the list even when many lessons are at risk', () {
      final sessions = <SessionDigest>[];
      final lessons = <Lesson>[];
      for (var id = 1; id <= 6; id++) {
        sessions.add(
          session(lessonId: id, start: now.subtract(const Duration(days: 30))),
        );
        lessons.add(lesson(id, 'درس $id'));
      }

      final insights = service.calculateInsights(
        sessions: sessions,
        dailyActivity: const [],
        overallStats: stats(reviews: 6, totalSeconds: 3600),
        lessons: lessons,
        now: now,
      );

      expect(insights.recommendations, hasLength(3));
    });

    test('skips a lesson that was soft-deleted after the digest was built', () {
      // getSessionDigests() and getAll() run close together but are not one
      // atomic snapshot; a lesson deleted in between would leave a dangling
      // lessonId with no matching Lesson. Recommending a lesson the user can
      // no longer open would be worse than silently omitting it.
      final insights = service.calculateInsights(
        sessions: [
          session(lessonId: 99, start: now.subtract(const Duration(days: 30))),
        ],
        dailyActivity: const [],
        overallStats: stats(reviews: 1, totalSeconds: 600),
        lessons: const [],
        now: now,
      );

      expect(insights.recommendations, isEmpty);
    });

    test(
        'flags the most-neglected lesson when recent attention is lopsided '
        'across otherwise-healthy lessons', () {
      // Both lessons were reviewed today, so both have retention 1.0 (no
      // forgetting-based concern of their own) - the only difference is how
      // much of today's time went to each.
      final insights = service.calculateInsights(
        sessions: [
          session(lessonId: 1, start: now, duration: 3000),
          session(lessonId: 2, start: now, duration: 60),
        ],
        dailyActivity: const [],
        overallStats: stats(reviews: 2, totalSeconds: 3060),
        lessons: [lesson(1, 'ریاضی'), lesson(2, 'شیمی')],
        now: now,
      );

      expect(insights.recommendations, hasLength(1));
      final balance = insights.recommendations.single;
      expect(balance.lessonId, 2);
      expect(balance.reason, RecommendationReason.balance);
      expect(balance.urgency, RetentionUrgency.moderate);
      expect(balance.message, contains('شیمی'));
      expect(
        balance.message,
        contains('ریاضی'),
        reason: 'names the lesson that took most of the time too, not '
            'just the neglected one',
      );
    });

    test(
        'does not flag balance when total recent activity is too small to '
        'judge fairly', () {
      final insights = service.calculateInsights(
        sessions: [
          session(lessonId: 1, start: now, duration: 100),
          session(lessonId: 2, start: now, duration: 5),
        ],
        dailyActivity: const [],
        overallStats: stats(reviews: 2, totalSeconds: 105),
        lessons: [lesson(1, 'ریاضی'), lesson(2, 'شیمی')],
        now: now,
      );

      expect(insights.recommendations, isEmpty);
    });

    test(
        'never shows both a forgetting message and a balance message for '
        'the same lesson', () {
      // Lesson 2 is already critical on its own history; it also happens to
      // have zero time in the last 7 days (idle 20 days). It should show up
      // once, with its own forgetting message - not a second time as "the
      // neglected one" relative to lesson 1.
      final insights = service.calculateInsights(
        sessions: [
          session(lessonId: 1, start: now, duration: 3000),
          session(
            lessonId: 2,
            start: now.subtract(const Duration(days: 20)),
            duration: 600,
          ),
        ],
        dailyActivity: const [],
        overallStats: stats(reviews: 2, totalSeconds: 3600),
        lessons: [lesson(1, 'ریاضی'), lesson(2, 'شیمی')],
        now: now,
      );

      expect(insights.recommendations, hasLength(1));
      expect(insights.recommendations.single.lessonId, 2);
      expect(
        insights.recommendations.single.reason,
        RecommendationReason.forgetting,
      );
    });

    test(
        'reserves a slot for a balance insight instead of always filling '
        'all three with forgetting risks', () {
      // Three lessons idle long enough to all be critical on their own -
      // without a reservation, all three would fill the capped list. A
      // fourth and fifth lesson, both reviewed today (healthy), split this
      // week's actual study time very unevenly.
      final insights = service.calculateInsights(
        sessions: [
          session(lessonId: 1, start: now.subtract(const Duration(days: 32))),
          session(lessonId: 2, start: now.subtract(const Duration(days: 31))),
          session(lessonId: 3, start: now.subtract(const Duration(days: 30))),
          session(lessonId: 4, start: now, duration: 30),
          session(lessonId: 5, start: now, duration: 4000),
        ],
        dailyActivity: const [],
        overallStats: stats(reviews: 5, totalSeconds: 4030),
        lessons: [
          lesson(1, 'درس ۱'),
          lesson(2, 'درس ۲'),
          lesson(3, 'درس ۳'),
          lesson(4, 'درس ۴'),
          lesson(5, 'درس ۵'),
        ],
        now: now,
      );

      expect(insights.recommendations, hasLength(3));
      final reasons = insights.recommendations.map((r) => r.reason).toList();
      expect(
        reasons.where((r) => r == RecommendationReason.forgetting).length,
        2,
        reason: 'only the 2 most urgent forgetting risks fit once a slot '
            'is reserved',
      );
      expect(reasons.where((r) => r == RecommendationReason.balance).length, 1);
      // The most urgent two, not an arbitrary two.
      expect(insights.recommendations[0].lessonId, 1);
      expect(insights.recommendations[1].lessonId, 2);
      expect(insights.recommendations[2].lessonId, 4);
    });
  });

  group('streaks and week-over-week trend', () {
    DailyActivity day(DateTime date, {int reviewCount = 0}) {
      return DailyActivity(
        date: date,
        reviewCount: reviewCount,
        totalSeconds: reviewCount * 600,
      );
    }

    test('longest streak can exceed the current (still-active) streak', () {
      final start = DateTime(2026, 8, 1);
      // Active Aug 1-5 (5 days), gap Aug 6-7, active Aug 8-9 (2 days,
      // running up to "today"). Longest run is 5, current run is 2.
      final activity = [
        for (var i = 0; i < 5; i++)
          day(start.add(Duration(days: i)), reviewCount: 2),
        day(start.add(const Duration(days: 5)), reviewCount: 0),
        day(start.add(const Duration(days: 6)), reviewCount: 0),
        day(start.add(const Duration(days: 7)), reviewCount: 1),
        day(start.add(const Duration(days: 8)), reviewCount: 1),
      ];

      final insights = service.calculateInsights(
        sessions: const [],
        dailyActivity: activity,
        overallStats: stats(reviews: 12, totalSeconds: 7200),
        lessons: const [],
        // The fixture ends on Aug 9; without a clock the run is measured
        // against the real today instead of the day the list ends on.
        now: start.add(const Duration(days: 8)),
      );

      expect(insights.studyStreakDays, 2);
      expect(insights.longestStreakDays, 5);
    });

    test('an empty today does not reset a live streak', () {
      // 22 consecutive active days ending yesterday, today still empty.
      // The day has not ended, so the streak is 22, not 0.
      final today = DateTime(2026, 8, 28);
      final activity = [
        for (var i = 22; i >= 1; i--)
          day(today.subtract(Duration(days: i)), reviewCount: 2),
        day(today, reviewCount: 0),
      ];

      final insights = service.calculateInsights(
        sessions: const [],
        dailyActivity: activity,
        overallStats: stats(reviews: 44, totalSeconds: 26400),
        lessons: const [],
        now: today,
      );

      expect(insights.studyStreakDays, 22);
      expect(insights.longestStreakDays, 22);
    });

    test('computes week-over-week review change from the trailing 14 days', () {
      final start = DateTime(2026, 8, 1);
      // Previous week: 2 reviews/day * 7 = 14. Current week: 3/day * 7 = 21.
      // (21 - 14) / 14 * 100 = 50%.
      final activity = [
        for (var i = 0; i < 7; i++)
          day(start.add(Duration(days: i)), reviewCount: 2),
        for (var i = 7; i < 14; i++)
          day(start.add(Duration(days: i)), reviewCount: 3),
      ];

      final insights = service.calculateInsights(
        sessions: const [],
        dailyActivity: activity,
        overallStats: stats(reviews: 14 + 21, totalSeconds: 0),
        lessons: const [],
      );

      expect(insights.weekOverWeekReviewChangePercent, 50);
    });

    test('is null with fewer than 14 days of activity history', () {
      final activity = List.generate(
        13,
        (i) => day(DateTime(2026, 8, 1).add(Duration(days: i)), reviewCount: 1),
      );

      final insights = service.calculateInsights(
        sessions: const [],
        dailyActivity: activity,
        overallStats: stats(reviews: 13, totalSeconds: 0),
        lessons: const [],
      );

      expect(insights.weekOverWeekReviewChangePercent, isNull);
    });

    test(
        'is null (not a divide-by-zero) when the previous week had no '
        'reviews but this week does', () {
      final start = DateTime(2026, 8, 1);
      final activity = [
        for (var i = 0; i < 7; i++) day(start.add(Duration(days: i))),
        for (var i = 7; i < 14; i++)
          day(start.add(Duration(days: i)), reviewCount: 2),
      ];

      final insights = service.calculateInsights(
        sessions: const [],
        dailyActivity: activity,
        overallStats: stats(reviews: 14, totalSeconds: 0),
        lessons: const [],
      );

      expect(insights.weekOverWeekReviewChangePercent, isNull);
    });

    test('is exactly 0 when both weeks had no reviews at all', () {
      final start = DateTime(2026, 8, 1);
      final activity = List.generate(
        14,
        (i) => day(start.add(Duration(days: i))),
      );

      final insights = service.calculateInsights(
        sessions: const [],
        dailyActivity: activity,
        overallStats: stats(reviews: 0, totalSeconds: 0),
        lessons: const [],
      );

      expect(insights.weekOverWeekReviewChangePercent, 0);
    });

    test('leading unobserved days do not fake an improving trend', () {
      // Ten zero-filled days before the learner's first session, then eight
      // days of a steady two reviews. The full series' midpoint falls inside
      // the zeros, which made the old half-over-half comparison read
      // «improving»; the observed window is flat, so the honest answer is
      // stable.
      final start = DateTime(2026, 7, 1);
      final activity = [
        for (var i = 0; i < 10; i++) day(start.add(Duration(days: i))),
        for (var i = 10; i < 18; i++)
          day(start.add(Duration(days: i)), reviewCount: 2),
      ];

      final insights = service.calculateInsights(
        sessions: const [],
        dailyActivity: activity,
        overallStats: stats(reviews: 16, totalSeconds: 9600),
        lessons: const [],
      );

      expect(insights.efficiencyTrend, EfficiencyTrend.stable);
    });
  });
}
