import 'dart:convert';
import 'dart:io';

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
import 'package:study_review_tracker/features/data_management/services/backup_service.dart';

import 'support/home_shell_harness.dart';

/// The JSON backup restore from the user's side: the settings menu opens the
/// file picker, the file goes through BackupService, the confirm dialog shows
/// counts and every skipped row with its reason, and the snackbar repeats the
/// result after applying. A broken file shows its error instead of a dialog.
void main() {
  sqfliteFfiInit();

  const fileSelectorChannel = MethodChannel('plugins.flutter.io/file_selector');

  late AppDatabase appDatabase;
  late LessonRepository lessons;
  late ReviewRepository reviews;
  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues(const {});
    installDesktopWindowMocks();
    tempDir = Directory.systemTemp.createTempSync('srt_backup_widget_');
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    lessons = LessonRepository(appDatabase.db);
    reviews = ReviewRepository(appDatabase.db);
  });

  tearDown(() async {
    WindowService.instance.confirmClose = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileSelectorChannel, null);
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    await appDatabase.close();
  });

  Map<String, Object?> lessonRow({
    String syncId = 'lesson-1',
    String name = 'ریاضی',
  }) =>
      {
        'syncId': syncId,
        'name': name,
        'category': 'ریاضیات',
        'description': null,
        'isArchived': false,
        'createdAt': '2026-08-01T10:00:00.000Z',
        'updatedAt': '2026-08-20T10:00:00.000Z',
        'deletedAt': null,
      };

  Map<String, Object?> reviewRow({
    String syncId = 'review-1',
    Object? startTime = '2026-08-20T09:00:00.000Z',
  }) =>
      {
        'syncId': syncId,
        'lessonSyncId': 'lesson-1',
        'startTime': startTime,
        'endTime': '2026-08-20T09:20:00.000Z',
        'durationSeconds': 1200,
        'countsAsReview': true,
        'quality': 2,
        'reviewRound': 3,
        'queueReviewNo': null,
        'source': 'timed',
        'title': 'فصل ۲',
        'createdAt': '2026-08-20T09:20:00.000Z',
        'updatedAt': '2026-08-20T10:00:00.000Z',
        'deletedAt': null,
      };

  Future<void> pumpHome(WidgetTester tester) async {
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
  }

  Future<void> waitForAsync(WidgetTester tester) async {
    for (var i = 0; i < 15; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets(
      'restoring a mixed JSON backup shows counts, row numbers and reasons, then saves the valid rows',
      (tester) async {
    expect(find.text('ریاضی'), findsNothing);
    final file = File('${tempDir.path}/mixed-backup.json');
    file.writeAsStringSync(
      jsonEncode({
        'format': backupFormatTag,
        'version': backupFormatVersion,
        'lessons': <Map<String, Object?>>[
          lessonRow(),
          {'name': 'بدون شناسه', 'createdAt': '2026-08-01T10:00:00.000Z'},
        ],
        'reviews': <Map<String, Object?>>[
          reviewRow(),
          reviewRow(syncId: 'review-2', startTime: 'not-a-date'),
        ],
      }),
    );
    var pickerCalls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      fileSelectorChannel,
      (call) async {
        pickerCalls++;
        return call.method == 'openFile' ? <String>[file.path] : null;
      },
    );

    await pumpHome(tester);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('تنظیمات و داده‌ها'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('بازیابی پشتیبان'));
    await tester.pumpAndSettle();
    await waitForAsync(tester);

    expect(pickerCalls, 1);
    expect(find.text('بازیابی'), findsOneWidget);
    expect(find.textContaining('۱ درس افزوده خواهد شد'), findsOneWidget);
    expect(find.textContaining('۱ مرور افزوده خواهد شد'), findsOneWidget);
    expect(
      find.textContaining('۲ ردیف نادیده گرفته خواهد شد'),
      findsOneWidget,
    );
    expect(find.textContaining('درس ردیف ۲'), findsOneWidget);
    expect(find.textContaining('مرور ردیف ۲'), findsOneWidget);
    expect(find.textContaining('شناسه'), findsOneWidget);
    expect(find.textContaining('تاریخ شروع'), findsOneWidget);
    expect(await tester.runAsync(() => reviews.getAll()), isEmpty);

    await tester.tap(find.widgetWithText(FilledButton, 'بازیابی'));
    await tester.pumpAndSettle();
    await waitForAsync(tester);

    expect(find.textContaining('۱ درس افزوده شد'), findsOneWidget);
    expect(find.textContaining('۱ مرور افزوده شد'), findsOneWidget);
    expect(find.textContaining('۲ ردیف نادیده گرفته شد'), findsOneWidget);
    expect(find.textContaining('درس ردیف ۲'), findsOneWidget);
    expect(find.textContaining('مرور ردیف ۲'), findsOneWidget);

    final storedLessons =
        await tester.runAsync(() => lessons.getAll(includeArchived: true));
    final storedReviews = await tester.runAsync(() => reviews.getAll());
    expect(storedLessons, hasLength(1));
    expect(storedLessons!.single.name, 'ریاضی');
    expect(storedReviews, hasLength(1));
    expect(storedReviews!.single.notes, 'فصل ۲');
    expect(storedReviews.single.source?.dbValue, 'timed');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'a backup from a newer version shows its clear error and changes nothing',
      (tester) async {
    final file = File('${tempDir.path}/newer-backup.json');
    file.writeAsStringSync(
      jsonEncode({
        'format': backupFormatTag,
        'version': backupFormatVersion + 1,
        'lessons': <Object?>[],
        'reviews': <Object?>[],
      }),
    );
    var pickerCalls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      fileSelectorChannel,
      (call) async {
        pickerCalls++;
        return call.method == 'openFile' ? <String>[file.path] : null;
      },
    );

    await pumpHome(tester);
    await tester.tap(find.byTooltip('تنظیمات و داده‌ها'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('بازیابی پشتیبان'));
    await tester.pumpAndSettle();
    await waitForAsync(tester);

    expect(pickerCalls, 1);
    expect(find.widgetWithText(FilledButton, 'بازیابی'), findsNothing);
    expect(find.textContaining('جدیدتر'), findsOneWidget);
    expect(await tester.runAsync(() => lessons.getAll()), isEmpty);
    expect(await tester.runAsync(() => reviews.getAll()), isEmpty);
    expect(tester.takeException(), isNull);
  });
}
