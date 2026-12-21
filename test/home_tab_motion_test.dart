import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/core/platform/window_service.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/features/home/screens/home_screen.dart';

import 'support/home_shell_harness.dart';

/// The tab switch is the one reveal this app does not own.
///
/// Measured the same way as the chart and sheet budgets - the last frame the
/// switch still asked for - with the switch triggered from the keyboard, so a
/// tapped [InkWell]'s ~600ms ripple cannot be mistaken for page motion:
///
/// | sample                                   | last frame |
/// |------------------------------------------|-----------:|
/// | bare `TabBarView`, three empty pages     |     304 ms |
/// | shell, warm switch                       |     304 ms |
/// | shell, first visit to any tab            |     320 ms |
/// | shell, same switch with a 120ms          |     320 ms |
/// | `TabController.animationDuration`        |            |
///
/// The flat 304/320 is Flutter's own `kTabScrollDuration` inside
/// `TabBarView`'s page animation, which ignores the controller's duration;
/// the page content adds nothing (first visit and warm switch cost the same).
/// Under 300ms is therefore not reachable without replacing the slide, so this
/// test pins the floor instead of pretending otherwise: it fails if a widget
/// ever starts animating on top of the switch, which is what made the first
/// version of this measurement read 608ms.
void main() {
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
    final lesson = await lessons.create('زیست‌شناسی', null, null);
    final start = DateTime(2026, 10, 1, 10);
    await reviews.create(
      lesson.lessonId!,
      start,
      start.add(const Duration(minutes: 20)),
      countsAsReview: true,
    );
  });

  tearDown(() async {
    WindowService.instance.confirmClose = null;
    await appDatabase.close();
  });

  Future<void> pressTab(WidgetTester tester, LogicalKeyboardKey digit) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(digit);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
  }

  Future<int> lastScheduledFrame(WidgetTester tester) async {
    var last = 0;
    for (var t = 16; t <= 1600; t += 16) {
      await tester.pump(const Duration(milliseconds: 16));
      if (tester.binding.hasScheduledFrame ||
          tester.binding.transientCallbackCount > 0) {
        last = t;
      }
    }
    return last;
  }

  List<String> texts(WidgetTester tester) => tester
      .widgetList<Text>(find.byType(Text))
      .map((text) => text.data)
      .whereType<String>()
      .toList();

  testWidgets('all three tabs can stay alive together', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await pumpHomeShell(
      tester,
      appShell(
        Scaffold(
          body: HomeScreen(
            lessonRepository: lessons,
            reviewRepository: reviews,
            themeMode: ThemeMode.light,
            onCycleThemeMode: () {},
          ),
        ),
      ),
    );

    // Each tab keeps itself alive, so after this loop all three are mounted
    // at once. Nothing here should be able to claim the shell's shared
    // PrimaryScrollController twice.
    for (final digit in [
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit1,
    ]) {
      await pressTab(tester, digit);
      await lastScheduledFrame(tester);
    }

    // A live scrollbar is the thing that reads the shared controller: scroll
    // the visible tab while the other two stay mounted behind it.
    await tester.drag(
      find.byType(Scrollable).last,
      const Offset(0, -240),
      warnIfMissed: false,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(tester.takeException(), isNull);
  });

  testWidgets('a tab switch settles at the framework floor and never past it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await pumpHomeShell(
      tester,
      appShell(
        Scaffold(
          body: HomeScreen(
            lessonRepository: lessons,
            reviewRepository: reviews,
            themeMode: ThemeMode.light,
            onCycleThemeMode: () {},
          ),
        ),
      ),
    );

    // The first-visit chart reveals run inside the switch, not after it, so
    // a first visit costs the same as a warm one - measured below on the
    // review tab, whose content animates in on arrival.
    await pressTab(tester, LogicalKeyboardKey.digit2);
    final firstVisit = await lastScheduledFrame(tester);
    expect(firstVisit, lessThanOrEqualTo(336));

    await pressTab(tester, LogicalKeyboardKey.digit1);
    final settleMs = await lastScheduledFrame(tester);

    // 304ms is the floor measured on an empty `TabBarView`; 336 leaves the
    // first-visit frame and nothing else. A widget that animates during the
    // switch pushes this to 600+.
    expect(settleMs, lessThanOrEqualTo(336));
    expect(tester.binding.transientCallbackCount, 0);

    final settled = texts(tester);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(texts(tester), settled);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });
}
