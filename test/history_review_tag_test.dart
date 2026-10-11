import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/data/app_database.dart';
import 'package:study_review_tracker/data/lesson_repository.dart';
import 'package:study_review_tracker/data/review_repository.dart';
import 'package:study_review_tracker/view_models/app_view_model.dart';
import 'package:study_review_tracker/widgets/history_tab.dart';

/// The "مرور" tag marks rows born as queue completions (a chain link:
/// reviewRound != null), so they are never confused with plain study
/// readings - in either layout, and even after the anchor is settled
/// (unflagged).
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
    final id = lesson.lessonId!;
    final now = DateTime.now().toUtc();

    Future<void> row({
      required int daysAgo,
      required bool flagged,
      int? round,
    }) =>
        reviews.create(
          id,
          now.subtract(Duration(days: daysAgo, hours: 1)),
          now.subtract(Duration(days: daysAgo)),
          countsAsReview: flagged,
          reviewRound: round,
        );

    // Queue-born, still flagged.
    await row(daysAgo: 1, flagged: true, round: 2);
    // Plain study reading.
    await row(daysAgo: 2, flagged: false);
    // Settled anchor: unflagged, but queue-born.
    await row(daysAgo: 5, flagged: false, round: 1);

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

  testWidgets('desktop rows tag queue-born sessions only', (tester) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await pumpHistory(tester);

    expect(find.text('مرور'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile rows tag queue-born sessions only', (tester) async {
    await pumpHistory(tester);

    expect(find.text('مرور'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });
}
