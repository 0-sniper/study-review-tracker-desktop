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
import 'package:study_review_tracker/services/session_goal_preference_service.dart';
import 'package:study_review_tracker/theme/app_theme.dart';
import 'package:study_review_tracker/view_models/active_review_view_model.dart';
import 'package:study_review_tracker/widgets/review_tab.dart';

/// The running session is a live editorial readout, not the old ring: the
/// readout is Persian, it names the state and start time, and it measures
/// progress toward a session goal the user can change before or during the
/// session. Reaching that goal is a state, never an automatic stop.
class _FakeClock {
  _FakeClock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration step) {
    now = now.add(step);
  }
}

/// The readout is a styled [Text.rich] so its separators can sit quieter than
/// the digits. Its plain text is still exactly [faStopwatch].
Finder findStopwatch(Duration duration) => find.byWidgetPredicate(
  (widget) =>
      widget is RichText && widget.text.toPlainText() == faStopwatch(duration),
  description: 'stopwatch ${faStopwatch(duration)}',
);

void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late Lesson lesson;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    lesson = await LessonRepository(appDatabase.db).create('ریاضی', null, null);
  });

  tearDown(() async {
    await appDatabase.close();
  });

  OverallStats statsWithToday(int todaySeconds) => OverallStats(
    totalLessons: 1,
    totalReviews: 1,
    totalSeconds: todaySeconds,
    mostReviewed: null,
    perLesson: const [],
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
            overallStats: statsWithToday(10 * 60),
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

  testWidgets(
    'the running timer names its state, start time and session goal',
    (tester) async {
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
        find.text(
          faDotJoin([
            'شروع ${faTime(DateTime(2026, 9, 7, 9, 39))}',
            'هدف این جلسه ${faMinutes(25 * 60)}',
          ]),
        ),
        findsOneWidget,
      );
      // 6 of the default 25 minutes is 24%, with 19 minutes left.
      expect(find.text(faPercent(24)), findsOneWidget);
      expect(
        find.text(rtl('${faDurationPlain(19 * 60)} مانده')),
        findsOneWidget,
      );
      expect(find.text(rtl('هدف جلسه: ${faMinutes(25 * 60)}')), findsOneWidget);
      expect(find.text('هدف این جلسه کامل شد'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the goal can be changed before and during a session', (
    tester,
  ) async {
    final clock = _FakeClock(DateTime(2026, 9, 7, 9, 39));
    final viewModel = newViewModel(clock);
    await pumpReviewTab(tester, viewModel);

    // Before the session: pick the 50-minute preset.
    await tester.tap(find.text(rtl('هدف جلسه: ${faMinutes(25 * 60)}')));
    await tester.pumpAndSettle();
    expect(find.text('هدف این جلسه'), findsOneWidget);
    await tester.tap(find.text(faMinutes(50 * 60)));
    await tester.pump();
    await tester.tap(find.text('ثبت هدف'));
    await tester.pumpAndSettle();

    expect(viewModel.sessionGoal, const Duration(minutes: 50));
    expect(find.text(rtl('هدف جلسه: ${faMinutes(50 * 60)}')), findsOneWidget);

    // Start, then change the target during the session through custom input.
    await tester.ensureVisible(find.text('شروع مرور'));
    await tester.tap(find.text('شروع مرور'));
    await tester.pump();
    expect(viewModel.isRunning, isTrue);

    await tester.tap(find.text(rtl('هدف جلسه: ${faMinutes(50 * 60)}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('دلخواه'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('session_goal_custom_field')),
      '15',
    );
    await tester.tap(find.text('ثبت هدف'));
    await tester.pumpAndSettle();

    expect(viewModel.isRunning, isTrue);
    expect(viewModel.sessionGoal, const Duration(minutes: 15));
    clock.advance(const Duration(minutes: 6));
    await tester.pump(const Duration(seconds: 1));

    expect(find.text(faPercent(40)), findsOneWidget);
    expect(find.text(rtl('${faDurationPlain(9 * 60)} مانده')), findsOneWidget);
    expect(
      await const SessionGoalPreferenceService().loadMinutes(),
      15,
      reason: 'the choice must be the one the next session loads',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('99% and one second left, then reached without stopping', (
    tester,
  ) async {
    final clock = _FakeClock(DateTime(2026, 9, 7, 9, 39));
    final viewModel = await startSession(tester, clock);
    clock.advance(const Duration(minutes: 24, seconds: 59));
    await pumpReviewTab(tester, viewModel);

    expect(find.text(faPercent(99)), findsOneWidget);
    expect(find.text(rtl('${faDurationPlain(1)} مانده')), findsOneWidget);
    expect(find.text('هدف این جلسه کامل شد'), findsNothing);

    clock.advance(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));

    expect(find.text(faPercent(100)), findsOneWidget);
    expect(find.text('هدف این جلسه کامل شد'), findsOneWidget);
    expect(find.textContaining('جلسه خودکار تمام نشد'), findsOneWidget);
    expect(viewModel.isRunning, isTrue);
    expect(viewModel.isPaused, isFalse);
    expect(find.text('پایان و ثبت'), findsOneWidget);

    clock.advance(const Duration(minutes: 1));
    await tester.pump(const Duration(seconds: 1));

    expect(findStopwatch(const Duration(minutes: 26)), findsOneWidget);
    expect(find.text('هدف این جلسه کامل شد'), findsOneWidget);
    expect(viewModel.isRunning, isTrue);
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
    expect(find.text(faPercent(24)), findsOneWidget);
    expect(find.text(rtl('${faDurationPlain(19 * 60)} مانده')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the reached timer survives 200% text without clipping', (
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
    expect(find.text(faPercent(100)), findsOneWidget);
    expect(find.text('هدف این جلسه کامل شد'), findsOneWidget);
    expect(find.text('پایان و ثبت'), findsOneWidget);

    await tester.ensureVisible(find.text('توقف موقت'));
    await tester.tap(find.text('توقف موقت'));
    await tester.pump();
    expect(find.text('زمان‌سنج متوقف است'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the reached timer survives 200% text in the mobile layout', (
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
    expect(find.text('هدف این جلسه کامل شد'), findsOneWidget);
    expect(find.text('پایان و ثبت'), findsOneWidget);

    await tester.ensureVisible(find.text('توقف موقت'));
    await tester.tap(find.text('توقف موقت'));
    await tester.pump();
    expect(find.text('زمان‌سنج متوقف است'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
