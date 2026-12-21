import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/app/app_view_model.dart';
import 'package:study_review_tracker/features/history/widgets/history_tab.dart';

/// The "مرور" badge marks rows **born as queue completions** and carries the
/// number of that review in its own session chain. Two sessions of one lesson
/// each start at 1; only repeats of the same chain advance. A reading the
/// recorder saved - even one ticked "count it in the queue" - is not a queue
/// review and must never wear it.
///
/// NOTE: all database work lives in setUp/tearDown, never in the test
/// body. sqflite FFI completions never arrive inside a testWidgets
/// FakeAsync body - the body hangs with zero CPU. Verified by bisection:
/// identical open/close passes in setUp, hangs in the body.
void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late AppViewModel viewModel;

  setUp(() async {
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    final lessons = LessonRepository(appDatabase.db);
    final reviews = ReviewRepository(appDatabase.db);
    final lesson = await lessons.create('شیمی', null, null);
    final lessonId = lesson.lessonId!;
    final now = DateTime.now().toUtc();

    Future<ReviewSession> study({
      required int daysAgo,
      required bool flagged,
      String? title,
    }) =>
        reviews.create(
          lessonId,
          now.subtract(Duration(days: daysAgo, hours: 1)),
          now.subtract(Duration(days: daysAgo)),
          countsAsReview: flagged,
          notes: title,
        );

    Future<ReviewSession> complete({
      required int daysAgo,
      required int nextRound,
      required int sourceSessionId,
    }) =>
        reviews.recordCompletion(
          lessonId: lessonId,
          startTime: now.subtract(Duration(days: daysAgo, hours: 1)),
          endTime: now.subtract(Duration(days: daysAgo)),
          durationSeconds: 600,
          nextRound: nextRound,
          sourceSessionId: sourceSessionId,
        );

    // Plain study reading: never a queue review.
    await study(daysAgo: 6, flagged: false);
    // Recorded by the recorder, then ticked "count it in the queue".
    await study(daysAgo: 4, flagged: true, title: 'جرم اتمی');
    // Two real queue completions; each settles the row it came from.
    final anchor = await study(daysAgo: 3, flagged: true);
    final first = await complete(
      daysAgo: 2,
      nextRound: 2,
      sourceSessionId: anchor.sessionId!,
    );
    await complete(
      daysAgo: 1,
      nextRound: 3,
      sourceSessionId: first.sessionId!,
    );
    // A second session of the same lesson starts its own count at 1. The old
    // lesson-wide counter badged it as the first chain's next review.
    final spectrum = await study(
      daysAgo: 2,
      flagged: true,
      title: 'طیف نشری خطی',
    );
    await complete(
      daysAgo: 1,
      nextRound: 2,
      sourceSessionId: spectrum.sessionId!,
    );

    viewModel = AppViewModel(
      lessonRepository: lessons,
      reviewRepository: reviews,
    );
    await viewModel.refreshHistory();
  });

  tearDown(() async {
    viewModel.dispose();
    await appDatabase.close();
  });

  Future<void> pumpHistory(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HistoryTab(viewModel: viewModel, onMessage: (_) {}),
        ),
      ),
    );
    await tester.pump();
  }

  void expectThreeBadges() {
    // Five rows exist; only the three queue completions are badged. Both
    // chains start at 1; only the first chain has reached 2.
    expect(find.text('مرور'), findsNWidgets(3));
    expect(find.text(faNum(1)), findsNWidgets(2));
    expect(find.text(faNum(2)), findsOneWidget);
    expect(
      find.byTooltip('این جلسه از طریق صف مرور ثبت شده است (بار ${faNum(2)})'),
      findsOneWidget,
    );
    expect(
      find.byTooltip('این جلسه از طریق صف مرور ثبت شده است (بار ${faNum(1)})'),
      findsNWidgets(2),
    );
  }

  testWidgets('desktop rows badge queue reviews with their count', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await pumpHistory(tester);

    expectThreeBadges();
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile rows badge queue reviews with their count', (
    tester,
  ) async {
    await pumpHistory(tester);

    expectThreeBadges();
    expect(tester.takeException(), isNull);
  });

  // The badge grows with the Windows text scaler instead of clipping inside a
  // fixed-height box - the same convention the statistics page pins.
  for (final scale in [1.5, 2.0]) {
    testWidgets(
      'the badge lays out at ${(scale * 100).round()}% text scaling',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        await pumpHistory(tester);

        expect(find.text('مرور'), findsNWidgets(3));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
