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

import 'support/home_shell_harness.dart';

/// The CSV import from the user's side: the menu opens the import dialog, the
/// file picker hands the file to ImportService, and the summary shown after
/// the import names every invalid row while the valid rows are already saved.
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
    tempDir = Directory.systemTemp.createTempSync('srt_import_widget_');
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

  testWidgets(
      'a mixed CSV import shows the error count, row numbers and reasons, and saves the valid rows',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // The header is row 1. Rows 3 and 4 are broken; rows 2 and 5 are valid.
    final file = File('${tempDir.path}/mixed.csv');
    file.writeAsStringSync(
      'lesson_id,lesson_name,review_id,review_startTime,review_endTime,'
      'review_durationSeconds,review_notes,review_source\n'
      'L1,ریاضی,R1,2026-08-20T09:00:00.000Z,2026-08-20T09:30:00.000Z,'
      '1800,فصل ۱,timed\n'
      'L1,ریاضی,R2,not-a-date,2026-08-20T09:30:00.000Z,1800,ردیف خراب,timed\n'
      'L1,ریاضی,R3,2026-08-21T09:00:00.000Z,2026-08-21T09:30:00.000Z,'
      '0,مدت خراب,timed\n'
      'L1,ریاضی,R4,2026-08-22T09:00:00.000Z,2026-08-22T09:30:00.000Z,'
      '1800,فصل ۲,quick\n',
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

    await tester.tap(find.byTooltip('تنظیمات و داده‌ها'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ورود CSV'));
    await tester.pumpAndSettle();
    expect(find.text('انتخاب فایل'), findsOneWidget);

    await tester.tap(find.text('انتخاب فایل'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 300));
    expect(pickerCalls, 1);
    expect(find.textContaining('۲ مرور وارد شد'), findsOneWidget);
    expect(find.textContaining('۲ ردیف نامعتبر'), findsOneWidget);
    expect(find.textContaining('ردیف ۳'), findsOneWidget);
    expect(find.textContaining('ردیف ۴'), findsOneWidget);
    expect(find.textContaining('تاریخ شروع'), findsOneWidget);
    expect(find.textContaining('مدت مرور'), findsOneWidget);

    final stored = await tester.runAsync(() => reviews.getAll());
    expect(stored, hasLength(2));
    expect(stored!.map((s) => s.notes).toSet(), {'فصل ۱', 'فصل ۲'});
    expect(stored.map((s) => s.source?.dbValue).toSet(), {'timed', 'quick'});
    expect(await tester.runAsync(() => lessons.getAll()), hasLength(1));
    expect(tester.takeException(), isNull);
  });
}
