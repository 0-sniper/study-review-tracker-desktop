import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/models/session_digest.dart';
import 'package:study_review_tracker/models/statistics.dart';
import 'package:study_review_tracker/services/analytics_service.dart';
import 'package:study_review_tracker/services/burnout_predictor.dart';

void main() {
  final reference = DateTime(2026, 10, 1, 12);

  const stats = OverallStats(
    totalLessons: 1,
    totalReviews: 1,
    totalSeconds: 3600,
    mostReviewed: null,
    perLesson: [],
    today: PeriodSummary(label: 'x', reviewCount: 0, totalSeconds: 0),
    thisWeek: PeriodSummary(label: 'x', reviewCount: 0, totalSeconds: 0),
    thisMonth: PeriodSummary(label: 'x', reviewCount: 0, totalSeconds: 0),
  );

  // ReviewRepository.getDailyActivity hands over a contiguous, zero-filled
  // 90-day window that ends today. A learner who started three weeks ago
  // therefore still gets 90 entries - but only 21 of those days belong to
  // their observed history.
  List<DailyActivity> zeroFilledWindow({required int activeDays}) {
    return List.generate(90, (i) {
      final daysAgo = 89 - i;
      return DailyActivity(
        date: DateTime(2026, 10, 1).subtract(Duration(days: daysAgo)),
        reviewCount: daysAgo < activeDays ? 4 : 0,
        totalSeconds: daysAgo < activeDays ? 1800 : 0,
      );
    });
  }

  AnalyticsInsights insightsFor(List<DailyActivity> daily) =>
      AnalyticsService().calculateInsights(
        sessions: const [],
        dailyActivity: daily,
        overallStats: stats,
        lessons: const [],
        now: reference,
      );

  group('observedDays counts from the first active day', () {
    test('a three-week history is observed as three weeks', () {
      final insights = insightsFor(zeroFilledWindow(activeDays: 21));

      expect(insights.observedDays, 21);
    });

    test('a learner who never studied has nothing observed', () {
      final insights = insightsFor(zeroFilledWindow(activeDays: 0));

      expect(insights.observedDays, 0);
    });

    test('the span keeps running through later inactive days', () {
      // One active day, three weeks ago, then silence. The span is the whole
      // stretch since that first day - the silent tail is observed inactivity,
      // which is exactly the signal burnout analysis needs to see.
      final daily = zeroFilledWindow(activeDays: 0);
      daily[60] = DailyActivity(
        date: daily[60].date,
        reviewCount: 4,
        totalSeconds: 1800,
      );

      final insights = insightsFor(daily);

      expect(insights.observedDays, 30);
    });
  });

  group('consistency is judged over the observed window', () {
    test('a uniform three-week history reads as fully consistent', () {
      final insights = insightsFor(zeroFilledWindow(activeDays: 21));

      // Every observed day carries the same load, so there is no variation to
      // penalise. The zero-filled days before the first session are not the
      // learner's history and must not dilute the score.
      expect(insights.consistencyScore, 100);
    });

    test(
      'one heavier day among uniform days lowers the score, not zeroes it',
      () {
        final daily = zeroFilledWindow(activeDays: 21);
        daily[89] = DailyActivity(
          date: daily[89].date,
          reviewCount: 8,
          totalSeconds: 3600,
        );

        final insights = insightsFor(daily);

        // The variation is real and modest: it must show up as a reduced score,
        // not be washed out by the zero-filled pre-history.
        expect(insights.consistencyScore, lessThan(100));
        expect(insights.consistencyScore, greaterThan(0));
      },
    );

    test('no active days at all reads as no consistency signal', () {
      final insights = insightsFor(zeroFilledWindow(activeDays: 0));

      expect(insights.consistencyScore, 0);
    });
  });

  group('burnout reads the observed window, not the zero-filled prefix', () {
    final sessions = List.generate(
      5,
      (i) => SessionDigest(
        lessonId: 1,
        startedAt: DateTime(2026, 9, 1 + i),
        durationSeconds: 900,
      ),
    );

    BurnoutFactor factorOf(BurnoutRisk risk, String name) =>
        risk.factors.firstWhere((f) => f.name == name);

    test('pre-history days are not counted as zero days', () {
      final daily = zeroFilledWindow(activeDays: 21);
      final insights = insightsFor(daily);
      final risk = const BurnoutPredictor().analyze(
        dailyActivity: daily,
        sessions: sessions,
        insights: insights,
      );

      final zeroDays = factorOf(risk, 'zeroDays');

      // Every observed day carries study time: the quiet days before the
      // first session are unobserved, not relapses.
      expect(zeroDays.severity, 0);
      expect(zeroDays.description, contains('۰ از ۲۱'));
    });

    test('silence inside the observed window still counts as zero days', () {
      // 24 active days, then six silent days, with 60 unobserved days before
      // the first session. Only the six silent ones are a disengagement
      // signal - and they must survive the window trim.
      final daily = zeroFilledWindow(activeDays: 0);
      for (var i = 60; i < 84; i++) {
        daily[i] = DailyActivity(
          date: daily[i].date,
          reviewCount: 4,
          totalSeconds: 1800,
        );
      }
      final insights = insightsFor(daily);

      expect(insights.observedDays, 30);

      final risk = const BurnoutPredictor().analyze(
        dailyActivity: daily,
        sessions: sessions,
        insights: insights,
      );

      final zeroDays = factorOf(risk, 'zeroDays');

      expect(zeroDays.description, contains('۶ از ۳۰'));
      expect(zeroDays.severity, greaterThan(0));
    });

    test(
      'a three-day-old learner is judged on three days of goal adherence',
      () {
        final daily = zeroFilledWindow(activeDays: 3);
        final insights = insightsFor(daily);
        final risk = const BurnoutPredictor().analyze(
          dailyActivity: daily,
          sessions: sessions,
          insights: insights,
          dailyGoalMinutes: 60,
        );

        final goal = factorOf(risk, 'goalAdherence');

        // 30 of 60 minutes on each of the three observed days.
        expect(goal.value, closeTo(0.5, 1e-9));
        expect(goal.description, contains('۳ روز اخیر'));
      },
    );

    test('the streak-break signal waits until two weeks are observed', () {
      final daily = zeroFilledWindow(activeDays: 10);
      final insights = insightsFor(daily);

      expect(insights.observedDays, 10);

      final risk = const BurnoutPredictor().analyze(
        dailyActivity: daily,
        sessions: sessions,
        insights: insights,
      );

      final streak = factorOf(risk, 'streakBreaks');

      // Ten days is below the two-week floor: no verdict, and crucially not a
      // verdict computed against the 90-day window the learner never lived.
      expect(streak.severity, 0);
      expect(streak.description, 'دادهٔ ناکافی برای محاسبه');
    });
  });
}
