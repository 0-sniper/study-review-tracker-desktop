import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/app/app_view_model.dart';
import 'package:study_review_tracker/features/history/widgets/history_tab.dart';
import 'package:study_review_tracker/features/review/widgets/manual_review_dialog.dart';

/// Archiving hides a lesson from the pickers, never from what its sessions
/// already mean.
///
/// The active list is the sidebar's, the queue's and the plan's input; the
/// history tab, the totals, the daily series and the session editor read the
/// stored rows instead, and those keep counting an archived lesson's sessions.
/// The editor and the history filter used to build their dropdown items from
/// the active list only, so a value pointing at an archived lesson had no item
/// and the widget threw instead of opening.
///
/// NOTE: all database work lives in setUp, never in the test body - sqflite FFI
/// completions never arrive inside a FakeAsync body (see
/// history_review_tag_test.dart).
void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late AppViewModel viewModel;
  late int archivedLessonId;
  late int activeLessonId;

  setUp(() async {
    SharedPreferences.setMockInitialValues(const {});
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    final lessons = LessonRepository(appDatabase.db);
    final reviews = ReviewRepository(appDatabase.db);

    final active = await lessons.create('زیست', null, null);
    activeLessonId = active.lessonId!;
    final lesson = await lessons.create('ریاضی', null, null);
    archivedLessonId = lesson.lessonId!;
    final start = DateTime.now().subtract(const Duration(days: 3));
    await reviews.create(
      archivedLessonId,
      start,
      start.add(const Duration(minutes: 10)),
      countsAsReview: true,
    );
    await lessons.setArchived(archivedLessonId, true);

    viewModel = AppViewModel(
      lessonRepository: lessons,
      reviewRepository: reviews,
    );
    await viewModel.refresh();
  });

  tearDown(() async {
    viewModel.dispose();
    await appDatabase.close();
  });

  Future<void> pumpHistory(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HistoryTab(viewModel: viewModel, onMessage: (_) {}),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('an archived lesson keeps its sessions in every read total', (
    tester,
  ) async {
    expect(viewModel.lessons.map((lesson) => lesson.name), ['زیست']);
    expect(viewModel.archivedLessons.single.lessonId, archivedLessonId);

    expect(viewModel.historyTotal, 1);
    expect(viewModel.historySessions.single.lessonName, 'ریاضی');
    expect(viewModel.overallStats!.totalSeconds, 600);
    final dailySeconds = viewModel.dailyActivity.fold<int>(
      0,
      (sum, day) => sum + day.totalSeconds,
    );
    expect(dailySeconds, 600);
    expect(viewModel.sessionDigests.single.lessonId, archivedLessonId);

    // Deliberate, not an accident of filtering: the queue and the daily plan
    // are study pickers and read the active list on purpose
    // (`AppViewModel.lessons`), so a lesson the user archived is not scheduled
    // for new reviews - while the recorded time above keeps counting.
    expect(viewModel.scheduledReviews, isEmpty);
    expect(viewModel.dueReviews, isEmpty);
  });

  testWidgets('the history filter reaches an archived lesson', (tester) async {
    await tester.runAsync(() => viewModel.setHistoryFilter(archivedLessonId));

    await pumpHistory(tester);

    expect(tester.takeException(), isNull);
    expect(viewModel.historyTotal, 1);
    expect(find.text('ریاضی'), findsWidgets);
  });

  testWidgets('manual entry ignores an initial lesson it cannot offer', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showManualReviewDialog(
                context,
                viewModel: viewModel,
                lessons: viewModel.lessons,
                initialLessonId: archivedLessonId,
              ),
              child: const Text('باز کردن'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('باز کردن'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(tester.takeException(), isNull);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('زیست'),
      ),
      findsOneWidget,
    );
    expect(activeLessonId, isNotNull);
  });

  testWidgets('the editor opens on a session whose lesson was archived', (
    tester,
  ) async {
    await pumpHistory(tester);

    await tester.tap(find.byTooltip('ویرایش مرور').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(tester.takeException(), isNull);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('ریاضی'),
      ),
      findsOneWidget,
    );
  });
}
