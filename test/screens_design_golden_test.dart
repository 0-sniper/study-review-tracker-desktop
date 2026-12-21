import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/features/review/models/due_review.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/shared/models/session_digest.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/features/home/screens/home_screen.dart';
import 'package:study_review_tracker/features/statistics/services/analytics_service.dart';
import 'package:study_review_tracker/features/statistics/services/burnout_predictor.dart';
import 'package:study_review_tracker/features/review/services/review_schedule_service.dart';
import 'package:study_review_tracker/features/review/view_models/active_review_view_model.dart';
import 'package:study_review_tracker/features/review/widgets/review_tab.dart';
import 'package:study_review_tracker/features/statistics/widgets/statistics_tab.dart';
import 'support/home_shell_harness.dart';

/// Rendered PNGs of the pages the history goldens did not cover, for judging
/// the design by eye: the statistics page, the review page and the home shell.
///
/// They share the harness of `history_review_tag_golden_test.dart` (the app's
/// own Vazirmatn and the SDK's Material icons), are refreshed on demand and
/// skipped in the normal suite, because glyph rasterisation is
/// platform-specific:
///
///   RUN_GOLDENS=1 flutter test --update-goldens test/screens_design_golden_test.dart
void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late LessonRepository lessons;
  late ReviewRepository reviews;
  late List<Lesson> lessonList;
  late List<DueReview> plan;
  late ActiveReviewViewModel activeReview;

  final today = DateTime(2026, 8, 26, 12);

  setUpAll(() async {
    await _loadFonts('Vazirmatn', const [
      'fonts/Vazirmatn-Regular.ttf',
      'fonts/Vazirmatn-Bold.ttf',
    ]);
    await _loadMaterialIcons();
  });

  setUp(() async {
    installDesktopWindowMocks();
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    lessons = LessonRepository(appDatabase.db);
    reviews = ReviewRepository(appDatabase.db);

    lessonList = [
      await lessons.create('زیست‌شناسی', null, null),
      await lessons.create('ریاضی', null, null),
      await lessons.create('ادبیات فارسی', null, null),
    ];

    // A month of study, placed relative to the fixed [today] - not the real
    // clock: a fixture anchored to DateTime.now() moves the queue's buckets,
    // dates and the «… مانده» footer every minute, so the same code rendered
    // different goldens before and after a coffee break.
    final now = today;
    for (var i = 0; i < 26; i++) {
      final lessonId = lessonList[i % lessonList.length].lessonId!;
      final start = now.subtract(Duration(days: i, hours: 3, minutes: i * 7));
      await reviews.create(
        lessonId,
        start,
        start.add(Duration(minutes: 18 + (i % 5) * 9)),
        countsAsReview: i % 3 != 2,
        notes: i % 4 == 0 ? 'مرور فصل ${i ~/ 4 + 1}' : null,
      );
    }

    final flagged = await reviews.getFlaggedSessions();
    plan = const ReviewScheduleService().buildSchedule(
      lessons: lessonList,
      sessions: flagged,
      intervalsDays: const [7, 14, 45],
    );

    activeReview = ActiveReviewViewModel(reviewRepository: reviews);
  });

  tearDown(() async {
    activeReview.dispose();
    await appDatabase.close();
  });

  // --- fixtures -------------------------------------------------------------

  const stats = OverallStats(
    totalLessons: 3,
    totalReviews: 33,
    totalSeconds: 52400,
    reviewSeconds: 18200,
    mostReviewed: LessonStats(
      lessonId: 1,
      name: 'زیست‌شناسی',
      reviewCount: 14,
      totalSeconds: 24000,
      averageSeconds: 1714,
      lastReviewed: '2026-08-25T10:00:00.000',
    ),
    perLesson: [
      LessonStats(
        lessonId: 1,
        name: 'زیست‌شناسی',
        reviewCount: 14,
        totalSeconds: 24000,
        averageSeconds: 1714,
        lastReviewed: '2026-08-25T10:00:00.000',
      ),
      LessonStats(
        lessonId: 2,
        name: 'ریاضی',
        reviewCount: 11,
        totalSeconds: 16400,
        averageSeconds: 1490,
        lastReviewed: '2026-08-24T10:00:00.000',
      ),
      LessonStats(
        lessonId: 3,
        name: 'ادبیات فارسی',
        reviewCount: 8,
        totalSeconds: 12000,
        averageSeconds: 1500,
        lastReviewed: '2026-08-23T10:00:00.000',
      ),
    ],
    today: PeriodSummary(
      label: 'امروز',
      reviewCount: 2,
      totalSeconds: 3720,
      reviewSeconds: 900,
    ),
    thisWeek: PeriodSummary(
      label: 'این هفته',
      reviewCount: 9,
      totalSeconds: 22800,
    ),
    thisMonth: PeriodSummary(
      label: 'این ماه',
      reviewCount: 33,
      totalSeconds: 52400,
    ),
  );

  const insights = AnalyticsInsights(
    learningVelocity: 0.2,
    consistencyScore: 84,
    peakStudyHour: 9,
    forgettingRiskLessons: 1,
    efficiencyTrend: EfficiencyTrend.improving,
    averageSessionMinutes: 24,
    studyStreakDays: 12,
    longestStreakDays: 19,
    weekOverWeekReviewChangePercent: 12,
    recommendations: [],
    observedDays: 28,
    burnoutRisk: BurnoutRisk(
      level: BurnoutRiskLevel.medium,
      factors: [],
      score: 0.4,
      recommendedAction: 'یک مرور سبک امروز کافی است',
    ),
  );

  List<SessionDigest> digestsAt(DateTime reference) => [
        for (var i = 0; i < 18; i++)
          SessionDigest(
            lessonId: (i % 3) + 1,
            startedAt: reference.subtract(Duration(days: i, hours: 3)),
            durationSeconds: 1500 + (i % 6) * 300,
          ),
      ];

  List<DailyActivity> activityAt(DateTime reference) => [
        for (var i = 27; i >= 0; i--)
          DailyActivity(
            date: DateTime(reference.year, reference.month, reference.day)
                .subtract(Duration(days: i)),
            reviewCount: i % 4 == 0 ? 0 : (i % 5) + 1,
            totalSeconds: (i % 4 == 0 ? 0 : (i % 5) + 1) * 1500,
          ),
      ];

  // The review queue and the masthead dateline read the clock, so a golden
  // taken without pinning it drifts by a few pixels every midnight (the
  // overdue counter climbs a day). This is the day the review fixtures below
  // were written to sit on.
  final reviewNow = DateTime(2026, 11, 10, 12);

  Widget statisticsTab() => StatisticsTab(
        stats: stats,
        dailyActivity: activityAt(today),
        sessionDigests: digestsAt(today),
        lessons: lessonList,
        insights: insights,
        dailyGoalMinutes: 250,
        now: today,
      );

  Future<String?> noUndo({
    required int completedSessionId,
    required int? sourceSessionId,
  }) async =>
      null;

  Widget reviewTab() => ReviewTab(
        viewModel: activeReview,
        selectedLesson: lessonList.first,
        scheduledReviews: plan,
        onDueReviewSelected: (_) {},
        onDueReviewStarted: (_) {},
        onReviewCompleted: (review) async =>
            (error: null, completedSessionId: 999),
        onReviewCompletionUndone: noUndo,
        reviewIntervalsDays: const [7, 14, 45],
        onReviewIntervalsChanged: (_) async => null,
        targetRetention: 0.9,
        onTargetRetentionChanged: (_) async => null,
        dailyGoalMinutes: 30,
        onDailyGoalChanged: (_) async => null,
        overallStats: stats,
        now: reviewNow,
        onStopped: () async {},
        onReviewDeleted: (_) async => null,
        onManualEntry: () {},
      );

  Widget homeScreen() => Scaffold(
        body: HomeScreen(
          lessonRepository: lessons,
          reviewRepository: reviews,
          themeMode: ThemeMode.light,
          onCycleThemeMode: () {},
          now: reviewNow,
        ),
      );

  // The review settings live inside the queue card, behind its tune button.
  Future<void> openReviewSettings(WidgetTester tester) async {
    await tester.ensureVisible(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.pump();
    await tester.tap(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.ensureVisible(find.text('تنظیمات مرور'));
    await tester.pump(const Duration(milliseconds: 300));
  }

  final pages = <(
    String,
    Widget Function(),
    Future<void> Function(WidgetTester)?,
  )>[
    ('stats', statisticsTab, null),
    ('review', reviewTab, null),
    ('settings', reviewTab, openReviewSettings),
    ('home', homeScreen, null),
  ];

  for (final page in pages) {
    for (final scenario in const [
      (name: 'desktop_100', size: Size(1400, 900), scale: 1.0),
      (name: 'desktop_200', size: Size(1400, 1500), scale: 2.0),
      (name: 'mobile_100', size: Size(430, 900), scale: 1.0),
      (name: 'mobile_200', size: Size(430, 1500), scale: 2.0),
    ]) {
      testWidgets(
        '${page.$1} page (${scenario.name})',
        (tester) async {
          tester.view.physicalSize = scenario.size;
          tester.view.devicePixelRatio = 1.0;
          tester.platformDispatcher.textScaleFactorTestValue = scenario.scale;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
            tester.platformDispatcher.clearTextScaleFactorTestValue();
          });

          if (page.$1 == 'home') {
            await pumpHomeShell(tester, appShell(page.$2()));
          } else {
            await tester.pumpWidget(appShell(page.$2()));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));
            await tester.pump(const Duration(seconds: 1));
          }

          final afterPump = page.$3;
          if (afterPump != null) await afterPump(tester);

          expect(tester.takeException(), isNull);

          await expectLater(
            find.byType(Scaffold).first,
            matchesGoldenFile('goldens/${page.$1}_${scenario.name}.png'),
          );

          // The home shell starts its own refresh and overlay timers; tear the
          // tree down inside the test so none of them outlive it.
          await tester.runAsync(() async {
            await tester.pumpWidget(const SizedBox.shrink());
            await Future<void>.delayed(const Duration(milliseconds: 100));
          });
          await tester.pump(const Duration(seconds: 2));
        },
        skip: Platform.environment['RUN_GOLDENS'] != '1',
      );
    }
  }
}

Future<void> _loadFonts(String family, List<String> paths) async {
  final loader = FontLoader(family);
  var loaded = false;
  for (final path in paths) {
    final file = File(path);
    if (!file.existsSync()) continue;
    loader.addFont(
      file.readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
    );
    loaded = true;
  }
  if (loaded) await loader.load();
}

/// The Material icon font lives in the Flutter SDK, outside the app bundle.
Future<void> _loadMaterialIcons() async {
  var directory = File(Platform.resolvedExecutable).parent;
  for (var depth = 0; depth < 8; depth++) {
    final candidate = File(
      '${directory.path}/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
    if (candidate.existsSync()) {
      final loader = FontLoader('MaterialIcons')
        ..addFont(
          candidate.readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
        );
      await loader.load();
      return;
    }
    directory = directory.parent;
  }
}
