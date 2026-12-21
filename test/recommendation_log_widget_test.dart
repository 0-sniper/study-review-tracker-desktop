import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/core/platform/window_service.dart';
import 'package:study_review_tracker/features/home/screens/home_screen.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/features/settings/widgets/recommendation_log_dialog.dart';
import 'package:study_review_tracker/features/statistics/models/recommendation_acceptance.dart';
import 'package:study_review_tracker/features/statistics/services/analytics_service.dart';
import 'package:study_review_tracker/features/statistics/services/recommendation_event_service.dart';
import 'package:study_review_tracker/features/statistics/services/smart_recommender.dart';
import 'package:study_review_tracker/features/statistics/widgets/statistics_tab.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/shared/data/exceptions.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';

import 'support/home_shell_harness.dart';

/// The recommendation feedback surface: the statistics top pick reports a
/// shown exposure, can be dismissed, and the settings dialog owns the opt-out
/// with a Persian acceptance summary.
void main() {
  const stats = OverallStats(
    totalLessons: 2,
    totalReviews: 10,
    totalSeconds: 3600,
    mostReviewed: null,
    perLesson: [],
    today: PeriodSummary(label: 'امروز', reviewCount: 1, totalSeconds: 600),
    thisWeek:
        PeriodSummary(label: 'این هفته', reviewCount: 5, totalSeconds: 1800),
    thisMonth:
        PeriodSummary(label: 'این ماه', reviewCount: 8, totalSeconds: 3000),
  );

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
        score: 0.9,
        signals: {'retention': 1.0},
        primaryReason: 'retention',
        explanation: 'توضیح اول',
      ),
      SmartRecommendation(
        lesson: Lesson(
          lessonId: 3,
          name: 'فیزیک',
          createdAt: '2026-01-01T00:00:00Z',
        ),
        score: 0.7,
        signals: {'balance': 1.0},
        primaryReason: 'balance',
        explanation: 'توضیح دوم',
      ),
    ],
  );

  group('statistics top pick', () {
    testWidgets('announces the shown pick and dismisses it for the day',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1366, 900);
      addTearDown(tester.view.reset);

      final shown = <(int, int)>[];
      final dismissed = <int>[];
      var dismissedIds = <int>{};

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: StatisticsTab(
                stats: stats,
                dailyActivity: const [],
                lessons: const [
                  Lesson(
                    lessonId: 2,
                    name: 'شیمی',
                    createdAt: '2026-01-01T00:00:00Z',
                  ),
                  Lesson(
                    lessonId: 3,
                    name: 'فیزیک',
                    createdAt: '2026-01-01T00:00:00Z',
                  ),
                ],
                insights: insights,
                dailyGoalMinutes: 90,
                now: DateTime(2026, 12, 20),
                dismissedRecommendationLessonIds: dismissedIds,
                onTopRecommendationShown: (recommendation, rank) =>
                    shown.add((recommendation.lesson.lessonId!, rank)),
                onDismissRecommendation: (lessonId) {
                  dismissed.add(lessonId);
                  setState(() => dismissedIds = {...dismissedIds, lessonId});
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(shown, [(2, 0)]);
      expect(find.text('توضیح اول'), findsOneWidget);
      expect(find.byTooltip('رد کردن این پیشنهاد'), findsOneWidget);

      await tester.tap(find.byTooltip('رد کردن این پیشنهاد'));
      await tester.pump();

      expect(dismissed, [2]);
      expect(find.text('توضیح اول'), findsNothing);
      expect(find.text('توضیح دوم'), findsOneWidget);
      expect(find.byTooltip('رد کردن این پیشنهاد'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('recommendation log dialog', () {
    testWidgets('saves the opt-out switch and shows acceptance in Persian',
        (tester) async {
      var saved = <bool>[];
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showRecommendationLogDialog(
                    context,
                    initialEnabled: true,
                    acceptance: const RecommendationAcceptance(
                      shown: 12,
                      started: 3,
                      completed: 2,
                      dismissed: 1,
                    ),
                    onSave: (enabled) async => saved.add(enabled),
                  );
                },
                child: const Text('باز کردن'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('باز کردن'));
      await tester.pumpAndSettle();

      expect(find.text('ثبت پیشنهادها'), findsOneWidget);
      expect(find.textContaining('رتبهٔ آن درس را'), findsOneWidget);
      final summary = find.textContaining('۱۲ نمایش');
      expect(summary, findsOneWidget);
      expect(
        (tester.widget<Text>(summary).data ?? ''),
        isNot(matches(RegExp(r'[0-9]'))),
      );
      final switchTile =
          tester.widget<SwitchListTile>(find.byType(SwitchListTile));
      expect(switchTile.value, isTrue);

      await tester.tap(find.text('ثبت پیشنهادها فعال باشد'));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'ذخیره'));
      await tester.pumpAndSettle();

      expect(saved, [false]);
      expect(result, isFalse);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a failed save keeps the dialog open with the reason',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showRecommendationLogDialog(
                  context,
                  initialEnabled: true,
                  acceptance: RecommendationAcceptance.empty,
                  onSave: (_) async =>
                      throw const ValidationException('ذخیره نشد'),
                ),
                child: const Text('باز کردن'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('باز کردن'));
      await tester.pumpAndSettle();
      expect(find.text('هنوز پیشنهادی نمایش داده نشده است.'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'ذخیره'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('ذخیره نشد'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('settings menu', () {
    sqfliteFfiInit();

    late AppDatabase appDatabase;
    late LessonRepository lessons;
    late ReviewRepository reviews;

    setUp(() async {
      SharedPreferences.setMockInitialValues(const {});
      installDesktopWindowMocks();
      appDatabase = await AppDatabase.openWith(
        factory: databaseFactoryFfi,
        path: inMemoryDatabasePath,
      );
      lessons = LessonRepository(appDatabase.db);
      reviews = ReviewRepository(appDatabase.db);
    });

    tearDown(() async {
      WindowService.instance.confirmClose = null;
      await appDatabase.close();
    });

    testWidgets('opening the entry and turning it off persists the opt-out',
        (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await pumpHomeShell(
        tester,
        appShell(
          HomeScreen(
            lessonRepository: lessons,
            reviewRepository: reviews,
            themeMode: ThemeMode.light,
            onCycleThemeMode: () {},
          ),
        ),
      );

      await tester.tap(find.byTooltip('تنظیمات و داده‌ها'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ثبت پیشنهادها'));
      await tester.pump();
      // Opening the dialog reads the preference and the acceptance summary
      // from the real in-memory database, which needs real async in a test.
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('ثبت پیشنهادها فعال باشد'));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'ذخیره'));
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(find.text('ثبت پیشنهادها خاموش شد.'), findsOneWidget);
      final preferences = await tester.runAsync(SharedPreferences.getInstance);
      expect(
        preferences!.getBool(RecommendationEventService.enabledKey),
        isFalse,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
