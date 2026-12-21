import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/shared/theme/app_theme.dart';
import 'package:study_review_tracker/app/app_view_model.dart';
import 'package:study_review_tracker/features/history/widgets/history_tab.dart';

/// The history sheet's hierarchy, pinned where a test can see it: the page
/// opens on the number of sessions it holds (the screen's own datum) instead
/// of repeating its name as the headline, the table's header separates by the
/// hairline the rest of the app uses rather than a grey wash, and a row is a
/// control - clicking anywhere on it selects the session.
void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late AppViewModel viewModel;
  late Lesson math;
  late int mathId;

  setUp(() async {
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    final lessons = LessonRepository(appDatabase.db);
    final reviews = ReviewRepository(appDatabase.db);
    math = await lessons.create('ریاضی', null, null);
    mathId = math.lessonId!;
    final biologyId = (await lessons.create(
      'زیست‌شناسی',
      null,
      null,
    ))
        .lessonId!;
    final now = DateTime(2026, 10, 12, 19);

    await reviews.create(
      mathId,
      now.subtract(const Duration(days: 1, hours: 1)),
      now.subtract(const Duration(days: 1)),
      countsAsReview: false,
      notes: 'فصل ۲',
    );
    await reviews.create(
      mathId,
      now.subtract(const Duration(days: 3, hours: 1)),
      now.subtract(const Duration(days: 3)),
    );
    await reviews.create(
      biologyId,
      now.subtract(const Duration(days: 2, hours: 1)),
      now.subtract(const Duration(days: 2)),
    );

    viewModel = AppViewModel(
      lessonRepository: lessons,
      reviewRepository: reviews,
    );
    // The history page reads the lesson list the shell loaded with the
    // aggregates; this test drives the page alone, so it hands the page the
    // same list instead of booting every service `refresh()` would touch.
    viewModel.lessons = [math];
    await viewModel.refreshHistory();
  });

  tearDown(() async {
    viewModel.dispose();
    await appDatabase.close();
  });

  Future<void> pumpHistory(
    WidgetTester tester, {
    Size size = const Size(1400, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: HistoryTab(viewModel: viewModel, onMessage: (_) {}),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('the page opens on the number of sessions, not its name', (
    tester,
  ) async {
    await pumpHistory(tester);

    final total = tester.widget<Text>(
      find.byKey(const Key('history-session-total')),
    );
    expect(total.data, faNum(3));
    expect(total.style?.fontSize, 34);
    expect(total.style?.fontWeight, FontWeight.w800);

    // The page's name is still stated, but as the quiet overline the review
    // and statistics sheets use - not as a second competing headline.
    final name = tester.widget<Text>(find.text('تاریخچهٔ مرور'));
    expect(name.style?.fontSize, 12);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the headline follows the active filter', (tester) async {
    await pumpHistory(tester);
    // The page's own database work has to run outside the FakeAsync body, or
    // the FFI completion never arrives and the test hangs with zero CPU.
    await tester.runAsync(() => viewModel.setHistoryFilter(mathId));
    await pumpHistory(tester);

    final total = tester.widget<Text>(
      find.byKey(const Key('history-session-total')),
    );
    expect(total.data, faNum(2));
    expect(find.text('حذف فیلترها'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the table header separates by a hairline, not a wash', (
    tester,
  ) async {
    await pumpHistory(tester);

    final header = tester.widget<Container>(
      find.byKey(const Key('history-table-header')),
    );
    final decoration = header.decoration! as BoxDecoration;
    expect(decoration.color, isNull);
    final border = decoration.border! as Border;
    expect(
      border.bottom.color,
      buildAppTheme().colorScheme.outlineVariant,
    );
    expect(border.bottom.width, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a row is a control: clicking it selects the session', (
    tester,
  ) async {
    await pumpHistory(tester);
    expect(find.text('۱ جلسه انتخاب شده'), findsNothing);

    await tester.tap(find.text('فصل ۲'));
    await tester.pump();
    expect(find.text('۱ جلسه انتخاب شده'), findsOneWidget);

    await tester.tap(find.text('فصل ۲'));
    await tester.pump();
    expect(find.text('۱ جلسه انتخاب شده'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
