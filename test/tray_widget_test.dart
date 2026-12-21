import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/core/platform/tray_service.dart';
import 'package:study_review_tracker/core/platform/window_service.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/features/home/screens/home_screen.dart';

import 'support/home_shell_harness.dart';

class _FakeTrayAdapter implements TrayAdapter {
  int installCalls = 0;
  int uninstallCalls = 0;
  Future<void> Function(TrayCommand command)? onCommand;

  @override
  Future<void> install(
    Future<void> Function(TrayCommand command) callback,
  ) async {
    installCalls++;
    onCommand = callback;
  }

  @override
  Future<void> uninstall() async {
    uninstallCalls++;
  }

  Future<void> invoke(TrayCommand command) async {
    await onCommand!(command);
  }
}

/// The tray from the user's side: mounting the main shell installs the tray,
/// its commands reach the real window service, and leaving the shell removes
/// the tray icon.
void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late LessonRepository lessons;
  late ReviewRepository reviews;
  late _FakeTrayAdapter adapter;
  late TrayService tray;
  late List<String> calls;

  setUp(() async {
    SharedPreferences.setMockInitialValues(const {});
    installDesktopWindowMocks();
    adapter = _FakeTrayAdapter();
    tray = TrayService(adapter: adapter, supported: true);
    calls = <String>[];
    final window = WindowService.instance;
    window.showWindow = () async => calls.add('show');
    window.focusWindow = () async => calls.add('focus');
    window.hideWindow = () async => calls.add('hide');
    window.closeWindow = () async => calls.add('close');
    window.setPreventClose = (value) async => calls.add('prevent:$value');
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    lessons = LessonRepository(appDatabase.db);
    reviews = ReviewRepository(appDatabase.db);
  });

  tearDown(() async {
    final window = WindowService.instance;
    window.confirmClose = null;
    window.showWindow = null;
    window.focusWindow = null;
    window.hideWindow = null;
    window.closeWindow = null;
    window.setPreventClose = null;
    await appDatabase.close();
  });

  testWidgets('the shell installs the tray and routes its commands',
      (tester) async {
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
            trayService: tray,
          ),
        ),
      ),
    );

    expect(adapter.installCalls, 1);
    expect(tray.isInstalled, isTrue);

    await tester.runAsync(() => adapter.invoke(TrayCommand.showWindow));
    expect(calls, ['show', 'focus']);

    calls.clear();
    await tester.runAsync(() => adapter.invoke(TrayCommand.hideWindow));
    expect(calls, ['hide']);

    calls.clear();
    await tester.runAsync(() => adapter.invoke(TrayCommand.exitApp));
    expect(calls, ['show', 'focus', 'prevent:false', 'close']);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    expect(adapter.uninstallCalls, 1);
    expect(tester.takeException(), isNull);
  });
}
