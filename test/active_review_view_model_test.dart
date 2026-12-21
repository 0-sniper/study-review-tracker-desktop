import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/shared/data/exceptions.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/features/review/view_models/active_review_view_model.dart';
import 'package:study_review_tracker/features/review/widgets/review_tab.dart';

/// A repository that fails every write, to prove a failed save does not throw
/// away the session the user just recorded.
class _FailingReviewRepository extends ReviewRepository {
  _FailingReviewRepository(super.db);

  var createCalls = 0;

  @override
  Future<Never> create(
    int lessonId,
    DateTime startTime,
    DateTime endTime, {
    Duration? activeDuration,
    bool countsAsReview = true,
    bool fromQueue = false,
    int? sourceSessionId,
    int? quality,
    int? reviewRound,
    String? notes,
    SessionSource? source,
  }) async {
    createCalls++;
    throw const RepositoryException('دیسک پر است.');
  }
}

/// A wall clock the test advances by hand. Callable so it can be passed as
/// the view model's `clock`.
class _FakeClock {
  _FakeClock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration step) {
    now = now.add(step);
  }
}

void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late Lesson lesson;

  setUp(() async {
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    lesson = await LessonRepository(appDatabase.db).create('فیزیک', null, null);
  });

  tearDown(() async {
    await appDatabase.close();
  });

  /// A wall clock the test advances by hand: sessions "run" for minutes with
  /// zero real waiting (the old suite slept 6 real seconds per test to pass
  /// the 5-second minimum session length - ~40s of wall time).
  _FakeClock fakeClock() => _FakeClock(DateTime(2026, 8, 20, 10));

  test('a timer started from the queue records a queue review', () async {
    final reviews = ReviewRepository(appDatabase.db);
    final clock = fakeClock();
    final viewModel = ActiveReviewViewModel(
      reviewRepository: reviews,
      clock: clock.call,
    );
    addTearDown(viewModel.dispose);
    final source = await reviews.create(
      lesson.lessonId!,
      clock.now.subtract(const Duration(days: 1)),
      clock.now
          .subtract(const Duration(days: 1))
          .add(const Duration(minutes: 10)),
      countsAsReview: true,
    );

    viewModel.setLesson(lesson);
    // What home_screen does for the queue's play button.
    viewModel.start(countsAsReview: true, sourceSessionId: source.sessionId);
    clock.advance(const Duration(minutes: 8));

    expect(await viewModel.stop(), isNull);

    final saved = (await reviews.getAll())
        .firstWhere((row) => row.sessionId != source.sessionId);
    expect(saved.queueReviewNo, 1);
  });

  test('a timer continues the queue count of the item it was started from',
      () async {
    final reviews = ReviewRepository(appDatabase.db);
    final clock = fakeClock();
    final viewModel = ActiveReviewViewModel(
      reviewRepository: reviews,
      clock: clock.call,
    );
    addTearDown(viewModel.dispose);
    final base = clock.now.subtract(const Duration(days: 2));
    final lessonId = lesson.lessonId!;

    Future<ReviewSession> complete({
      required DateTime start,
      required int round,
      required int sourceId,
    }) =>
        reviews.recordCompletion(
          lessonId: lessonId,
          startTime: start,
          endTime: start.add(const Duration(minutes: 10)),
          durationSeconds: 600,
          nextRound: round,
          sourceSessionId: sourceId,
        );

    // Chain A has already reached tag 3, so the lesson-wide max is 3.
    final anchorA = await reviews.create(
      lessonId,
      base,
      base.add(const Duration(minutes: 10)),
      countsAsReview: true,
      notes: 'مدل اتمی بور',
    );
    final a1 = await complete(
      start: base.add(const Duration(hours: 1)),
      round: 2,
      sourceId: anchorA.sessionId!,
    );
    final a2 = await complete(
      start: base.add(const Duration(hours: 2)),
      round: 3,
      sourceId: a1.sessionId!,
    );
    final a3 = await complete(
      start: base.add(const Duration(hours: 3)),
      round: 4,
      sourceId: a2.sessionId!,
    );
    expect(a3.queueReviewNo, 3);

    // A different session of the same lesson is still on its own tag 1.
    final anchorB = await reviews.create(
      lessonId,
      base.add(const Duration(minutes: 20)),
      base.add(const Duration(minutes: 30)),
      countsAsReview: true,
      notes: 'طیف نشری خطی',
    );
    final b1 = await complete(
      start: base.add(const Duration(hours: 4)),
      round: 5,
      sourceId: anchorB.sessionId!,
    );
    expect(b1.queueReviewNo, 1);

    viewModel.setLesson(lesson);
    viewModel.start(countsAsReview: true, sourceSessionId: b1.sessionId);
    clock.advance(const Duration(minutes: 8));
    expect(await viewModel.stop(), isNull);

    final (savedId, _) = viewModel.takeLastSavedSession();
    final saved =
        (await reviews.getAll()).firstWhere((row) => row.sessionId == savedId);
    // The timer continues chain B (1 -> 2), not the lesson's max (3 -> 4).
    expect(saved.queueReviewNo, 2);
  });

  test('a flagged recorder session never becomes a queue review', () async {
    final reviews = ReviewRepository(appDatabase.db);
    final clock = fakeClock();
    final viewModel = ActiveReviewViewModel(
      reviewRepository: reviews,
      clock: clock.call,
    );
    addTearDown(viewModel.dispose);

    viewModel.setLesson(lesson);
    // The recorder's "count it in the queue" tick, with no queue source.
    viewModel.start(countsAsReview: true);
    clock.advance(const Duration(minutes: 8));

    expect(await viewModel.stop(), isNull);

    final saved = (await reviews.getAll()).single;
    expect(saved.countsAsReview, isTrue);
    expect(saved.queueReviewNo, isNull);
  });

  test('stop persists the session and then clears the timer', () async {
    final reviews = ReviewRepository(appDatabase.db);
    final clock = fakeClock();
    final viewModel = ActiveReviewViewModel(
      reviewRepository: reviews,
      clock: clock.call,
    );
    addTearDown(viewModel.dispose);

    viewModel.setLesson(lesson);
    viewModel.start(title: 'مرور فصل ۲');
    expect(viewModel.isRunning, isTrue);
    expect(viewModel.interactionLocked.value, isTrue);

    clock.advance(const Duration(minutes: 10));

    final error = await viewModel.stop();

    expect(error, isNull);
    expect(viewModel.isRunning, isFalse);
    expect(viewModel.lesson, isNull);
    expect(viewModel.interactionLocked.value, isFalse);

    final stored = await reviews.getAll();
    expect(stored, hasLength(1));
    expect(stored.single.notes, 'مرور فصل ۲');
    expect(stored.single.durationSeconds, 10 * 60);
  });

  test('stop marks the saved row once for the quality prompt', () async {
    final reviews = ReviewRepository(appDatabase.db);
    final clock = fakeClock();
    final viewModel = ActiveReviewViewModel(
      reviewRepository: reviews,
      clock: clock.call,
    );
    addTearDown(viewModel.dispose);

    viewModel.setLesson(lesson);
    viewModel.start(countsAsReview: true);
    clock.advance(const Duration(minutes: 10));

    expect(await viewModel.stop(), isNull);

    final (sessionId, flagged) = viewModel.takeLastSavedSession();
    expect(sessionId, isNotNull);
    expect(flagged, isTrue);
    // Single-consume: a second take finds nothing, so a later failed stop
    // can never re-rate this session.
    expect(viewModel.takeLastSavedSession(), (null, false));
  });

  test('a timed queue start carries its source debt exactly once', () async {
    final reviews = ReviewRepository(appDatabase.db);
    final viewModel = ActiveReviewViewModel(reviewRepository: reviews);
    addTearDown(viewModel.dispose);

    viewModel.setLesson(lesson);
    viewModel.start(countsAsReview: true, sourceSessionId: 42);

    // The marker survives while the timer runs and is consumed once, so one
    // save settles exactly one queue debt.
    expect(viewModel.takeTimedSourceSessionId(), 42);
    expect(viewModel.takeTimedSourceSessionId(), isNull);

    // A cancel drops the marker without touching the queue.
    viewModel.cancel();
    viewModel.setLesson(lesson);
    viewModel.start(countsAsReview: true, sourceSessionId: 43);
    viewModel.cancel();
    expect(viewModel.takeTimedSourceSessionId(), isNull);
  });

  test('a failed save keeps the session recoverable instead of losing it',
      () async {
    final failing = _FailingReviewRepository(appDatabase.db);
    final clock = fakeClock();
    final viewModel = ActiveReviewViewModel(
      reviewRepository: failing,
      clock: clock.call,
    );
    addTearDown(viewModel.dispose);

    viewModel.setLesson(lesson);
    viewModel.start();
    clock.advance(const Duration(minutes: 10));

    final error = await viewModel.stop();

    expect(error, 'دیسک پر است.');
    // The state used to be cleared before the insert, so the recorded time was
    // gone for good the moment the write failed.
    expect(viewModel.isRunning, isTrue);
    expect(viewModel.isPaused, isTrue);
    expect(viewModel.lesson, lesson);
    expect(viewModel.elapsed, const Duration(minutes: 10));

    // Retrying is possible.
    final retry = await viewModel.stop();
    expect(retry, 'دیسک پر است.');
    expect(failing.createCalls, 2);
  });

  test('pause excludes break time from the persisted duration', () async {
    final reviews = ReviewRepository(appDatabase.db);
    final clock = fakeClock();
    final viewModel = ActiveReviewViewModel(
      reviewRepository: reviews,
      clock: clock.call,
    );
    addTearDown(viewModel.dispose);

    viewModel.setLesson(lesson);
    viewModel.start();
    clock.advance(const Duration(minutes: 6));
    viewModel.pause();
    final atPause = viewModel.elapsed;
    expect(atPause, const Duration(minutes: 6));

    clock.advance(const Duration(minutes: 3));
    // The paused interval must not accumulate.
    expect(viewModel.elapsed, atPause);

    final error = await viewModel.stop();
    expect(error, isNull);

    final stored = await reviews.getAll();
    expect(stored.single.durationSeconds, atPause.inSeconds);
  });

  test('a backward clock jump during a segment keeps the measured time',
      () async {
    final reviews = ReviewRepository(appDatabase.db);
    final clock = fakeClock();
    final viewModel = ActiveReviewViewModel(
      reviewRepository: reviews,
      clock: clock.call,
    );
    addTearDown(viewModel.dispose);

    viewModel.setLesson(lesson);
    viewModel.start();
    clock.advance(const Duration(minutes: 6));
    viewModel.pause();
    expect(viewModel.elapsed, const Duration(minutes: 6));

    viewModel.resume();
    clock.advance(const Duration(minutes: 3));
    // NTP correction: the wall clock moves back before the resumed segment
    // started, so that segment's difference is negative.
    clock.advance(const Duration(minutes: -7));
    viewModel.pause();

    // The six minutes already measured before the jump must not be eaten by
    // the negative segment.
    expect(viewModel.elapsed, const Duration(minutes: 6));
  });

  test('a clock jump behind the start still saves the measured time', () async {
    final reviews = ReviewRepository(appDatabase.db);
    final clock = fakeClock();
    final viewModel = ActiveReviewViewModel(
      reviewRepository: reviews,
      clock: clock.call,
    );
    addTearDown(viewModel.dispose);

    viewModel.setLesson(lesson);
    viewModel.start();
    clock.advance(const Duration(minutes: 6));
    viewModel.pause();
    // NTP correction: now is before the session started.
    clock.advance(const Duration(minutes: -10));

    final error = await viewModel.stop();

    expect(error, isNull);
    final stored = (await reviews.getAll()).single;
    expect(stored.durationSeconds, 360);
    expect(
      DateTime.parse(stored.endTime)
          .difference(DateTime.parse(stored.startTime)),
      const Duration(minutes: 6),
    );
  });

  test('cancel discards the session without writing anything', () async {
    final reviews = ReviewRepository(appDatabase.db);
    final viewModel = ActiveReviewViewModel(reviewRepository: reviews);
    addTearDown(viewModel.dispose);

    viewModel.setLesson(lesson);
    viewModel.start();
    viewModel.cancel();

    expect(viewModel.isRunning, isFalse);
    expect(viewModel.interactionLocked.value, isFalse);
    expect(await reviews.getAll(), isEmpty);
  });

  test('concurrent stops write the session only once', () async {
    final reviews = ReviewRepository(appDatabase.db);
    final clock = fakeClock();
    final viewModel = ActiveReviewViewModel(
      reviewRepository: reviews,
      clock: clock.call,
    );
    addTearDown(viewModel.dispose);

    viewModel.setLesson(lesson);
    viewModel.start();
    clock.advance(const Duration(minutes: 10));

    // The overlay window and the in-page button can both fire a stop.
    final results = await Future.wait([viewModel.stop(), viewModel.stop()]);

    expect(results.every((error) => error == null), isTrue);
    expect(await reviews.getAll(), hasLength(1));
  });

  test('elapsedListenable mirrors the clock without notifying the whole model',
      () async {
    // The review tab subscribes the timer readout to this instead of the
    // whole ActiveReviewViewModel. The fake clock makes the assertions exact:
    // no waiting for the real 1-second ticker, one tick is enough to prove
    // the notifier follows.
    final reviews = ReviewRepository(appDatabase.db);
    final clock = fakeClock();
    final viewModel = ActiveReviewViewModel(
      reviewRepository: reviews,
      clock: clock.call,
    );
    addTearDown(viewModel.dispose);

    viewModel.setLesson(lesson);
    viewModel.start();
    expect(viewModel.elapsedListenable.value, Duration.zero);

    clock.advance(const Duration(minutes: 6));
    // Let the real 1-second ticker fire once so the notifier picks up the
    // faked time.
    await Future<void>.delayed(const Duration(milliseconds: 1200));

    expect(
      viewModel.elapsedListenable.value,
      const Duration(minutes: 6),
    );

    final error = await viewModel.stop();
    expect(error, isNull);
    expect(
      viewModel.elapsedListenable.value,
      Duration.zero,
      reason: 'the reset after a successful stop zeroes the notifier '
          'along with the accumulator',
    );
  });

  test('lesson switching is blocked while a session exists', () async {
    final reviews = ReviewRepository(appDatabase.db);
    final other =
        await LessonRepository(appDatabase.db).create('شیمی', null, null);
    final viewModel = ActiveReviewViewModel(reviewRepository: reviews);
    addTearDown(viewModel.dispose);

    viewModel.setLesson(lesson);
    viewModel.start();
    viewModel.setLesson(other);

    expect(viewModel.lesson, lesson);
  });

  testWidgets('starting a new review clears stale form state', (tester) async {
    final reviews = ReviewRepository(appDatabase.db);
    final viewModel = ActiveReviewViewModel(reviewRepository: reviews);
    addTearDown(viewModel.dispose);

    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 520,
              child: ReviewTab(
                viewModel: viewModel,
                selectedLesson: lesson,
                scheduledReviews: const [],
                onDueReviewSelected: (_) {},
                onDueReviewStarted: (_) {},
                onReviewCompleted: (_) async =>
                    (error: null, completedSessionId: null),
                onReviewCompletionUndone: ({
                  required completedSessionId,
                  required sourceSessionId,
                }) async =>
                    null,
                reviewIntervalsDays: const [1, 3, 7],
                onReviewIntervalsChanged: (_) async => null,
                targetRetention: 0.9,
                onTargetRetentionChanged: (_) async => null,
                dailyGoalMinutes: 30,
                onDailyGoalChanged: (_) async => null,
                overallStats: null,
                onStopped: () async {},
                onReviewDeleted: (_) async => null,
                onManualEntry: () {},
              ),
            ),
          ),
        ),
      ),
    );

    final titleField = find.byKey(const ValueKey('review_title_field'));
    expect(titleField, findsOneWidget);
    final titleTextField = tester.widget<TextField>(titleField);
    titleTextField.controller?.text = 'مرور فصل ۲';
    await tester.pump();
    expect(
      titleTextField.controller?.text ?? '',
      'مرور فصل ۲',
    );

    final startButton = find.text('شروع مرور');
    await tester.ensureVisible(startButton);
    await tester.tap(startButton);
    await tester.pump();

    expect(find.text('لغو بدون ذخیره'), findsOneWidget);

    await tester.tap(find.text('لغو بدون ذخیره'));
    await tester.pump();

    expect(find.byKey(const ValueKey('review_title_field')), findsOneWidget);
    final resetField = tester.widget<TextField>(
      find.byKey(const ValueKey('review_title_field')),
    );
    expect(resetField.controller?.text ?? '', isEmpty);
  });

  test('calls after dispose do not throw', () async {
    final reviews = ReviewRepository(appDatabase.db);
    final viewModel = ActiveReviewViewModel(reviewRepository: reviews);

    viewModel.setLesson(lesson);
    viewModel.start();
    viewModel.dispose();

    expect(() => viewModel.pause(), returnsNormally);
    expect(() => viewModel.resume(), returnsNormally);
    expect(() => viewModel.cancel(), returnsNormally);
    expect(() => viewModel.setLesson(lesson), returnsNormally);
    await expectLater(viewModel.stop(), completes);
  });
}
