import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';
import 'package:study_review_tracker/data/app_database.dart';
import 'package:study_review_tracker/data/lesson_repository.dart';
import 'package:study_review_tracker/data/review_repository.dart';
import 'package:study_review_tracker/models/review_session.dart';
import 'package:study_review_tracker/view_models/app_view_model.dart';
import 'package:study_review_tracker/widgets/history_tab.dart';

/// The "مرور" badge marks rows **born as queue completions** and carries the
/// number of that review in the lesson's queue history. A reading the recorder
/// saved - even one ticked "count it in the queue" - is not a queue review and
/// must never wear it.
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

  void expectTwoBadges() {
    // Four rows exist; only the two queue completions are badged.
    expect(find.text('مرور'), findsNWidgets(2));
    expect(find.text(faNum(1)), findsOneWidget);
    expect(find.text(faNum(2)), findsOneWidget);
    expect(
      find.byTooltip('این جلسه از طریق صف مرور ثبت شده است (بار ${faNum(2)})'),
      findsOneWidget,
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

    expectTwoBadges();
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile rows badge queue reviews with their count', (
    tester,
  ) async {
    await pumpHistory(tester);

    expectTwoBadges();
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

        expect(find.text('مرور'), findsNWidgets(2));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
