import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/core/platform/window_service.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/features/home/screens/home_screen.dart';

import 'support/home_shell_harness.dart';

/// The desktop header's two plain icon buttons were 40x40 - under the 44px
/// touch floor. The goldens show them, but a picture cannot fail a build, so
/// this measures them on the real shell instead.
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

  testWidgets('the desktop header buttons meet the 44px touch floor', (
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
    expect(tester.takeException(), isNull);

    final infoButton = find.ancestor(
      of: find.byTooltip('اطلاعات برنامه'),
      matching: find.byType(IconButton),
    );

    final themeToggle = find.ancestor(
      of: find.byWidgetPredicate(
        (widget) =>
            widget is Tooltip &&
            (widget.message ?? '').contains('برای تغییر کلیک کنید'),
      ),
      matching: find.byType(IconButton),
    );
    expect(themeToggle, findsOneWidget);

    for (final button in [infoButton, themeToggle]) {
      final drawn = _drawnSquare(tester, button);
      expect(drawn.height, greaterThanOrEqualTo(44.0));
      expect(drawn.width, greaterThanOrEqualTo(44.0));
    }
  });

  testWidgets('the shell answers the window close request', (tester) async {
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

    expect(
      WindowService.instance.confirmClose,
      isNotNull,
      reason: 'without a guard the window closes mid-review with no warning',
    );
  });

  testWidgets('a close during a running review asks before it ends', (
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

    await tester.tap(find.text('شروع مرور'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final allowed = WindowService.instance.handleCloseRequest();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('مرور در جریان است'), findsOneWidget);
    await tester.tap(find.text('ادامهٔ مرور'));
    await tester.pump();
    expect(
      await allowed,
      isFalse,
      reason: 'a running session must survive a stray click on the X',
    );
  });
}

/// Reading the size off the `IconButton` itself answers with its 48px tap
/// target, which stays 48 even when the button is drawn at 40. The square the
/// eye sees is the surface the button paints into.
Size _drawnSquare(WidgetTester tester, Finder button) => tester.getSize(
      find.descendant(of: button, matching: find.byType(Material)).first,
    );
