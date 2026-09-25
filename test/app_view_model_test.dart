import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/data/app_database.dart';
import 'package:study_review_tracker/data/lesson_repository.dart';
import 'package:study_review_tracker/data/review_repository.dart';
import 'package:study_review_tracker/view_models/app_view_model.dart';

/// `refresh()` is fired from many places, including fire-and-forget calls in
/// initState and the overlay IPC handler, so disposal and concurrency are the
/// interesting cases here.
void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late AppViewModel viewModel;

  setUp(() async {
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    viewModel = AppViewModel(
      lessonRepository: LessonRepository(appDatabase.db),
      reviewRepository: ReviewRepository(appDatabase.db),
    );
  });

  tearDown(() async {
    await appDatabase.close();
  });

  test('refresh loads lessons, stats, history, and the schedule', () async {
    final lessonId = (await viewModel.lessonRepository.create(
      'ریاضی',
      null,
      null,
    ))
        .lessonId!;
    final start = DateTime.now().subtract(const Duration(hours: 2));
    await viewModel.reviewRepository.create(
      lessonId,
      start,
      start.add(const Duration(minutes: 30)),
      countsAsReview: true,
    );

    await viewModel.refresh();

    expect(viewModel.isLoading, isFalse);
    expect(viewModel.loadError, isNull);
    expect(viewModel.lessons, hasLength(1));
    expect(viewModel.statsByLessonId[lessonId]?.reviewCount, 1);
    expect(viewModel.historySessions, hasLength(1));
    expect(viewModel.overallStats?.totalReviews, 1);
    expect(viewModel.dailyActivity, hasLength(28));
    expect(viewModel.analyticsInsights, isNotNull);
    expect(viewModel.scheduledReviews, hasLength(1));
    // A lesson auto-selects so the review tab is immediately usable.
    expect(viewModel.selectedLessonId, lessonId);

    viewModel.dispose();
  });

  test('refresh after dispose does not throw', () async {
    // The overlay handler and initState both start refresh() without awaiting,
    // so it can still be running when the screen is torn down. Notifying a
    // disposed ChangeNotifier throws.
    final pending = viewModel.refresh();
    viewModel.dispose();

    await expectLater(pending, completes);
  });

  test('a stale concurrent refresh does not overwrite a newer one', () async {
    await viewModel.lessonRepository.create('ریاضی', null, null);
    final first = viewModel.refresh();
    await viewModel.lessonRepository.create('فیزیک', null, null);
    final second = viewModel.refresh();

    await Future.wait([first, second]);

    // The newest refresh wins, so the lesson added in between is present.
    expect(viewModel.lessons, hasLength(2));
    expect(viewModel.isLoading, isFalse);

    viewModel.dispose();
  });

  test('the history filter selects from the already-loaded sessions', () async {
    final mathId = (await viewModel.lessonRepository.create(
      'ریاضی',
      null,
      null,
    ))
        .lessonId!;
    final physicsId = (await viewModel.lessonRepository.create(
      'فیزیک',
      null,
      null,
    ))
        .lessonId!;
    final start = DateTime.now().subtract(const Duration(hours: 3));
    await viewModel.reviewRepository.create(
      mathId,
      start,
      start.add(const Duration(minutes: 20)),
    );
    await viewModel.reviewRepository.create(
      physicsId,
      start.add(const Duration(hours: 1)),
      start.add(const Duration(hours: 1, minutes: 20)),
    );

    viewModel.historyFilterLessonId = mathId;
    await viewModel.refresh();

    expect(viewModel.historySessions, hasLength(1));
    expect(viewModel.historySessions.single.lessonId, mathId);
    // Analytics still sees the full history, not the filtered view.
    expect(viewModel.overallStats?.totalReviews, 2);

    viewModel.dispose();
  });

  test('mutations report a Persian error rather than throwing', () async {
    await viewModel.refresh();
    await viewModel.lessonRepository.create('ریاضی', null, null);

    // A duplicate name violates the unique index.
    final error = await viewModel.addLesson('ریاضی', null, null);

    expect(error, isNotNull);
    expect(error, contains('ریاضی'));

    viewModel.dispose();
  });

  test('deleting the selected lesson moves the selection', () async {
    final firstId = (await viewModel.lessonRepository.create(
      'الف',
      null,
      null,
    ))
        .lessonId!;
    await viewModel.lessonRepository.create('ب', null, null);
    await viewModel.refresh();
    expect(viewModel.selectedLessonId, firstId);

    final error = await viewModel.deleteLesson(firstId);

    expect(error, isNull);
    expect(viewModel.lessons, hasLength(1));
    expect(viewModel.selectedLessonId, isNot(firstId));

    viewModel.dispose();
  });

  test('deleting a session removes it from history instead of just unflagging',
      () async {
    // Regression: deleteReviewSession used to only clear counts_as_review,
    // so the row stayed visible in history and "حذف" appeared to do nothing.
    final lessonId = (await viewModel.lessonRepository.create(
      'ریاضی',
      null,
      null,
    ))
        .lessonId!;
    final start = DateTime.now().subtract(const Duration(hours: 2));
    final sessionId = (await viewModel.reviewRepository.create(
      lessonId,
      start,
      start.add(const Duration(minutes: 30)),
      countsAsReview: true,
    ))
        .sessionId!;
    await viewModel.refresh();
    expect(viewModel.historySessions, hasLength(1));

    final error = await viewModel.deleteReviewSession(sessionId);

    expect(error, isNull);
    expect(viewModel.historySessions, isEmpty);
    expect(viewModel.historyTotal, 0);
    expect(viewModel.overallStats?.totalReviews, 0);

    // A second delete is idempotent: the soft-deleted row is matched again,
    // so it succeeds quietly and history stays empty rather than throwing.
    final missing = await viewModel.deleteReviewSession(sessionId);
    expect(missing, isNull);
    expect(viewModel.historySessions, isEmpty);

    viewModel.dispose();
  });

  test(
    'checking off a due review records 15 minutes and schedules the next',
    () async {
      final lessonId = (await viewModel.lessonRepository.create(
        'ریاضی',
        null,
        null,
      ))
          .lessonId!;
      // 8 days ago with default intervals [7, 14, 45]: due since yesterday.
      final start = DateTime.now().subtract(const Duration(days: 8));
      await viewModel.reviewRepository.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 20)),
        countsAsReview: true,
      );
      await viewModel.refresh();
      expect(viewModel.dueReviews, hasLength(1));
      final due = viewModel.dueReviews.single;

      final result = await viewModel.completeQueuedReview(due);

      expect(result.error, isNull);
      expect(result.completedSessionId, isNotNull);
      // The checked item left the due queue ...
      expect(viewModel.dueReviews, isEmpty);
      // ... and the next review is scheduled from the configured intervals.
      // The chain restarts at the still-flagged sessions, so the new item
      // has reviewCount 1 (shown as «مرور ۲») and is due in ~7 days.
      expect(viewModel.scheduledReviews, hasLength(1));
      final next = viewModel.scheduledReviews.single;
      expect(next.reviewCount, 1);
      expect(
        next.dueAt.isAfter(DateTime.now().add(const Duration(days: 6))),
        isTrue,
      );
      // History keeps both rows. The split follows the flag: the recorded
      // 15 minutes count as review, the unflagged source as study.
      expect(viewModel.historyTotal, 2);
      expect(viewModel.overallStats?.totalSeconds, 35 * 60);
      expect(
        viewModel.overallStats?.reviewSeconds,
        AppViewModel.quickReviewMinutes * 60,
      );
      expect(viewModel.overallStats?.studySeconds, 20 * 60);

      // Undo deletes the recorded session and brings the item back.
      final undoError = await viewModel.undoCompleteQueuedReview(
        completedSessionId: result.completedSessionId!,
        sourceSessionId: due.sessionId,
      );
      expect(undoError, isNull);
      expect(viewModel.dueReviews, hasLength(1));
      expect(viewModel.historyTotal, 1);

      viewModel.dispose();
    },
  );

  test('toggling adaptive intervals rebuilds the plan geometrically', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});

    final lessonId = (await viewModel.lessonRepository.create(
      'ریاضی',
      null,
      null,
    ))
        .lessonId!;
    final thirdEnd = DateTime.now().subtract(const Duration(days: 2));
    for (var i = 0; i < 3; i++) {
      final start = thirdEnd.subtract(Duration(days: (2 - i) * 10));
      await viewModel.reviewRepository.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 10)),
        countsAsReview: true,
      );
    }
    await viewModel.refresh();
    expect(viewModel.useAdaptiveIntervals, isFalse);
    final fixedDue = viewModel.scheduledReviews
        .singleWhere((review) => review.reviewCount == 3)
        .dueAt;

    final error = await viewModel.setUseAdaptiveIntervals(true);

    expect(error, isNull);
    expect(viewModel.useAdaptiveIntervals, isTrue);
    // Fixed [7, 14, 45] puts the 3rd review 45 days out; adaptive 7*2^2=28.
    final adaptiveDue = viewModel.scheduledReviews
        .singleWhere((review) => review.reviewCount == 3)
        .dueAt;
    expect(
      adaptiveDue.difference(fixedDue),
      const Duration(days: -17),
    );
    expect(
      adaptiveDue.difference(thirdEnd).inDays,
      28,
    );

    viewModel.dispose();
  });

  test('an empty database leaves no selection and no error', () async {
    await viewModel.refresh();

    expect(viewModel.loadError, isNull);
    expect(viewModel.lessons, isEmpty);
    expect(viewModel.selectedLessonId, isNull);
    expect(viewModel.dueReviews, isEmpty);

    viewModel.dispose();
  });

  group('refreshAggregates / refreshHistory split', () {
    // refresh() used to reload everything - including a full getAll() of the
    // session table - after every mutation. The two are now independent, so a
    // caller that only changed the visible page does not re-run the
    // statistics/heatmap/plan pass, and vice versa.
    test(
      'refreshHistory alone updates the page without touching stats',
      () async {
        final lessonId = (await viewModel.lessonRepository.create(
          'ریاضی',
          null,
          null,
        ))
            .lessonId!;
        await viewModel.refreshAggregates();
        expect(viewModel.overallStats?.totalReviews, 0);
        expect(
          viewModel.historySessions,
          isEmpty,
          reason: 'refreshAggregates never touches history',
        );

        final start = DateTime.now().subtract(const Duration(minutes: 30));
        await viewModel.reviewRepository.create(
          lessonId,
          start,
          start.add(const Duration(minutes: 10)),
        );
        await viewModel.refreshHistory();

        expect(viewModel.historySessions, hasLength(1));
        expect(
          viewModel.overallStats?.totalReviews,
          0,
          reason: 'refreshHistory never touches the stats already loaded',
        );

        viewModel.dispose();
      },
    );

    test(
      'refreshAggregates alone updates stats without touching the page',
      () async {
        final lessonId = (await viewModel.lessonRepository.create(
          'ریاضی',
          null,
          null,
        ))
            .lessonId!;
        final start = DateTime.now().subtract(const Duration(minutes: 30));
        await viewModel.reviewRepository.create(
          lessonId,
          start,
          start.add(const Duration(minutes: 10)),
        );

        await viewModel.refreshAggregates();

        expect(viewModel.overallStats?.totalReviews, 1);
        expect(
          viewModel.historySessions,
          isEmpty,
          reason: 'the page was never loaded',
        );

        viewModel.dispose();
      },
    );
  });

  group('history controls', () {
    test('setHistoryQuery filters and resets to the first page', () async {
      final lessonId = (await viewModel.lessonRepository.create(
        'ریاضی',
        null,
        null,
      ))
          .lessonId!;
      final start = DateTime.now().subtract(const Duration(hours: 1));
      await viewModel.reviewRepository.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 10)),
        notes: 'مشتق‌گیری',
      );
      await viewModel.reviewRepository.create(
        lessonId,
        start.add(const Duration(hours: 1)),
        start.add(const Duration(hours: 1, minutes: 10)),
        notes: 'انتگرال',
      );
      await viewModel.refresh();
      expect(viewModel.historySessions, hasLength(2));

      await viewModel.setHistoryQuery('مشتق');

      expect(viewModel.historySessions, hasLength(1));
      expect(viewModel.historyTotal, 1);
      expect(viewModel.historyPage, 0);
      expect(viewModel.hasHistoryFilters, isTrue);

      await viewModel.clearHistoryFilters();
      expect(viewModel.historySessions, hasLength(2));
      expect(viewModel.hasHistoryFilters, isFalse);

      viewModel.dispose();
    });

    test(
        'setHistoryFilter narrows to one lesson and clearHistoryFilters '
        'restores the rest', () async {
      final mathId = (await viewModel.lessonRepository.create(
        'ریاضی',
        null,
        null,
      ))
          .lessonId!;
      final physicsId = (await viewModel.lessonRepository.create(
        'فیزیک',
        null,
        null,
      ))
          .lessonId!;
      final start = DateTime.now().subtract(const Duration(hours: 1));
      await viewModel.reviewRepository.create(
        mathId,
        start,
        start.add(const Duration(minutes: 10)),
      );
      await viewModel.reviewRepository.create(
        physicsId,
        start.add(const Duration(hours: 1)),
        start.add(const Duration(hours: 1, minutes: 10)),
      );
      await viewModel.refresh();

      await viewModel.setHistoryFilter(mathId);
      expect(viewModel.historySessions, hasLength(1));
      expect(viewModel.historySessions.single.lessonId, mathId);

      await viewModel.clearHistoryFilters();
      expect(viewModel.historySessions, hasLength(2));

      viewModel.dispose();
    });
  });

  group('markSessionsAsReview', () {
    test('flags selected history sessions and refreshes the plan', () async {
      final lessonId = (await viewModel.lessonRepository.create(
        'ریاضی',
        null,
        null,
      ))
          .lessonId!;
      final start = DateTime.now().subtract(const Duration(hours: 1));
      final created = await viewModel.reviewRepository.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 10)),
      );
      await viewModel.refresh();
      expect(viewModel.scheduledReviews, isEmpty);

      final error = await viewModel.markSessionsAsReview(
        [
          created.sessionId!,
        ],
        countsAsReview: true,
      );

      expect(error, isNull);
      expect(
        viewModel.scheduledReviews,
        hasLength(1),
        reason: 'the review plan is rebuilt from the flagged sessions',
      );
      expect(viewModel.historySessions.single.countsAsReview, isTrue);

      viewModel.dispose();
    });
  });
}
