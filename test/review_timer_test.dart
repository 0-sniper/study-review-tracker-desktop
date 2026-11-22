import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';
import 'package:study_review_tracker/data/app_database.dart';
import 'package:study_review_tracker/data/lesson_repository.dart';
import 'package:study_review_tracker/data/review_repository.dart';
import 'package:study_review_tracker/models/lesson.dart';
import 'package:study_review_tracker/models/statistics.dart';
import 'package:study_review_tracker/theme/app_theme.dart';
import 'package:study_review_tracker/view_models/active_review_view_model.dart';
import 'package:study_review_tracker/widgets/review_tab.dart';

/// The running session is a live editorial readout, not the old ring: the
/// readout is Persian, it names the state and the start time, and it has no
/// target to reach - a session ends only when it is saved.
class _FakeClock {
  _FakeClock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration step) {
    now = now.add(step);
  }
}

/// The readout is a styled [Text.rich] so its separators can sit quieter than
/// the digits. Its plain text is still exactly [faStopwatchCompact].
Finder findStopwatch(Duration duration) => find.byWidgetPredicate(
  (widget) =>
      widget is RichText &&
      widget.text.toPlainText() == faStopwatchCompact(duration),
  description: 'stopwatch ${faStopwatchCompact(duration)}',
);

void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late Lesson lesson;
  late Lesson otherLesson;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    lesson = await LessonRepository(appDatabase.db).create('ریاضی', null, null);
    // Created here, not inside a testWidgets body: the sqflite ffi worker
    // answers on the real event loop, which a widget test's fake async zone
    // never pumps, so an in-test create can stall the whole test.
    otherLesson = await LessonRepository(appDatabase.db)
        .create('زیست‌شناسی', null, null);
  });

  tearDown(() async {
    await appDatabase.close();
  });

  OverallStats statsWithToday(
    int todaySeconds, {
    List<LessonStats> perLesson = const [],
  }) => OverallStats(
    totalLessons: 1,
    totalReviews: 1,
    totalSeconds: todaySeconds,
    mostReviewed: null,
    perLesson: perLesson,
    today: PeriodSummary(
      label: 'امروز',
      reviewCount: 1,
      totalSeconds: todaySeconds,
    ),
    thisWeek: PeriodSummary(
      label: 'این هفته',
      reviewCount: 1,
      totalSeconds: todaySeconds,
    ),
    thisMonth: PeriodSummary(
      label: 'این ماه',
      reviewCount: 1,
      totalSeconds: todaySeconds,
    ),
  );

  ActiveReviewViewModel newViewModel(_FakeClock clock) {
    final viewModel = ActiveReviewViewModel(
      reviewRepository: ReviewRepository(appDatabase.db),
      clock: clock.call,
    );
    addTearDown(viewModel.dispose);
    return viewModel;
  }

  Future<ActiveReviewViewModel> startSession(
    WidgetTester tester,
    _FakeClock clock,
  ) async {
    final viewModel = newViewModel(clock);
    viewModel
      ..setLesson(lesson)
      ..start();
    return viewModel;
  }

  Future<void> pumpReviewTab(
    WidgetTester tester,
    ActiveReviewViewModel viewModel, {
    List<Lesson> lessons = const [],
    OverallStats? stats,
    TextScaler textScaler = TextScaler.noScaling,
    Size viewSize = const Size(1366, 720),
  }) async {
    tester.view.physicalSize = viewSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: textScaler),
          child: child!,
        ),
        home: Scaffold(
          body: ReviewTab(
            viewModel: viewModel,
            selectedLesson: lesson,
            lessons: lessons,
            onLessonSelected: (_) {},
            scheduledReviews: const [],
            onDueReviewSelected: (_) {},
            onDueReviewStarted: (_) {},
            onReviewCompleted: (_) async =>
                (error: null, completedSessionId: null),
            onReviewCompletionUndone: ({
              required completedSessionId,
              required sourceSessionId,
            }) async => null,
            reviewIntervalsDays: const [7, 14, 45],
            onReviewIntervalsChanged: (_) async => null,
            dailyGoalMinutes: 30,
            onDailyGoalChanged: (_) async => null,
            overallStats: stats ?? statsWithToday(10 * 60),
            onStopped: () async {},
            onReviewDeleted: (_) async => null,
            onManualEntry: () {},
          ),
        ),
      ),
    );
    // Let the one-second ticker publish the faked wall-clock time.
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('the running timer names its state and start time', (
    tester,
  ) async {
    final clock = _FakeClock(DateTime(2026, 9, 7, 9, 39));
    final viewModel = await startSession(tester, clock);
    clock.advance(const Duration(minutes: 6));

    await pumpReviewTab(tester, viewModel);

    expect(
      findStopwatch(const Duration(minutes: 6)),
      findsOneWidget,
      reason: 'the readout is Persian digits, not the old Latin clock',
    );
    expect(find.text('در حال مرور'), findsOneWidget);
    expect(
      find.text(rtl('شروع ${faTime(DateTime(2026, 9, 7, 9, 39))}')),
      findsOneWidget,
    );
    // No target to reach: the session keeps running until it is saved.
    expect(find.textContaining('هدف'), findsNothing);
    expect(find.text('پایان و ثبت'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the lesson menu shows each lesson\'s count and studied time', (
    tester,
  ) async {
    final clock = _FakeClock(DateTime(2026, 9, 7, 9, 39));
    final viewModel = newViewModel(clock)..setLesson(lesson);

    await pumpReviewTab(
      tester,
      viewModel,
      lessons: [lesson, otherLesson],
      stats: statsWithToday(
        10 * 60,
        perLesson: [
          LessonStats(
            lessonId: lesson.lessonId!,
            name: lesson.name,
            reviewCount: 4,
            totalSeconds: 95 * 60,
            averageSeconds: 0,
            lastReviewed: null,
          ),
          LessonStats(
            lessonId: otherLesson.lessonId!,
            name: otherLesson.name,
            reviewCount: 1,
            totalSeconds: 30,
            averageSeconds: 0,
            lastReviewed: null,
          ),
        ],
      ),
    );
    expect(find.textContaining('هدف جلسه'), findsNothing);

    await tester.tap(find.byTooltip('تغییر درس'));
    // Fixed pumps, not pumpAndSettle: the menu's overlay animation never
    // reports a settled frame in this harness, and settling would burn the
    // test's ten-minute timeout before the rows are ever inspected.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(MenuItemButton), findsNWidgets(2));
    expect(
      find.descendant(
        of: find.byType(MenuItemButton),
        matching: find.text('زیست‌شناسی'),
      ),
      findsOneWidget,
    );
    // Each row carries that lesson's own review count and studied time.
    for (final (count, seconds) in [(4, 95 * 60), (1, 30)]) {
      final row = find.descendant(
        of: find.byType(MenuItemButton),
        matching: find.text(rtl('${faNum(count)} مرور')),
      );
      expect(row, findsOneWidget);
      expect(
        find.ancestor(of: row, matching: find.byType(MenuItemButton)),
        findsOneWidget,
      );
      final time = find.descendant(
        of: find.ancestor(of: row, matching: find.byType(MenuItemButton)),
        matching: find.text(rtl(faDurationPlain(seconds))),
      );
      expect(time, findsOneWidget);
    }
    // Rows hug their text: nothing of the old 44px band is left over.
    for (final row in find.byType(MenuItemButton).evaluate()) {
      final height = tester.getSize(find.byWidget(row.widget)).height;
      expect(height, lessThan(44));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('pausing freezes the readout and says so', (tester) async {
    final clock = _FakeClock(DateTime(2026, 9, 7, 9, 39));
    final viewModel = await startSession(tester, clock);
    clock.advance(const Duration(minutes: 6));
    await pumpReviewTab(tester, viewModel);

    await tester.tap(find.text('توقف موقت'));
    await tester.pump();

    expect(find.text('زمان‌سنج متوقف است'), findsOneWidget);
    expect(find.text('ادامه'), findsOneWidget);

    clock.advance(const Duration(minutes: 5));
    await tester.pump(const Duration(seconds: 1));
    expect(
      findStopwatch(const Duration(minutes: 6)),
      findsOneWidget,
      reason: 'paused time must never enter the active readout',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the running timer survives 200% text without clipping', (
    tester,
  ) async {
    final clock = _FakeClock(DateTime(2026, 9, 7, 9, 39));
    final viewModel = await startSession(tester, clock);
    clock.advance(const Duration(minutes: 25));

    await pumpReviewTab(
      tester,
      viewModel,
      textScaler: const TextScaler.linear(2),
    );

    expect(findStopwatch(const Duration(minutes: 25)), findsOneWidget);
    expect(find.text('پایان و ثبت'), findsOneWidget);

    await tester.ensureVisible(find.text('توقف موقت'));
    await tester.tap(find.text('توقف موقت'));
    await tester.pump();
    expect(find.text('زمان‌سنج متوقف است'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the running timer survives 200% text in the mobile layout', (
    tester,
  ) async {
    final clock = _FakeClock(DateTime(2026, 9, 7, 9, 39));
    final viewModel = await startSession(tester, clock);
    clock.advance(const Duration(minutes: 25));

    await pumpReviewTab(
      tester,
      viewModel,
      textScaler: const TextScaler.linear(2),
      viewSize: const Size(480, 1000),
    );

    expect(findStopwatch(const Duration(minutes: 25)), findsOneWidget);
    expect(find.text('پایان و ثبت'), findsOneWidget);

    await tester.ensureVisible(find.text('توقف موقت'));
    await tester.tap(find.text('توقف موقت'));
    await tester.pump();
    expect(find.text('زمان‌سنج متوقف است'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
