import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/core/platform/window_service.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/features/home/screens/home_screen.dart';
import 'package:study_review_tracker/features/reminders/services/reminder_service.dart';

import 'support/home_shell_harness.dart';

class _FakeReminderScheduler implements ReminderScheduler {
  final List<List<DateTime>> replaced = [];
  int cancelCalls = 0;
  bool failNextReplace = false;

  @override
  Future<void> replaceDailyReminders(List<DateTime> times) async {
    if (failNextReplace) {
      failNextReplace = false;
      throw StateError('plugin failed');
    }
    replaced.add(List<DateTime>.unmodifiable(times));
  }

  @override
  Future<void> cancelDailyReminders() async {
    cancelCalls++;
  }
}

/// The daily reminder from the user's side: the settings menu opens the
/// dialog, invalid input and scheduler failures stay visible inside it, and a
/// successful save reports the time in a snackbar and persists it.
void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late LessonRepository lessons;
  late ReviewRepository reviews;
  late _FakeReminderScheduler scheduler;
  final fixedNow = DateTime(2026, 12, 18, 6, 30);

  setUp(() async {
    SharedPreferences.setMockInitialValues(const {});
    installDesktopWindowMocks();
    scheduler = _FakeReminderScheduler();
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

  ReminderService buildService() =>
      ReminderService(scheduler: scheduler, now: () => fixedNow);

  Future<void> pumpHome(WidgetTester tester, ReminderService service) async {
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
            reminderService: service,
          ),
        ),
      ),
    );
  }

  Future<void> openReminderDialog(WidgetTester tester) async {
    await tester.tap(find.byTooltip('تنظیمات و داده‌ها'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('یادآوری روزانه'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'ذخیره'));
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  testWidgets(
      'the menu opens the reminder dialog, enabling reports the time and disabling cancels it',
      (tester) async {
    final service = buildService();
    await pumpHome(tester, service);

    await openReminderDialog(tester);
    expect(find.text('یادآوری روزانه'), findsOneWidget);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, '۲۰:۰۰');

    await tester.enterText(find.byType(TextField), '۰۷:۳۰');
    await tester.tap(find.text('یادآوری روزانه فعال باشد'));
    await tester.pump();
    await save(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.textContaining('یادآوری روزانه برای ساعت'), findsOneWidget);
    expect(find.textContaining('۰۷:۳۰'), findsOneWidget);
    expect(scheduler.replaced, hasLength(1));
    expect(scheduler.replaced.single, hasLength(30));
    expect(scheduler.replaced.single.first, DateTime(2026, 12, 18, 7, 30));
    final preferences = await tester.runAsync(SharedPreferences.getInstance);
    expect(preferences!.getBool('daily_reminder_enabled'), isTrue);
    expect(preferences.getInt('daily_reminder_hour'), 7);
    expect(preferences.getInt('daily_reminder_minute'), 30);

    // Let the first snackbar leave so the next one is shown immediately.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await openReminderDialog(tester);
    final tile = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
    expect(tile.value, isTrue);
    await tester.tap(find.text('یادآوری روزانه فعال باشد'));
    await tester.pump();
    await save(tester);

    expect(find.text('یادآوری روزانه خاموش شد.'), findsOneWidget);
    expect(scheduler.cancelCalls, 1);
    expect(preferences.getBool('daily_reminder_enabled'), isFalse);
    expect(preferences.getInt('daily_reminder_hour'), 7);
    expect(tester.takeException(), isNull);
  });

  testWidgets('turning the reminder off does not fail on an unreadable time',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'daily_reminder_enabled': true,
      'daily_reminder_hour': 7,
      'daily_reminder_minute': 30,
    });
    final service = buildService();
    await pumpHome(tester, service);
    await openReminderDialog(tester);

    await tester.enterText(find.byType(TextField), 'نامعتبر');
    await tester.tap(find.text('یادآوری روزانه فعال باشد'));
    await tester.pump();
    await save(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('یادآوری روزانه خاموش شد.'), findsOneWidget);
    expect(
      find.text('ساعت را به شکل ۲۴ ساعته و مانند ۲۰:۳۰ وارد کنید.'),
      findsNothing,
    );
    expect(scheduler.cancelCalls, 1);
    final settings = await tester.runAsync(service.loadSettings);
    expect(
      settings,
      const ReminderSettings(enabled: false, hour: 7, minute: 30),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid time and scheduler failure stay visible in the dialog',
      (tester) async {
    final service = buildService();
    await pumpHome(tester, service);
    await openReminderDialog(tester);

    await tester.enterText(find.byType(TextField), '۲۵:۰۰');
    await tester.tap(find.text('یادآوری روزانه فعال باشد'));
    await tester.pump();
    await save(tester);
    expect(
      find.text('ساعت را به شکل ۲۴ ساعته و مانند ۲۰:۳۰ وارد کنید.'),
      findsOneWidget,
    );
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(scheduler.replaced, isEmpty);

    await tester.enterText(find.byType(TextField), '۰۸:۰۰');
    scheduler.failNextReplace = true;
    await save(tester);

    expect(
      find.textContaining('فعال کردن یادآوری روزانه ناموفق بود'),
      findsOneWidget,
    );
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(scheduler.replaced, isEmpty);
    expect(find.textContaining('فعال شد'), findsNothing);
    final settings = await tester.runAsync(service.loadSettings);
    expect(settings, ReminderSettings.defaults);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'a failing startup refresh shows its error instead of dropping it',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'daily_reminder_enabled': true,
      'daily_reminder_hour': 10,
      'daily_reminder_minute': 15,
    });
    scheduler.failNextReplace = true;
    final service = buildService();
    await pumpHome(tester, service);
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.textContaining('به‌روزرسانی یادآوری روزانه ناموفق بود'),
      findsOneWidget,
    );
    expect(scheduler.replaced, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
