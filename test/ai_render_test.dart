import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/features/statistics/models/range_stats.dart';
import 'package:study_review_tracker/shared/models/session_digest.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/features/statistics/services/analytics_service.dart';
import 'package:study_review_tracker/features/statistics/services/burnout_predictor.dart';
import 'package:study_review_tracker/features/statistics/services/smart_recommender.dart';
import 'package:study_review_tracker/shared/theme/app_theme.dart';
import 'package:study_review_tracker/features/statistics/widgets/hud_bar.dart';
import 'package:study_review_tracker/features/statistics/widgets/statistics_tab.dart';

// The AI outputs must surface in the UI: the burnout assessment feeds the
// sticky HUD's study-status fact (with the risk count riding in its
// tooltip), and the top smart recommendation gets a "read next" card at
// the top of the statistics page. Both stay hidden when there is nothing
// to say.
void main() {
  const lessons = [
    Lesson(lessonId: 1, name: 'زیست‌شناسی', createdAt: '2026-01-01T00:00:00Z'),
    Lesson(lessonId: 2, name: 'شیمی', createdAt: '2026-01-01T00:00:00Z'),
  ];

  const stats = OverallStats(
    totalLessons: 2,
    totalReviews: 59,
    totalSeconds: 85986,
    mostReviewed: null,
    perLesson: [],
    today: PeriodSummary(label: 'امروز', reviewCount: 2, totalSeconds: 3720),
    thisWeek:
        PeriodSummary(label: 'این هفته', reviewCount: 12, totalSeconds: 30000),
    thisMonth:
        PeriodSummary(label: 'این ماه', reviewCount: 57, totalSeconds: 85200),
  );

  const baseInsights = AnalyticsInsights(
    learningVelocity: 0.2,
    consistencyScore: 84,
    peakStudyHour: 9,
    forgettingRiskLessons: 0,
    efficiencyTrend: EfficiencyTrend.improving,
    averageSessionMinutes: 24,
    studyStreakDays: 12,
    longestStreakDays: 19,
    weekOverWeekReviewChangePercent: 12,
    recommendations: [],
  );

  Future<void> pumpHud(
    WidgetTester tester, {
    BurnoutRisk? burnout,
    int riskCount = 0,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1366, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HudBar(
            today: const PeriodSummary(
              label: 'امروز',
              reviewCount: 2,
              totalSeconds: 3720,
            ),
            goalMinutes: 250,
            range: StatsRange.month,
            onRangeChanged: (_) {},
            longestStreak: 19,
            currentStreak: 12,
            riskCount: riskCount,
            burnout: burnout,
          ),
        ),
      ),
    );
  }

  group('HudBar burnout fact', () {
    // The bar carries one status fact, not two: the risk count and the
    // burnout level share the وضعیت مطالعه fact, so the level decides the
    // headline and the count rides in its tooltip.
    const calm = BurnoutRisk(
      level: BurnoutRiskLevel.low,
      factors: [],
      score: 0.18,
      recommendedAction: 'روی ثبات هفتگی بمانید',
    );
    const falling = BurnoutRisk(
      level: BurnoutRiskLevel.low,
      factors: [
        BurnoutFactor(
          name: 'efficiencyTrend',
          description: 'نشانهٔ روند کارایی: کاهشی',
          severity: 0.8,
          value: -0.4,
        ),
      ],
      score: 0.34,
      recommendedAction: 'حجم جلسات را سبک‌تر کنید',
    );
    const watchful = BurnoutRisk(
      level: BurnoutRiskLevel.low,
      factors: [
        BurnoutFactor(
          name: 'weekOverWeek',
          description: 'نشانهٔ افت هفته‌به‌هفته',
          severity: 0.9,
          value: -0.5,
        ),
      ],
      score: 0.4,
      recommendedAction: 'این هفته یک جلسه برای درس ضعیف بگذارید',
    );
    const medium = BurnoutRisk(
      level: BurnoutRiskLevel.medium,
      factors: [],
      score: 0.5,
      recommendedAction: 'امروز را سبک بگیرید',
    );
    const high = BurnoutRisk(
      level: BurnoutRiskLevel.high,
      factors: [],
      score: 0.7,
      recommendedAction: 'هدف روزانه را کاهش دهید',
    );

    /// The 30px dot behind an icon, where the fact's tone lives.
    Color accentOf(WidgetTester tester, IconData icon) {
      final containers = tester.widgetList<Container>(
        find.ancestor(of: find.byIcon(icon), matching: find.byType(Container)),
      );
      for (final container in containers) {
        final decoration = container.decoration;
        if (decoration is BoxDecoration &&
            decoration.shape == BoxShape.circle) {
          return decoration.color!;
        }
      }
      fail('no circular accent dot above $icon');
    }

    testWidgets('keeps a calm routine visible and folds the risk fact in', (
      tester,
    ) async {
      await pumpHud(tester, burnout: calm);

      // A low level is no longer silence: there is always a status fact once
      // an assessment exists.
      expect(find.text('روال منظم است'), findsOneWidget);
      expect(find.text('وضعیت مطالعه'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_outline_rounded), findsOneWidget);
      expect(
        accentOf(tester, Icons.check_circle_outline_rounded),
        ChartColors.positive.withValues(alpha: 0.20),
      );

      // The merge: the risk fact's own strings are gone, and the count
      // survives only in the tooltip.
      expect(find.text('همه امن'), findsNothing);
      expect(find.text('درس‌های در خطر'), findsNothing);

      // Still one 52px row, and the value stays on a single line.
      expect(tester.getSize(find.byType(HudBar)).height, HudBar.height);
      expect(tester.widget<Text>(find.text('روال منظم است')).maxLines, 1);
    });

    testWidgets('reads a strong efficiency or week factor as a fall', (
      tester,
    ) async {
      await pumpHud(tester, burnout: falling);
      expect(find.text('روند مطالعه کاهشی'), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
      expect(
        accentOf(tester, Icons.warning_amber_rounded),
        ChartColors.amber.withValues(alpha: 0.20),
      );

      // weekOverWeek is the other watch factor: either one reads as a trend.
      await pumpHud(tester, burnout: watchful);
      expect(find.text('روند مطالعه کاهشی'), findsOneWidget);

      // Exactly 0.5 is not over the line.
      await pumpHud(
        tester,
        burnout: const BurnoutRisk(
          level: BurnoutRiskLevel.low,
          factors: [
            BurnoutFactor(
              name: 'efficiencyTrend',
              description: 'مرزی',
              severity: 0.5,
              value: -0.2,
            ),
          ],
          score: 0.3,
          recommendedAction: 'ثبات را حفظ کنید',
        ),
      );
      expect(find.text('روند مطالعه کاهشی'), findsNothing);
      expect(find.text('روال منظم است'), findsOneWidget);

      // Only those two factors read as a falling trend.
      await pumpHud(
        tester,
        burnout: const BurnoutRisk(
          level: BurnoutRiskLevel.low,
          factors: [
            BurnoutFactor(
              name: 'streakBreak',
              description: 'وقفه در روند',
              severity: 0.9,
              value: -0.9,
            ),
          ],
          score: 0.3,
          recommendedAction: 'روند را دوباره بسازید',
        ),
      );
      expect(find.text('روند مطالعه کاهشی'), findsNothing);
      expect(find.text('روال منظم است'), findsOneWidget);
    });

    testWidgets('shows each elevated level with its own bedtime tone', (
      tester,
    ) async {
      await pumpHud(tester, burnout: medium);
      expect(find.text('احتمال فرسودگی متوسط'), findsOneWidget);
      expect(find.byIcon(Icons.bedtime_outlined), findsOneWidget);
      expect(
        accentOf(tester, Icons.bedtime_outlined),
        ChartColors.amber.withValues(alpha: 0.20),
      );
      expect(find.byTooltip('امروز را سبک بگیرید'), findsOneWidget);

      await pumpHud(tester, burnout: high);
      expect(find.text('احتمال فرسودگی بالا'), findsOneWidget);
      expect(
        accentOf(tester, Icons.bedtime_outlined),
        ChartColors.negative.withValues(alpha: 0.20),
      );
      // The assessor's next step travels with the fact: the bar has room for
      // the level only, so the action is the fact's tooltip rather than more
      // chrome.
      expect(find.byTooltip('هدف روزانه را کاهش دهید'), findsOneWidget);
    });

    testWidgets('hides the status fact while there is no analysis', (
      tester,
    ) async {
      await pumpHud(tester);
      expect(find.text('وضعیت مطالعه'), findsNothing);
      expect(find.text('روال منظم است'), findsNothing);
      expect(find.text('احتمال فرسودگی بالا'), findsNothing);
      expect(find.text('احتمال فرسودگی متوسط'), findsNothing);
    });

    testWidgets('carries the count in the tooltip only when one is at risk', (
      tester,
    ) async {
      await pumpHud(tester, burnout: calm);
      expect(find.byTooltip(calm.recommendedAction), findsOneWidget);
      expect(
        find.byTooltip('${calm.recommendedAction}\n${faNum(3)} درس در خطر'),
        findsNothing,
      );

      await pumpHud(tester, burnout: calm, riskCount: 3);
      expect(
        find.byTooltip('${calm.recommendedAction}\n${faNum(3)} درس در خطر'),
        findsOneWidget,
      );

      // A blank action adds no tooltip at all (the existing empty rule).
      await pumpHud(
        tester,
        burnout: const BurnoutRisk(
          level: BurnoutRiskLevel.low,
          factors: [],
          score: 0.1,
          recommendedAction: '   ',
        ),
      );
      expect(
        find.ancestor(
          of: find.text('روال منظم است'),
          matching: find.byType(Tooltip),
        ),
        findsNothing,
      );
    });

    testWidgets('gives each state exactly one icon', (tester) async {
      const icons = [
        Icons.check_circle_outline_rounded,
        Icons.warning_amber_rounded,
        Icons.bedtime_outlined,
      ];
      Future<void> expectIcon(BurnoutRisk burnout, IconData icon) async {
        await pumpHud(tester, burnout: burnout);
        expect(find.byIcon(icon), findsOneWidget, reason: '$burnout');
        for (final other in icons) {
          if (other != icon) {
            expect(
              find.byIcon(other),
              findsNothing,
              reason: '$burnout / $other',
            );
          }
        }
      }

      await expectIcon(calm, Icons.check_circle_outline_rounded);
      await expectIcon(falling, Icons.warning_amber_rounded);
      await expectIcon(medium, Icons.bedtime_outlined);
      await expectIcon(high, Icons.bedtime_outlined);
    });
  });

  group('next-read card', () {
    Future<void> pumpTab(
      WidgetTester tester,
      AnalyticsInsights insights,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1366, 900);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatisticsTab(
              stats: stats,
              dailyActivity: const [],
              sessionDigests: const [],
              lessons: lessons,
              insights: insights,
              dailyGoalMinutes: 250,
              now: DateTime(2026, 10, 1),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('surfaces the top smart recommendation', (tester) async {
      const insights = AnalyticsInsights(
        learningVelocity: 0.2,
        consistencyScore: 84,
        peakStudyHour: 9,
        forgettingRiskLessons: 0,
        efficiencyTrend: EfficiencyTrend.improving,
        averageSessionMinutes: 24,
        studyStreakDays: 12,
        longestStreakDays: 19,
        weekOverWeekReviewChangePercent: 12,
        recommendations: [],
        smartRecommendations: [
          SmartRecommendation(
            lesson: Lesson(
              lessonId: 2,
              name: 'شیمی',
              createdAt: '2026-01-01T00:00:00Z',
            ),
            score: 0.8,
            signals: {'retention': 1.0},
            primaryReason: 'retention',
            explanation: 'این درس در خطر فراموشی است.',
          ),
        ],
      );
      await pumpTab(tester, insights);
      expect(find.text('بعدی بخوان'), findsOneWidget);
      expect(find.text('شیمی'), findsWidgets);
    });

    testWidgets('stays hidden when there is no recommendation', (tester) async {
      await pumpTab(tester, baseInsights);
      expect(find.text('بعدی بخوان'), findsNothing);
      expect(find.text('پیشنهادهای مرور'), findsNothing);
    });
  });

  // The other half of the advice card: the analytics pass's own lesson
  // recommendations. They were computed on every refresh and shown nowhere -
  // the HUD carried the risk *count*, never the sentences. These tests run
  // the real [AnalyticsService] over a real history and check what reaches
  // the screen.
  group('advice card', () {
    AnalyticsInsights realInsights({
      required List<Lesson> scenarioLessons,
      required List<SessionDigest> digests,
      required DateTime now,
    }) =>
        AnalyticsService().calculateInsights(
          sessions: digests,
          dailyActivity: [
            for (var i = 29; i >= 0; i--)
              DailyActivity(
                date: DateTime(now.year, now.month, now.day)
                    .subtract(Duration(days: i)),
                reviewCount: i.isEven ? 2 : 1,
                totalSeconds: i.isEven ? 2400 : 1200,
              ),
          ],
          overallStats: OverallStats(
            totalLessons: scenarioLessons.length,
            totalReviews: digests.length,
            totalSeconds: digests.fold<int>(
              0,
              (sum, digest) => sum + digest.durationSeconds,
            ),
            mostReviewed: null,
            perLesson: const [],
            today: const PeriodSummary(
              label: 'امروز',
              reviewCount: 0,
              totalSeconds: 0,
            ),
            thisWeek: const PeriodSummary(
              label: 'هفته',
              reviewCount: 0,
              totalSeconds: 0,
            ),
            thisMonth: const PeriodSummary(
              label: 'ماه',
              reviewCount: 0,
              totalSeconds: 0,
            ),
          ),
          lessons: scenarioLessons,
          now: now,
          baseIntervalsDays: const [7, 14, 45],
          dailyGoalMinutes: 60,
        );

    Future<void> pumpTab(
      WidgetTester tester,
      AnalyticsInsights insights, {
      List<Lesson> scenarioLessons = lessons,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1366, 900);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatisticsTab(
              stats: stats,
              dailyActivity: const [],
              sessionDigests: const [],
              lessons: scenarioLessons,
              insights: insights,
              dailyGoalMinutes: 250,
              now: DateTime(2026, 10, 1),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('renders the recommendations the real service computed',
        (tester) async {
      const scenarioLessons = [
        Lesson(lessonId: 1, name: 'ریاضی', createdAt: '2026-01-01T00:00:00Z'),
        Lesson(lessonId: 2, name: 'شیمی', createdAt: '2026-01-01T00:00:00Z'),
        Lesson(lessonId: 3, name: 'فیزیک', createdAt: '2026-01-01T00:00:00Z'),
      ];
      final now = DateTime(2026, 3, 1, 12);
      final digests = [
        // Gone for a month: critical retention through the fallback model.
        SessionDigest(
          lessonId: 1,
          startedAt: now.subtract(const Duration(days: 30)),
          durationSeconds: 1200,
        ),
        // Slipping: five days, one review.
        SessionDigest(
          lessonId: 3,
          startedAt: now.subtract(const Duration(days: 5)),
          durationSeconds: 1200,
        ),
        // The lesson this week's attention actually went to.
        for (var i = 0; i < 3; i++)
          SessionDigest(
            lessonId: 2,
            startedAt: now.subtract(Duration(days: 1 + i, hours: i)),
            durationSeconds: 1800,
          ),
      ];
      final insights = realInsights(
        scenarioLessons: scenarioLessons,
        digests: digests,
        now: now,
      );
      expect(
        insights.recommendations,
        hasLength(2),
        reason: 'the fixture must actually produce advice to render',
      );

      await pumpTab(tester, insights, scenarioLessons: scenarioLessons);

      // Every sentence the service wrote is on screen, exactly once - the
      // head's lesson included, where the analytics sentence replaces the
      // smart engine's generic line instead of being repeated beside it.
      for (final recommendation in insights.recommendations) {
        expect(
          find.text(recommendation.message),
          findsOneWidget,
          reason: 'lesson ${recommendation.lessonId}',
        );
      }
      expect(find.text('بعدی بخوان'), findsOneWidget);
      expect(
        find.text(insights.smartRecommendations.first.explanation),
        findsNothing,
        reason: 'the quantified sentence is the head\'s reason, not a '
            'second paragraph',
      );
    });

    testWidgets('lists the advice even when the smart engine is quiet',
        (tester) async {
      const insights = AnalyticsInsights(
        learningVelocity: 0.2,
        consistencyScore: 84,
        peakStudyHour: 9,
        forgettingRiskLessons: 1,
        efficiencyTrend: EfficiencyTrend.stable,
        averageSessionMinutes: 24,
        studyStreakDays: 12,
        longestStreakDays: 19,
        weekOverWeekReviewChangePercent: 12,
        recommendations: [
          LessonRecommendation(
            lessonId: 1,
            lessonName: 'ریاضی',
            retentionEstimate: 0.2,
            daysSinceLastReview: 30,
            reviewCount: 1,
            urgency: RetentionUrgency.critical,
            message: '«ریاضی» در آستانهٔ فراموشیه.',
          ),
        ],
      );

      await pumpTab(tester, insights);

      expect(find.text('پیشنهادهای مرور'), findsOneWidget);
      expect(find.text('«ریاضی» در آستانهٔ فراموشیه.'), findsOneWidget);
      expect(find.text('بعدی بخوان'), findsNothing);
    });

    testWidgets('stays hidden when neither engine has advice', (tester) async {
      await pumpTab(tester, baseInsights);

      expect(find.text('بعدی بخوان'), findsNothing);
      expect(find.text('پیشنهادهای مرور'), findsNothing);
    });
  });
}
