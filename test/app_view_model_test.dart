import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/features/review/services/review_schedule_preferences_service.dart';
import 'package:study_review_tracker/features/statistics/services/smart_recommender.dart';
import 'package:study_review_tracker/app/app_view_model.dart';

/// `refresh()` is fired from many places, including fire-and-forget calls in
/// initState and the overlay IPC handler, so disposal and concurrency are the
/// interesting cases here.
void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late AppViewModel viewModel;

  /// Frozen "today" (a Wednesday noon): every session date below derives
  /// from this, so no run can race midnight and flip a day bucket.
  late DateTime now;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    now = DateTime(2026, 8, 20, 12);
    viewModel = AppViewModel(
      lessonRepository: LessonRepository(appDatabase.db),
      reviewRepository: ReviewRepository(appDatabase.db),
      clock: () => now,
    );
  });

  tearDown(() async {
    await appDatabase.close();
  });

  group('study persona preference', () {
    test('setStudyPersona persists and answers null on success', () async {
      SharedPreferences.setMockInitialValues({});

      final error = await viewModel.setStudyPersona(StudyPersona.catchUp);

      expect(error, isNull);
      expect(viewModel.studyPersona, StudyPersona.catchUp);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('study_persona'), StudyPersona.catchUp.name);
    });

    test('a fresh refresh loads the saved choice before ranking', () async {
      SharedPreferences.setMockInitialValues({});
      await viewModel.setStudyPersona(StudyPersona.goalOriented);

      // A brand-new instance on the same database and the same preference
      // store: the choice must already be installed when the insights pass
      // of this refresh ranks with it, not applied afterwards.
      final reloaded = AppViewModel(
        lessonRepository: LessonRepository(appDatabase.db),
        reviewRepository: ReviewRepository(appDatabase.db),
        clock: () => now,
      );
      await reloaded.refresh();

      expect(reloaded.loadError, isNull);
      expect(reloaded.studyPersona, StudyPersona.goalOriented);
      expect(reloaded.analyticsInsights, isNotNull);
      reloaded.dispose();
    });
  });

  group('target retention preference', () {
    test('persists the preset and rebuilds the queue on it', () async {
      SharedPreferences.setMockInitialValues({});
      final lessonId = (await viewModel.lessonRepository.create(
        'زیست‌شناسی',
        null,
        null,
      ))
          .lessonId!;
      final earlier = now.subtract(const Duration(days: 2));
      final latest = now.subtract(const Duration(days: 1));
      await viewModel.reviewRepository.create(
        lessonId,
        earlier,
        earlier.add(const Duration(hours: 1)),
        countsAsReview: true,
        quality: 1,
      );
      final newest = await viewModel.reviewRepository.create(
        lessonId,
        latest,
        latest.add(const Duration(hours: 1)),
        countsAsReview: true,
        quality: 1,
      );

      await viewModel.refresh();
      int intervalOf(int sessionId) => viewModel.scheduledReviews
          .firstWhere((item) => item.sessionId == sessionId)
          .intervalDays!;
      final before = intervalOf(newest.sessionId!);

      final error = await viewModel.setTargetRetention(0.95);

      expect(error, isNull);
      expect(viewModel.targetRetention, 0.95);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getDouble('review_schedule_target_retention'), 0.95);
      // The newest item is the one scheduled from both ratings, so its
      // interval is where the higher target must show up immediately.
      expect(intervalOf(newest.sessionId!), lessThan(before));
      viewModel.dispose();
    });

    test('a fresh refresh loads the saved target before scheduling', () async {
      SharedPreferences.setMockInitialValues({
        'review_schedule_target_retention': 0.80,
      });

      final reloaded = AppViewModel(
        lessonRepository: LessonRepository(appDatabase.db),
        reviewRepository: ReviewRepository(appDatabase.db),
        clock: () => now,
      );
      await reloaded.refresh();

      expect(reloaded.loadError, isNull);
      expect(reloaded.targetRetention, 0.80);
      reloaded.dispose();
    });

    test('a warm refresh follows a target changed outside the view model',
        () async {
      SharedPreferences.setMockInitialValues({});
      final lessonId = (await viewModel.lessonRepository.create(
        'فیزیک',
        null,
        null,
      ))
          .lessonId!;
      final earlier = now.subtract(const Duration(days: 2));
      final latest = now.subtract(const Duration(days: 1));
      await viewModel.reviewRepository.create(
        lessonId,
        earlier,
        earlier.add(const Duration(hours: 1)),
        countsAsReview: true,
        quality: 1,
      );
      final newest = await viewModel.reviewRepository.create(
        lessonId,
        latest,
        latest.add(const Duration(hours: 1)),
        countsAsReview: true,
        quality: 1,
      );

      await viewModel.refresh();
      int intervalOf(int sessionId) => viewModel.scheduledReviews
          .firstWhere((item) => item.sessionId == sessionId)
          .intervalDays!;
      final before = intervalOf(newest.sessionId!);
      // The first refresh has cached the graded-history signature. Change
      // the saved target behind the view model's back, then warm-refresh:
      // the fit is unchanged, but the queue's projection must not stay on
      // the old target.
      await const ReviewSchedulePreferencesService().saveTargetRetention(
        0.80,
      );

      await viewModel.refreshAggregates();

      expect(viewModel.loadError, isNull);
      expect(viewModel.targetRetention, 0.80);
      expect(intervalOf(newest.sessionId!), greaterThan(before));
      viewModel.dispose();
    });
  });

  test('refresh leaves the fit unpersonalized on ungraded flagged sessions',
      () async {
    final lessonId = (await viewModel.lessonRepository.create(
      'شیمی',
      null,
      null,
    ))
        .lessonId!;
    final start = now.subtract(const Duration(hours: 2));
    // counts_as_review rows without a grade carry the schedule but give the
    // calibration nothing to fit on.
    await viewModel.reviewRepository.create(
      lessonId,
      start,
      start.add(const Duration(minutes: 30)),
      countsAsReview: true,
    );

    await viewModel.refresh();

    expect(viewModel.loadError, isNull);
    final calibration = viewModel.memoryCalibration;
    expect(calibration, isNotNull);
    expect(calibration!.personalized, isFalse);
    expect(calibration.holdoutEvents, 0);

    viewModel.dispose();
  });

  test('refresh loads lessons, stats, history, and the schedule', () async {
    final lessonId = (await viewModel.lessonRepository.create(
      'ریاضی',
      null,
      null,
    ))
        .lessonId!;
    final start = now.subtract(const Duration(hours: 2));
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
    // 90 days of daily activity, oldest-first - the statistics dashboard
    // scopes this down to whatever window the reader picks.
    expect(viewModel.dailyActivity, hasLength(90));
    expect(
      viewModel.dailyActivity.last.date,
      DateTime(2026, 8, 20),
    );
    expect(viewModel.analyticsInsights, isNotNull);
    expect(viewModel.scheduledReviews, hasLength(1));
    // A lesson auto-selects so the review tab is immediately usable.
    expect(viewModel.selectedLessonId, lessonId);

    viewModel.dispose();
  });

  test('an uncalibrated plan keeps its dueAt order in the queue', () async {
    // Two lessons, no grades: the calibration is rejected, so the risk
    // reorder stays silent and the plan's own order (oldest debt first) is
    // what the queue shows - the same order dueItems filters, not a second
    // ordering of its own.
    final older = (await viewModel.lessonRepository.create(
      'کهن',
      null,
      null,
    ))
        .lessonId!;
    final newer = (await viewModel.lessonRepository.create(
      'تازه',
      null,
      null,
    ))
        .lessonId!;
    await viewModel.reviewRepository.create(
      older,
      now.subtract(const Duration(days: 10)),
      now.subtract(const Duration(days: 10)).add(const Duration(minutes: 30)),
      countsAsReview: true,
    );
    await viewModel.reviewRepository.create(
      newer,
      now.subtract(const Duration(days: 8)),
      now.subtract(const Duration(days: 8)).add(const Duration(minutes: 30)),
      countsAsReview: true,
    );

    await viewModel.refresh();

    expect(viewModel.loadError, isNull);
    expect(viewModel.memoryCalibration?.personalized, isFalse);
    expect(
      viewModel.scheduledReviews.map((review) => review.lesson.lessonId),
      [older, newer],
    );
    expect(
      viewModel.dueReviews.map((review) => review.lesson.lessonId),
      [older, newer],
    );

    viewModel.dispose();
  });

  test('the daily plan includes a review due later today', () async {
    SharedPreferences.setMockInitialValues({
      'review_schedule_intervals_days': ['1'],
    });
    final lessonId = (await viewModel.lessonRepository.create(
      'هندسه',
      null,
      null,
    ))
        .lessonId!;
    // Yesterday evening plus a one-day interval lands at 18:30 today, while
    // the frozen clock is noon: the queue is not due yet, but the plan is.
    final start = DateTime(2026, 8, 19, 18);
    await viewModel.reviewRepository.create(
      lessonId,
      start,
      start.add(const Duration(minutes: 30)),
      countsAsReview: true,
    );

    await viewModel.refresh();

    expect(viewModel.loadError, isNull);
    expect(viewModel.dueReviews, isEmpty);
    expect(viewModel.scheduledReviews, hasLength(1));
    expect(viewModel.dailyPlan, isNotNull);
    expect(viewModel.dailyPlan!.items, hasLength(1));
    expect(viewModel.dailyPlan!.items.single.isOverdue, isFalse);
    expect(viewModel.dailyPlan!.items.single.reason, 'امروز سررسید');

    viewModel.dispose();
  });

  test('refresh records a rejected calibration on thin graded history',
      () async {
    final lessonId = (await viewModel.lessonRepository.create(
      'ریاضی',
      null,
      null,
    ))
        .lessonId!;
    // Inserted newest-first on purpose: the replay must be ordered by the
    // repository's end_time clause, not by insertion order.
    final laterStart = now.subtract(const Duration(hours: 2));
    final earlierStart = now.subtract(const Duration(days: 3));
    await viewModel.reviewRepository.create(
      lessonId,
      laterStart,
      laterStart.add(const Duration(minutes: 30)),
      countsAsReview: true,
      quality: 1,
    );
    await viewModel.reviewRepository.create(
      lessonId,
      earlierStart,
      earlierStart.add(const Duration(hours: 1)),
      countsAsReview: true,
      quality: 0,
    );

    await viewModel.refresh();

    expect(viewModel.loadError, isNull);
    // Two graded reviews are far below the calibration floor, so the fit is
    // attempted and rejected: the card must show not-enough-data, never a
    // defaults-vs-defaults comparison.
    final calibration = viewModel.memoryCalibration;
    expect(calibration, isNotNull);
    expect(calibration!.personalized, isFalse);
    expect(calibration.holdoutEvents, 0);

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
    final start = now.subtract(const Duration(hours: 3));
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
    final start = now.subtract(const Duration(hours: 2));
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
      // 15 days ago with default intervals [7, 14, 45]: the single flagged
      // session is round 1, so the seed is the second entry (14 days) and
      // the item is due since yesterday.
      final start = now.subtract(const Duration(days: 15));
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
      // ... and the chain advanced exactly one link: the settled round-1
      // row is unflagged, the new round-2 row quotes seed[1] (14 days).
      expect(viewModel.scheduledReviews, hasLength(1));
      final next = viewModel.scheduledReviews.single;
      expect(next.reviewCount, 2);
      expect(next.sessionId, result.completedSessionId);
      expect(
        next.dueAt.isAfter(now.add(const Duration(days: 6))),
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

      // Undo deletes the recorded session and hands the anchor back to the
      // source row.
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

  test('rateReview records the rating and rebuilds the plan', () async {
    final lessonId = (await viewModel.lessonRepository.create(
      'ریاضی',
      null,
      null,
    ))
        .lessonId!;
    final start = now.subtract(const Duration(days: 8));
    final session = await viewModel.reviewRepository.create(
      lessonId,
      start,
      start.add(const Duration(minutes: 20)),
      countsAsReview: true,
    );
    await viewModel.refresh();
    expect(viewModel.scheduledReviews, hasLength(1));

    final error = await viewModel.rateReview(session.sessionId!, 2);

    expect(error, isNull);
    // Still one item per lesson; the rating feeds the next rebuild.
    expect(viewModel.scheduledReviews, hasLength(1));
    expect(
      viewModel.scheduledReviews.single.intervalSource,
      isNotNull,
    );

    final missing = await viewModel.rateReview(999999, 1);
    expect(missing, isNotNull);

    viewModel.dispose();
  });

  test('removeQueuedReview unflags the anchor but keeps history', () async {
    final lessonId = (await viewModel.lessonRepository.create(
      'ریاضی',
      null,
      null,
    ))
        .lessonId!;
    final start = now.subtract(const Duration(days: 20));
    final session = await viewModel.reviewRepository.create(
      lessonId,
      start,
      start.add(const Duration(minutes: 20)),
      countsAsReview: true,
    );
    await viewModel.refresh();
    expect(viewModel.scheduledReviews, hasLength(1));

    final error = await viewModel.removeQueuedReview(session.sessionId!);

    expect(error, isNull);
    // The queue item is gone, but unlike deleteReviewSession the row stays
    // in history and statistics.
    expect(viewModel.scheduledReviews, isEmpty);
    expect(viewModel.historyTotal, 1);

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

        final start = now.subtract(const Duration(minutes: 30));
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
        final start = now.subtract(const Duration(minutes: 30));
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
      final start = now.subtract(const Duration(hours: 1));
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

    test('a separator-only query is not treated as an active history filter',
        () async {
      final lessonId = (await viewModel.lessonRepository.create(
        'ریاضی',
        null,
        null,
      ))
          .lessonId!;
      final start = now.subtract(const Duration(hours: 1));
      await viewModel.reviewRepository.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 10)),
        notes: 'مشتق‌گیری',
      );
      await viewModel.refresh();

      await viewModel.setHistoryQuery('—');

      expect(
        viewModel.hasHistoryFilters,
        isFalse,
        reason: 'folding leaves nothing to match, so no filter is applied',
      );
      expect(viewModel.historySessions, hasLength(1));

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
      final start = now.subtract(const Duration(hours: 1));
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
      final start = now.subtract(const Duration(hours: 1));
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

  group('graded history signature', () {
    ReviewSession graded(String start, String end, {int quality = 1}) {
      return ReviewSession(
        lessonId: 1,
        startTime: start,
        endTime: end,
        durationSeconds: 900,
        countsAsReview: true,
        quality: quality,
        createdAt: start,
      );
    }

    test('editing a duration changes the signature', () {
      final before = [graded('2026-08-01T09:00:00', '2026-08-01T09:30:00')];
      final after = [graded('2026-08-01T09:00:00', '2026-08-01T10:30:00')];
      expect(
        gradedHistorySignature(after),
        isNot(equals(gradedHistorySignature(before))),
        reason: 'the fit reads endTime gaps, so the key must cover them',
      );
    });

    test('reordering history keeps the signature', () {
      final a = graded('2026-08-01T09:00:00', '2026-08-01T09:30:00');
      final b = graded(
        '2026-08-03T09:00:00',
        '2026-08-03T09:30:00',
        quality: 2,
      );
      expect(
        gradedHistorySignature([a, b]),
        gradedHistorySignature([b, a]),
      );
    });

    test('unrated sessions do not participate', () {
      final rated = [graded('2026-08-01T09:00:00', '2026-08-01T09:30:00')];
      final unrated = const ReviewSession(
        lessonId: 2,
        startTime: '2026-08-02T09:00:00',
        endTime: '2026-08-02T09:30:00',
        durationSeconds: 900,
        countsAsReview: true,
        createdAt: '2026-08-02T09:00:00',
      );
      expect(
        gradedHistorySignature([...rated, unrated]),
        gradedHistorySignature(rated),
      );
    });
  });

  group('archived lessons', () {
    test('leave the active list but keep their history', () async {
      final lessonId = (await viewModel.lessonRepository.create(
        'بایگانی‌شده',
        null,
        null,
      ))
          .lessonId!;
      await ReviewRepository(appDatabase.db).create(
        lessonId,
        now.subtract(const Duration(hours: 2)),
        now.subtract(const Duration(hours: 1)),
      );
      await viewModel.lessonRepository.setArchived(lessonId, true);

      await viewModel.refresh();

      expect(viewModel.loadError, isNull);
      // The sidebar, the queue and the plan are active-only...
      expect(viewModel.lessons, isEmpty);
      // ...the statistics page still has the lesson for its session.
      expect(viewModel.archivedLessons, hasLength(1));
      final stats = viewModel.overallStats!;
      expect(stats.totalLessons, 1);
      expect(stats.totalReviews, 1);
    });

    test('come back through restoreLesson', () async {
      final lessonId = (await viewModel.lessonRepository.create(
        'بازگشتی',
        null,
        null,
      ))
          .lessonId!;
      await viewModel.lessonRepository.setArchived(lessonId, true);
      await viewModel.refresh();
      expect(viewModel.lessons, isEmpty);

      final error = await viewModel.restoreLesson(lessonId);

      expect(error, isNull);
      expect(viewModel.lessons.single.lessonId, lessonId);
      expect(viewModel.archivedLessons, isEmpty);
    });
  });
}
