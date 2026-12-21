import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/features/statistics/models/range_stats.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/shared/models/session_digest.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/features/statistics/services/analytics_service.dart';
import 'package:study_review_tracker/features/statistics/services/burnout_predictor.dart';
import 'package:study_review_tracker/features/statistics/widgets/hud_bar.dart';

// The burnout card is a hint, not a diagnosis: its weights are uncalibrated
// and its labels only ever see study logs. Every string the user can read
// must say so - factor copy opens with «نشانهٔ» (an observed sign), the level
// is voiced as a likelihood, and the next step is a «پیشنهاد».
void main() {
  AnalyticsInsights insightsFor({
    EfficiencyTrend trend = EfficiencyTrend.stable,
    int streak = 0,
    int longest = 0,
    int? wow,
    int observed = 30,
  }) {
    return AnalyticsInsights(
      learningVelocity: 1.0,
      consistencyScore: 50,
      peakStudyHour: 9,
      forgettingRiskLessons: 0,
      efficiencyTrend: trend,
      averageSessionMinutes: 25,
      studyStreakDays: streak,
      longestStreakDays: longest,
      weekOverWeekReviewChangePercent: wow,
      observedDays: observed,
      recommendations: const [],
    );
  }

  List<DailyActivity> activeDays(int count) {
    return List.generate(
      count,
      (i) => DailyActivity(
        date: DateTime(2026, 10, 1 - (count - 1 - i)),
        reviewCount: 1,
        totalSeconds: 3600,
      ),
    );
  }

  List<DailyActivity> zeroDays(int count) {
    return List.generate(
      count,
      (i) => DailyActivity(
        date: DateTime(2026, 10, 1 - (count - 1 - i)),
        reviewCount: 0,
        totalSeconds: 0,
      ),
    );
  }

  List<SessionDigest> variedSessions() {
    return const [100, 900, 5000, 200, 3000]
        .asMap()
        .entries
        .map(
          (e) => SessionDigest(
            lessonId: 1,
            startedAt: DateTime(2026, 9, 1 + e.key),
            durationSeconds: e.value,
          ),
        )
        .toList();
  }

  List<SessionDigest> uniformSessions(int count) {
    return List.generate(
      count,
      (i) => SessionDigest(
        lessonId: 1,
        startedAt: DateTime(2026, 9, 1 + i),
        durationSeconds: 900,
      ),
    );
  }

  group('factor copy', () {
    test('every factor reads as an observed sign', () {
      final risk = const BurnoutPredictor().analyze(
        dailyActivity: [...zeroDays(10), ...activeDays(20)],
        sessions: variedSessions(),
        insights: insightsFor(
          trend: EfficiencyTrend.declining,
          streak: 3,
          longest: 20,
          wow: -20,
        ),
        dailyGoalMinutes: 60,
      );

      expect(risk.factors, hasLength(6));
      for (final factor in risk.factors) {
        expect(
          factor.description,
          startsWith('نشانهٔ '),
          reason: 'factor ${factor.name}: ${factor.description}',
        );
      }
    });

    test('missing-data factors admit it instead of inventing a sign', () {
      final risk = const BurnoutPredictor().analyze(
        dailyActivity: const [],
        sessions: const [],
        insights: insightsFor(observed: 0),
      );

      final unavailable = const {
        'دادهٔ ناکافی برای محاسبه',
        'تاریخچهٔ ناکافی',
        'دادهٔ ناکافی',
        'جلسات ناکافی',
        'بدون هدف روزانه',
      };
      var admitted = 0;
      for (final factor in risk.factors) {
        final isSign = factor.description.startsWith('نشانهٔ ');
        final isUnavailable = unavailable.contains(factor.description);
        expect(
          isSign || isUnavailable,
          isTrue,
          reason: 'factor ${factor.name}: ${factor.description}',
        );
        if (isUnavailable) admitted++;
      }

      // No history at all: the card must say so where it can, instead of
      // dressing a default value up as a sign.
      expect(admitted, greaterThanOrEqualTo(4));
    });
  });

  group('recommended action', () {
    test('opens with پیشنهاد on every level', () {
      final high = const BurnoutPredictor().analyze(
        dailyActivity: zeroDays(30),
        sessions: variedSessions(),
        insights: insightsFor(
          trend: EfficiencyTrend.declining,
          streak: 0,
          longest: 30,
          wow: -50,
        ),
      );
      final medium = const BurnoutPredictor().analyze(
        dailyActivity: [...zeroDays(12), ...activeDays(18)],
        sessions: uniformSessions(5),
        insights: insightsFor(
          trend: EfficiencyTrend.declining,
          streak: 5,
          longest: 20,
          wow: -20,
        ),
      );
      final low = const BurnoutPredictor().analyze(
        dailyActivity: activeDays(30),
        sessions: uniformSessions(5),
        insights: insightsFor(
          trend: EfficiencyTrend.improving,
          streak: 30,
          longest: 30,
          wow: 20,
        ),
        dailyGoalMinutes: 60,
      );

      expect(high.level, BurnoutRiskLevel.high);
      expect(medium.level, BurnoutRiskLevel.medium);
      expect(low.level, BurnoutRiskLevel.low);
      for (final risk in [high, medium, low]) {
        expect(
          risk.recommendedAction,
          startsWith('پیشنهاد: '),
          reason: '${risk.level}: ${risk.recommendedAction}',
        );
      }
    });

    test('the calm-week sentence is fixed, not «مسیره»', () {
      final low = const BurnoutPredictor().analyze(
        dailyActivity: activeDays(30),
        sessions: uniformSessions(5),
        insights: insightsFor(
          trend: EfficiencyTrend.improving,
          streak: 30,
          longest: 30,
          wow: 20,
        ),
        dailyGoalMinutes: 60,
      );

      expect(low.recommendedAction, isNot(contains('مسیره')));
      expect(low.recommendedAction, contains('در مسیر'));
    });
  });

  group('session duration evidence', () {
    final now = DateTime(2026, 11, 18, 12);

    BurnoutFactor varianceFor(List<SessionDigest> sessions) {
      final risk = const BurnoutPredictor().analyze(
        dailyActivity: const [],
        sessions: sessions,
        insights: insightsFor(observed: 0),
        now: now,
      );
      return risk.factors
          .singleWhere((factor) => factor.name == 'sessionVariance');
    }

    test('recent window is independent of repository row order', () {
      final sessions = [
        for (var i = 0; i < 35; i++)
          SessionDigest(
            lessonId: i % 3,
            startedAt: now.subtract(Duration(days: 35 - i)),
            // The oldest five deliberately have a different distribution, so
            // taking the last 30 input rows would change the baseline when
            // the repository returns the same rows in reverse order.
            durationSeconds: i < 5 ? 100 : 3000,
          ),
      ];

      final chronological = varianceFor(sessions);
      final reversedRows = varianceFor(sessions.reversed.toList());

      // The latest 30 sessions all have the same duration; the five older
      // values must not leak into the selected evidence window.
      expect(chronological.value, 0);
      expect(reversedRows.value, chronological.value);
      expect(reversedRows.severity, chronological.severity);
      expect(reversedRows.description, chronological.description);
    });

    test('synthetic quick-review credits are not measured durations', () {
      final measured = [
        for (var i = 0; i < 5; i++)
          SessionDigest(
            lessonId: 1,
            startedAt: now.subtract(Duration(days: i + 1)),
            durationSeconds: 900,
            source: SessionSource.timed,
          ),
      ];
      final quickCredits = [
        for (var i = 0; i < 5; i++)
          SessionDigest(
            lessonId: 1,
            startedAt: now.add(Duration(days: i + 1)),
            durationSeconds: 900 + i * 5000,
            source: SessionSource.quick,
          ),
      ];

      final baseline = varianceFor(measured);
      final withQuickCredits = varianceFor([...measured, ...quickCredits]);

      expect(baseline.value, 0);
      expect(withQuickCredits.value, baseline.value);
      expect(withQuickCredits.severity, baseline.severity);

      final variedTimed = varianceFor([
        ...measured,
        for (var i = 0; i < 5; i++)
          SessionDigest(
            lessonId: 1,
            startedAt: now.add(Duration(days: i + 1)),
            durationSeconds: 900 + i * 5000,
            source: SessionSource.timed,
          ),
      ]);
      expect(variedTimed.value, greaterThan(baseline.value));

      final unknownHistorical = varianceFor([
        ...measured,
        for (var i = 0; i < 5; i++)
          SessionDigest(
            lessonId: 1,
            startedAt: now.add(Duration(days: i + 1)),
            durationSeconds: 900 + i * 5000,
          ),
      ]);
      expect(unknownHistorical.value, greaterThan(baseline.value));
    });
  });

  group('HUD vocabulary', () {
    testWidgets('the level is voiced as a likelihood, not a verdict',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1366, 900);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HudBar(
              today: const PeriodSummary(
                label: 'امروز',
                reviewCount: 0,
                totalSeconds: 0,
              ),
              goalMinutes: 250,
              range: StatsRange.month,
              onRangeChanged: (_) {},
              longestStreak: 0,
              currentStreak: 0,
              riskCount: 0,
              burnout: const BurnoutRisk(
                level: BurnoutRiskLevel.high,
                factors: [],
                score: 0.8,
                recommendedAction: 'پیشنهاد: هدف روزانه را کاهش دهید',
              ),
            ),
          ),
        ),
      );

      expect(find.text('احتمال فرسودگی بالا'), findsOneWidget);
      expect(
        find.byTooltip('پیشنهاد: هدف روزانه را کاهش دهید'),
        findsOneWidget,
      );
    });
  });
}
