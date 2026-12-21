import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/features/review/models/due_review.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/features/statistics/models/range_stats.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/features/statistics/services/burnout_predictor.dart';
import 'package:study_review_tracker/features/review/services/review_schedule_service.dart';
import 'package:study_review_tracker/shared/theme/app_theme.dart';
import 'package:study_review_tracker/features/review/view_models/active_review_view_model.dart';
import 'package:study_review_tracker/app/app_view_model.dart';
import 'package:study_review_tracker/features/home/widgets/desktop_glass_navigation_pill.dart';
import 'package:study_review_tracker/features/history/widgets/history_tab.dart';
import 'package:study_review_tracker/features/home/widgets/nav_pill.dart';
import 'package:study_review_tracker/features/review/widgets/review_tab.dart';
import 'package:study_review_tracker/features/statistics/widgets/hud_bar.dart';
import 'package:study_review_tracker/features/statistics/widgets/range_selector.dart';

/// The review pass measured three things on real renders: the stopwatch wraps
/// at 200% text scale, the queue-flag chip runs past the page edge, and the
/// review-interval fields keep a fixed 94px width so a two-digit interval loses
/// its second digit. It also found touch targets under the 44px floor. These
/// tests pin the fixes at those seams.
void main() {
  sqfliteFfiInit();

  // The real typeface, as the goldens use it: whether a label fits is a
  // question about Vazirmatn's metrics, not the test font's square glyphs.
  setUpAll(() async {
    await _loadFonts('Vazirmatn', const [
      'fonts/Vazirmatn-Regular.ttf',
      'fonts/Vazirmatn-Bold.ttf',
    ]);
    await _loadMaterialIcons();
  });

  late AppDatabase appDatabase;
  late LessonRepository lessons;
  late ReviewRepository reviews;
  late Lesson lesson;
  late List<DueReview> plan;
  late ActiveReviewViewModel activeReview;

  setUp(() async {
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    lessons = LessonRepository(appDatabase.db);
    reviews = ReviewRepository(appDatabase.db);
    lesson = await lessons.create('زیست‌شناسی', null, null);
    final now = DateTime.now().subtract(const Duration(days: 20));
    await reviews.create(
      lesson.lessonId!,
      now,
      now.add(const Duration(minutes: 20)),
      countsAsReview: true,
    );
    plan = const ReviewScheduleService().buildSchedule(
      lessons: [lesson],
      sessions: await reviews.getFlaggedSessions(),
      intervalsDays: const [7, 14, 45],
    );
    activeReview = ActiveReviewViewModel(reviewRepository: reviews);
  });

  tearDown(() async {
    activeReview.dispose();
    await appDatabase.close();
  });

  Widget host(Widget child) => MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(body: child),
      );

  Widget reviewTab() => ReviewTab(
        viewModel: activeReview,
        selectedLesson: lesson,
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
        overallStats: null,
        onStopped: () async {},
        onReviewDeleted: (_) async => null,
        onManualEntry: () {},
      );

  Future<void> pumpAt(
    WidgetTester tester,
    Widget child, {
    required Size size,
    required double scale,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    await tester.pumpWidget(host(child));
    await tester.pump();
  }

  testWidgets('the stopwatch stays on one line at 200% text scale', (
    tester,
  ) async {
    await pumpAt(
      tester,
      reviewTab(),
      size: const Size(430, 1500),
      scale: 2.0,
    );

    // The readout is a rich Text so the colons can sit smaller than the
    // digits; findRichText looks through the spans for the plain clock.
    final text = find.text('00:00:00', findRichText: true);
    expect(text, findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(text);
    final boxes = paragraph.getBoxesForSelection(
      const TextSelection(baseOffset: 0, extentOffset: 8),
    );
    expect(boxes, isNotEmpty);
    // The colons sit smaller than the digits, so their boxes need not
    // share a top; overlapping the first box vertically still means one
    // line, while a wrapped box would start below it.
    expect(
      boxes.every(
        (box) => box.top < boxes.first.bottom && box.bottom > boxes.first.top,
      ),
      isTrue,
      reason: 'the readout must not break "00:00:00" across two lines',
    );
  });

  testWidgets('the queue-flag chip fits the page at 200% text scale', (
    tester,
  ) async {
    await pumpAt(
      tester,
      reviewTab(),
      size: const Size(430, 1500),
      scale: 2.0,
    );

    final width = tester.getSize(find.byType(FilterChip)).width;
    expect(width, lessThanOrEqualTo(430));
  });

  testWidgets('review-interval fields widen so a two-digit value survives', (
    tester,
  ) async {
    await pumpAt(
      tester,
      reviewTab(),
      size: const Size(1400, 1500),
      scale: 1.0,
    );
    await tester.tap(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.pump();
    final narrow = tester.getSize(find.byType(TextField).last).width;

    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    await tester.pump();

    final wide = tester.getSize(find.byType(TextField).last).width;
    expect(wide, greaterThan(narrow));
    expect(
      wide,
      greaterThanOrEqualTo(140),
      reason: '14 and 45 must not lose their second digit at 200%',
    );
  });

  testWidgets('the range selector chips meet the 44px touch floor', (
    tester,
  ) async {
    await pumpAt(
      tester,
      RangeSelector(range: StatsRange.week, onChanged: (_) {}),
      size: const Size(1400, 300),
      scale: 1.0,
    );

    final chips = find.byType(InkWell);
    expect(chips, findsNWidgets(StatsRange.values.length));
    for (final element in chips.evaluate()) {
      final box = element.renderObject! as RenderBox;
      expect(box.size.height, greaterThanOrEqualTo(44.0));
    }
  });

  testWidgets('the desktop navigation tabs meet the 44px touch floor', (
    tester,
  ) async {
    await pumpAt(
      tester,
      Align(
        alignment: Alignment.topRight,
        child: DesktopGlassNavigationPill(
          tabs: const [
            GlassNavTab(icon: Icons.timer_outlined, label: 'مرور'),
            GlassNavTab(icon: Icons.history_rounded, label: 'تاریخچه'),
            GlassNavTab(icon: Icons.insights_rounded, label: 'آمار'),
          ],
          selectedIndex: 0,
          onTabSelected: (_) {},
        ),
      ),
      size: const Size(1400, 300),
      scale: 1.0,
    );

    for (final element in find.byType(InkWell).evaluate()) {
      final box = element.renderObject! as RenderBox;
      expect(box.size.height, greaterThanOrEqualTo(44.0));
    }
  });

  testWidgets('the settings step buttons meet the 44px touch floor', (
    tester,
  ) async {
    await pumpAt(
      tester,
      reviewTab(),
      size: const Size(1400, 1600),
      scale: 1.0,
    );
    final tune = tester.getSize(
      find.ancestor(
        of: find.byTooltip('بازکردن تنظیمات مرور'),
        matching: find.byType(IconButton),
      ),
    );
    expect(tune.height, greaterThanOrEqualTo(44.0), reason: 'the tune button');
    expect(tune.width, greaterThanOrEqualTo(44.0), reason: 'the tune button');

    await tester.tap(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.pump();

    for (final tooltip in ['افزودن مرحله', 'حذف آخرین مرحله']) {
      final size = tester.getSize(
        find.ancestor(
          of: find.byTooltip(tooltip),
          matching: find.byType(IconButton),
        ),
      );
      expect(size.height, greaterThanOrEqualTo(44.0), reason: tooltip);
      expect(size.width, greaterThanOrEqualTo(44.0), reason: tooltip);
    }
  });

  testWidgets('a mobile history row does not repeat its lesson name', (
    tester,
  ) async {
    final viewModel = AppViewModel(
      lessonRepository: lessons,
      reviewRepository: reviews,
    );
    addTearDown(viewModel.dispose);
    await tester.runAsync(viewModel.refreshHistory);

    await pumpAt(
      tester,
      HistoryTab(viewModel: viewModel, onMessage: (_) {}),
      size: const Size(430, 900),
      scale: 1.0,
    );

    expect(
      find.textContaining(RegExp('^زیست‌شناسی • ')),
      findsNothing,
      reason: 'the title already names the lesson when there is no note',
    );
    expect(find.textContaining('۱۴۰۵/'), findsWidgets);
  });

  testWidgets('the stats HUD renders every fact in full at 150% and 200%', (
    tester,
  ) async {
    // Both the desktop page and a 430px phone, because the narrow bar is the
    // one where a single row used to shorten every fact.
    for (final width in [1400.0, 430.0]) {
      for (final scale in [1.5, 2.0]) {
        tester.view.physicalSize = Size(width, 1200);
        tester.view.devicePixelRatio = 1.0;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await tester.pumpWidget(
          host(
            HudBar(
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
              riskCount: 2,
              burnout: const BurnoutRisk(
                level: BurnoutRiskLevel.high,
                factors: [],
                score: 0.8,
                recommendedAction: 'پیشنهاد: هدف روزانه را کاهش دهید',
              ),
            ),
          ),
        );
        await tester.pump();

        final where = '${width.round()}px at $scale';
        expect(tester.takeException(), isNull, reason: 'overflow at $where');

        final bar = tester.getRect(find.byType(HudBar));
        final texts = find.descendant(
          of: find.byType(HudBar),
          matching: find.byType(Text),
        );
        expect(texts, findsWidgets);
        for (final element in texts.evaluate()) {
          final paragraph = element.renderObject! as RenderParagraph;
          final text = paragraph.text.toPlainText();
          expect(
            paragraph.didExceedMaxLines,
            isFalse,
            reason: '«$text» was ellipsized at $where',
          );
          final rect = paragraph.localToGlobal(Offset.zero) & paragraph.size;
          expect(
            rect.left >= bar.left - 0.5 &&
                rect.right <= bar.right + 0.5 &&
                rect.top >= bar.top - 0.5 &&
                rect.bottom <= bar.bottom + 0.5,
            isTrue,
            reason: '«$text» sits outside the bar at $where: $rect vs $bar',
          );
        }

        // The whole wording, not a prefix: every fact the bar carries is
        // rendered in full, whichever line it lands on.
        for (final fact in const [
          'دقیقهٔ امروز',
          'از هدف ۲۵۰',
          '۲ مرور، ۶۲ از ۲۵۰ دقیقهٔ امروز',
          'بازه: ۲۸ روز اخیر',
          '۱۹ روز',
          'اکنون ۱۲ روز',
          'احتمال فرسودگی بالا',
          'وضعیت مطالعه',
        ]) {
          expect(
            find.text(fact),
            findsOneWidget,
            reason: '«$fact» is missing at $where',
          );
        }
      }
    }
  });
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

Future<String?> noUndo({
  required int completedSessionId,
  required int? sourceSessionId,
}) async =>
    null;
