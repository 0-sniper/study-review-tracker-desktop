import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/features/review/services/adaptive_memory_service.dart';
import 'package:study_review_tracker/features/statistics/services/analytics_service.dart';
import 'package:study_review_tracker/features/review/services/fsrs.dart';
import 'package:study_review_tracker/features/review/services/fsrs_optimizer.dart';
import 'package:study_review_tracker/features/review/services/fsrs_replay.dart';
import 'package:study_review_tracker/features/review/services/queue_risk_order.dart';
import 'package:study_review_tracker/features/review/services/review_schedule_service.dart';
import 'package:study_review_tracker/features/statistics/services/smart_recommender.dart';
import 'package:study_review_tracker/app/app_view_model.dart';

// The calibration must reach the app, not just exist: one graded history in,
// the scheduler and the analytics pass both running on the fitted parameters,
// and no refit while the history stands still.
void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late AppViewModel viewModel;

  /// Frozen "today": every simulated review below sits in the past, so no run
  /// can race midnight.
  late DateTime now;

  setUp(() async {
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    now = DateTime(2027, 3, 1, 12);
    viewModel = AppViewModel(
      lessonRepository: LessonRepository(appDatabase.db),
      reviewRepository: ReviewRepository(appDatabase.db),
      clock: () => now,
    );
  });

  tearDown(() async {
    viewModel.dispose();
    await appDatabase.close();
  });

  /// The learner's grades: a fast forgetter's reviews, simulated from a curve
  /// the app is never told. Same shape as the one the backtest tool prints.
  ///
  /// Only the initial stabilities are pushed down. FSRS-5's D0 formula
  /// (w4 - exp(w5*(G-1)) + 1) starts a card more optimistic than the FSRS-4.5
  /// D0(G) = w4 - (G-3)*w5 it replaced - the lower difficulty feeds the
  /// (11 - D) growth term directly - so a curve that used to beat the
  /// published one on this history now needs smaller S0 values, not a
  /// different growth shape.
  Future<List<int>> seedFastForgetter() async {
    final truth = List<double>.from(const FSRSParameters().w);
    truth[0] = 0.02; // again
    truth[2] = 0.2; // good
    truth[3] = 0.8; // easy
    truth[8] = 0.32; // stability growth
    truth[9] = 0.16; // growth decay
    truth[11] = 0.9; // stability after a lapse
    final fsrs = FSRS(FSRSParameters(w: truth));

    var state = 23;
    double next() {
      state = (state * 1103515245 + 12345) & 0x7fffffff;
      return state / 0x7fffffff;
    }

    final sessionIds = <int>[];
    for (var lesson = 1; lesson <= 8; lesson++) {
      final lessonId = (await viewModel.lessonRepository.create(
        'درس $lesson',
        null,
        null,
      ))
          .lessonId!;
      var memory = fsrs.initState();
      var moment = DateTime(2026, 1, 1).add(Duration(days: lesson * 2));
      for (var r = 0; r < 18; r++) {
        int quality;
        if (r == 0) {
          quality = next() < 0.3 ? 2 : 1;
        } else {
          final gap = 8 + (next() * 38).floor();
          moment = moment.add(Duration(days: gap));
          memory = memory.copyWith(elapsedDays: gap);
          final probability = fsrs.getRetrievability(
            memory,
            memory.elapsedDays,
          );
          quality = next() < probability ? (next() < 0.3 ? 2 : 1) : 0;
        }
        final session = await viewModel.reviewRepository.create(
          lessonId,
          moment,
          moment.add(const Duration(minutes: 25)),
          countsAsReview: true,
          quality: quality,
        );
        sessionIds.add(session.sessionId!);
        memory = fsrs.repeat(memory, FSRSGrade.fromQuality(quality)!).state;
      }
    }
    return sessionIds;
  }

  test('the graded history personalizes the model the app runs on', () async {
    final sessionIds = await seedFastForgetter();

    await viewModel.refresh();

    final calibration = viewModel.memoryCalibration;
    expect(calibration, isNotNull);
    expect(
      calibration!.personalized,
      isTrue,
      reason: 'a lapse-rich history from a curve unlike the published one '
          'must personalize',
    );
    expect(
      viewModel.fsrs.parameters.w,
      isNot(const FSRSParameters().w),
      reason: 'the shared FSRS instance must carry the fitted parameters',
    );

    // ...and the queue really was built from those parameters, not from a
    // second default-configured scheduler left behind. The comparison
    // rebuilds the exact model set the view model installs - the aggregate
    // fit plus every lesson-owned fit - through the same public API, so a
    // schedule that ignored the per-lesson models fails here.
    final lessonModels = await fitMemoryModelOffThread(
      await viewModel.reviewRepository.getFlaggedSessions(),
    );
    final withFitted = ReviewScheduleService(
      adaptiveMemoryService: AdaptiveMemoryService(
        fsrs: FSRS(lessonModels.global.parameters),
        fsrsByLesson: {
          for (final entry in lessonModels.ownedByLesson.entries)
            entry.key: FSRS(entry.value),
        },
      ),
    ).buildSchedule(
      lessons: viewModel.lessons,
      sessions: await viewModel.reviewRepository.getFlaggedSessions(),
      intervalsDays: viewModel.reviewIntervalsDays,
    );
    expect(viewModel.scheduledReviews, hasLength(withFitted.length));
    // Compared per session, not per position: the personalized model turns
    // the queue's in-class risk order on, so the view model's list is no
    // longer the plan's dueAt order - the intervals are what must match.
    final actualBySession = {
      for (final item in viewModel.scheduledReviews)
        if (item.sessionId != null) item.sessionId!: item.intervalDays,
    };
    for (final item in withFitted) {
      expect(actualBySession[item.sessionId], item.intervalDays);
    }

    final withPublished = {
      for (final item in const ReviewScheduleService(
        adaptiveMemoryService: AdaptiveMemoryService(fsrs: FSRS()),
      ).buildSchedule(
        lessons: viewModel.lessons,
        sessions: await viewModel.reviewRepository.getFlaggedSessions(),
        intervalsDays: viewModel.reviewIntervalsDays,
      ))
        item.sessionId!: item.intervalDays!,
    };
    // The fit has to actually move the queue. Direction is not guaranteed
    // per review - the optimizer minimizes prediction error, not interval
    // length, so a lesson whose own history reads as well-retained can
    // legitimately stretch - but a fit that reproduces the published
    // schedule unchanged would be a no-op wearing a personalized label.
    var shortened = 0;
    var changed = 0;
    for (final item in viewModel.scheduledReviews) {
      final published = withPublished[item.sessionId];
      if (published == null) continue;
      if (item.intervalDays! != published) changed += 1;
      if (item.intervalDays! < published) shortened += 1;
    }
    expect(
      changed,
      greaterThan(0),
      reason: 'the personalized fit must schedule at least one review '
          'differently from the published curve',
    );
    expect(
      shortened,
      greaterThan(0),
      reason: 'a lapse-rich history must pull at least one review sooner',
    );

    // The rated sessions are the ones the fit read.
    expect(sessionIds, isNotEmpty);
  });

  /// Two lessons whose histories are the exact seeded simulation
  /// `fsrs_optimizer_test.dart` proves ownership on: one lesson's own held-out
  /// tail verifies a better curve, the sibling's does not. The reviewer is
  /// never told the true curve - the recorded grades are all the fit sees.
  ///
  /// The product floor is 48 informative reviews per lesson, so this shape
  /// runs through a lower gate below. That is deliberate: the floor itself is
  /// pinned separately in `fsrs_optimizer_test.dart`, while this test is about
  /// the *wiring* - whatever the optimizer installs must reach every surface.
  Future<({int owned, int fallback})> seedOwnershipHistory() async {
    final truth = List<double>.from(const FSRSParameters().w);
    // FSRS-6's own slot is what separates this learner: a faster decay bends
    // the curve down at every gap while the sibling keeps the published one.
    truth[20] = 0.4;
    final fsrs = FSRS(FSRSParameters(w: truth));

    var state = 5;
    double next() {
      state = (state * 1103515245 + 12345) & 0x7fffffff;
      return state / 0x7fffffff;
    }

    final ids = <int>[];
    for (var lesson = 1; lesson <= 2; lesson++) {
      final lessonId = (await viewModel.lessonRepository.create(
        lesson == 1 ? 'شیمی' : 'ریاضی',
        null,
        null,
      ))
          .lessonId!;
      ids.add(lessonId);
      // The forgetful lesson carries the evidence; the sibling is a typical
      // 60-review history from the published curve, so the aggregate cannot be
      // beaten by the faster curve alone.
      final model = lesson == 1 ? fsrs : const FSRS();
      final reviews = lesson == 1 ? 18 : 60;
      var memory = model.initState();
      var moment = DateTime(2026, 1, 1).add(Duration(days: lesson * 2));
      for (var r = 0; r < reviews; r++) {
        int quality;
        if (r == 0) {
          quality = next() < 0.3 ? 2 : 1;
        } else {
          final gap = 18 + (next() * 43).floor();
          moment = moment.add(Duration(days: gap));
          memory = memory.copyWith(elapsedDays: gap);
          final probability = model.getRetrievability(
            memory,
            memory.elapsedDays,
          );
          quality = next() < probability ? (next() < 0.3 ? 2 : 1) : 0;
        }
        await viewModel.reviewRepository.create(
          lessonId,
          moment,
          moment.add(const Duration(minutes: 25)),
          countsAsReview: true,
          quality: quality,
        );
        memory = model.repeat(memory, FSRSGrade.fromQuality(quality)!).state;
      }
    }
    return (owned: ids[0], fallback: ids[1]);
  }

  /// The exact retention the analytics pass must report for one lesson if it
  /// replays that lesson through [model] - the same contract as
  /// `AnalyticsService._fsrsRetention`, reproduced here from public pieces.
  double replayRetention(
    FSRS model,
    List<ReviewSession> rated,
    DateTime reference,
  ) {
    var state = model.initState();
    DateTime? prevEnd;
    for (final session in rated) {
      final end = DateTime.tryParse(session.endTime);
      final last = prevEnd;
      if (last != null && end != null) {
        state = state.copyWith(
          elapsedDays: fsrsGapDays(previousEnd: last, nextEnd: end),
        );
      }
      state =
          model.repeat(state, FSRSGrade.fromQuality(session.quality)!).state;
      if (end != null) prevEnd = end;
    }
    return model.getRetrievability(
      state,
      fsrsDaysSinceReview(endedAt: prevEnd!, now: reference),
    );
  }

  test('a lesson-owned model drives analytics, risk and the queue together',
      () async {
    // The default activation floor would refuse both 18-review lessons. The
    // lower gate is the same one the optimizer's own ownership tests use; the
    // production floor is pinned separately.
    const plumbingGate = FsrsOptimizer(
      minInformativeEvents: 12,
      minHoldoutEvents: 4,
      minHoldoutLapses: 1,
      minHoldoutRecalls: 2,
      minRelativeImprovement: 0.01,
    );
    viewModel.dispose();
    viewModel = AppViewModel(
      lessonRepository: LessonRepository(appDatabase.db),
      reviewRepository: ReviewRepository(appDatabase.db),
      clock: () => now,
      fsrsOptimizer: plumbingGate,
    );

    final ids = await seedOwnershipHistory();
    final ownedId = ids.owned;
    final plainId = ids.fallback;

    now = DateTime(2028, 10, 1, 12);
    await viewModel.refresh();

    // The premise: this history really did earn a per-lesson curve.
    expect(
      viewModel.fsrsByLesson.keys,
      {ownedId},
      reason: 'the rich lesson must own its curve and the sibling must not',
    );
    final own = viewModel.fsrsByLesson[ownedId]!;
    expect(own.parameters.w, isNot(viewModel.fsrs.parameters.w));

    final ratedByLesson = <int, List<ReviewSession>>{};
    for (final session in viewModel.recentFlaggedSessions) {
      ratedByLesson.putIfAbsent(session.lessonId, () => []).add(session);
    }
    for (final list in ratedByLesson.values) {
      list.sort((a, b) => a.startTime.compareTo(b.startTime));
    }

    double retentionOf(AnalyticsInsights insights, int lessonId) =>
        insights.recommendations
            .firstWhere((rec) => rec.lessonId == lessonId)
            .retentionEstimate;

    // --- Analytics -------------------------------------------------------
    final expectedOwnedRetention = replayRetention(
      own,
      ratedByLesson[ownedId]!,
      now,
    );
    expect(
      retentionOf(viewModel.analyticsInsights!, ownedId),
      closeTo(expectedOwnedRetention, 1e-9),
      reason: 'the statistics card must read the lesson-owned curve',
    );

    // The same pass without the map would have published a different number:
    // this is what the wiring prevents.
    final globalOnlyInsights = viewModel.analyticsService.calculateInsights(
      sessions: viewModel.sessionDigests,
      dailyActivity: viewModel.dailyActivity,
      overallStats: viewModel.overallStats!,
      lessons: viewModel.lessons,
      now: now,
      baseIntervalsDays: viewModel.reviewIntervalsDays,
      fsrs: viewModel.fsrs,
      adaptiveMemory: AdaptiveMemoryService(fsrs: viewModel.fsrs),
      ratedSessions: viewModel.recentFlaggedSessions,
      persona: viewModel.studyPersona,
      dailyGoalMinutes: viewModel.dailyGoalMinutes,
    );
    expect(
      retentionOf(globalOnlyInsights, ownedId),
      isNot(closeTo(expectedOwnedRetention, 1e-4)),
      reason: 'the owned curve must actually differ from the aggregate one',
    );
    // The unowned lesson keeps the aggregate model in both passes.
    final plainWired = viewModel.analyticsInsights!.recommendations
        .where((rec) => rec.lessonId == plainId)
        .toList();
    final plainGlobal = globalOnlyInsights.recommendations
        .where((rec) => rec.lessonId == plainId)
        .toList();
    expect(plainWired.length, plainGlobal.length);
    if (plainWired.isNotEmpty) {
      expect(
        plainWired.single.retentionEstimate,
        plainGlobal.single.retentionEstimate,
      );
    }

    // --- Queue and risk --------------------------------------------------
    final flagged = viewModel.recentFlaggedSessions;
    final fittedPlan = ReviewScheduleService(
      adaptiveMemoryService: AdaptiveMemoryService(
        fsrs: viewModel.fsrs,
        fsrsByLesson: viewModel.fsrsByLesson,
      ),
    ).buildSchedule(
      lessons: viewModel.lessons,
      sessions: flagged,
      intervalsDays: viewModel.reviewIntervalsDays,
    );
    final globalPlan = ReviewScheduleService(
      adaptiveMemoryService: AdaptiveMemoryService(fsrs: viewModel.fsrs),
    ).buildSchedule(
      lessons: viewModel.lessons,
      sessions: flagged,
      intervalsDays: viewModel.reviewIntervalsDays,
    );

    final fittedRisks = SmartRecommender(
      fsrs: viewModel.fsrs,
      fsrsByLesson: viewModel.fsrsByLesson,
    ).forgettingRiskByLesson(
      lessons: viewModel.lessons,
      sessions: viewModel.sessionDigests,
      baseIntervalsDays: viewModel.reviewIntervalsDays,
      ratedSessions: flagged,
      now: now,
    );
    final globalRisks = SmartRecommender(
      fsrs: viewModel.fsrs,
    ).forgettingRiskByLesson(
      lessons: viewModel.lessons,
      sessions: viewModel.sessionDigests,
      baseIntervalsDays: viewModel.reviewIntervalsDays,
      ratedSessions: flagged,
      now: now,
    );
    expect(
      fittedRisks[ownedId],
      isNot(closeTo(globalRisks[ownedId]!, 1e-4)),
      reason: 'the due signal must actually move with the owned model',
    );
    expect(fittedRisks[plainId], closeTo(globalRisks[plainId]!, 1e-9));

    final fittedQueue = riskOrderSchedule(
          schedule: fittedPlan,
          forgettingRiskByLesson: fittedRisks,
          calibrated: true,
          now: now,
        ) ??
        fittedPlan;
    final globalQueue = riskOrderSchedule(
          schedule: globalPlan,
          forgettingRiskByLesson: globalRisks,
          calibrated: true,
          now: now,
        ) ??
        globalPlan;
    expect(
      [for (final item in fittedQueue) item.sessionId],
      isNot([for (final item in globalQueue) item.sessionId]),
      reason: 'the per-lesson map must produce its own queue order',
    );
    expect(
      [for (final item in viewModel.scheduledReviews) item.sessionId],
      [for (final item in fittedQueue) item.sessionId],
      reason: 'the queue must be the per-lesson plan and risk order, not the '
          'aggregate one',
    );
    final actualBySession = {
      for (final item in viewModel.scheduledReviews)
        item.sessionId: item.intervalDays,
    };
    for (final item in fittedQueue) {
      expect(actualBySession[item.sessionId], item.intervalDays);
    }
  });

  test('a standing history is not refitted, a changed grade is', () async {
    final sessionIds = await seedFastForgetter();
    await viewModel.refresh();

    final first = viewModel.memoryCalibration;
    expect(first, isNotNull);

    await viewModel.refreshAggregates();
    expect(
      identical(viewModel.memoryCalibration, first),
      isTrue,
      reason: 'the fit depends only on the graded history, so an unchanged '
          'history must not pay for another search',
    );

    // Re-grading one review changes what the fit reads, so it runs again.
    await viewModel.rateReview(sessionIds.last, 0);
    expect(viewModel.memoryCalibration, isNotNull);
    expect(
      identical(viewModel.memoryCalibration, first),
      isFalse,
      reason: 'a changed grade must invalidate the cached calibration',
    );
  });

  test('the off-thread refit returns exactly the synchronous one', () async {
    await seedFastForgetter();
    final graded = await viewModel.reviewRepository.getFlaggedSessions();

    final sync = const FsrsOptimizer().calibrate(gradedSessions: graded);
    final offThread = await fitMemoryModelOffThread(graded);

    // A real search, not the empty-history shortcut, so the equality below
    // covers the whole fit - the aggregate level is the same fit it always
    // was, and the per-lesson pass rides along in the same isolate.
    expect(sync.personalized, isTrue);
    expect(offThread.global.parameters.w, sync.parameters.w);
    expect(offThread.global.personalized, sync.personalized);
    expect(offThread.global.reason, sync.reason);
    expect(offThread.global.informativeEvents, sync.informativeEvents);
    expect(offThread.global.trainEvents, sync.trainEvents);
    expect(offThread.global.holdoutEvents, sync.holdoutEvents);

    // Every lesson-owned model (if any passed on this history) has to have
    // been through the same verified gates; none is ever the defaults by
    // construction, because a personalized entry is a fitted curve.
    for (final entry in offThread.ownedByLesson.entries) {
      expect(
        entry.value.w,
        isNot(const FSRSParameters().w),
        reason: 'lesson ${entry.key} must run a fitted curve, not defaults',
      );
    }

    // ...and the parameters the app installed came from that path.
    await viewModel.refresh();
    expect(viewModel.memoryCalibration!.parameters.w, sync.parameters.w);
    expect(viewModel.fsrs.parameters.w, sync.parameters.w);
  });

  test('an ungraded history keeps the published parameters', () async {
    final lessonId = (await viewModel.lessonRepository.create(
      'ریاضی',
      null,
      null,
    ))
        .lessonId!;
    for (var i = 0; i < 40; i++) {
      final start = DateTime(2026, 1, 1).add(Duration(days: i * 4));
      await viewModel.reviewRepository.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 20)),
        countsAsReview: true,
      );
    }

    await viewModel.refresh();

    final calibration = viewModel.memoryCalibration;
    expect(calibration, isNotNull);
    expect(calibration!.personalized, isFalse);
    expect(viewModel.fsrs.parameters.w, const FSRSParameters().w);
    expect(viewModel.scheduledReviews, isNotEmpty);
  });

  group('the calibration cache key', () {
    ReviewSession graded(int lessonId, String start, int quality) =>
        ReviewSession(
          lessonId: lessonId,
          startTime: start,
          endTime: start,
          durationSeconds: 1500,
          countsAsReview: true,
          quality: quality,
          createdAt: start,
        );

    /// The key the wiring used to compute: a 32-bit fold over the graded
    /// history. Re-implemented here (test-only) to exhibit the collision it
    /// admits. `Object.hash` is a function of its arguments, so two histories
    /// with the same count and the same fold necessarily get the same value.
    int legacyKey(List<ReviewSession> sessions) {
      var hash = 17;
      var count = 0;
      for (final session in sessions) {
        final quality = session.quality;
        if (quality == null || quality < 0 || quality > 2) continue;
        count += 1;
        hash = 31 * hash + session.lessonId;
        hash = 31 * hash + quality;
        hash = 31 * hash + session.startTime.hashCode;
      }
      return Object.hash(count, hash);
    }

    test('distinct graded histories get distinct keys', () {
      final keys = <String>{};
      var histories = 0;
      final base = DateTime(2026, 1, 1);
      for (var lesson = 1; lesson <= 6; lesson++) {
        for (var quality = 0; quality <= 2; quality++) {
          for (var day = 1; day <= 12; day++) {
            final start = base.add(Duration(days: day)).toIso8601String();
            expect(
              keys.add(
                gradedHistorySignature([graded(lesson, start, quality)]),
              ),
              isTrue,
              reason: 'two distinct histories shared the cache key',
            );
            histories += 1;
          }
        }
      }
      expect(histories, 216);
    });

    test('the order of the graded sessions does not change the key', () {
      final first = [
        graded(1, '2026-01-01T00:00:00.000', 0),
        graded(2, '2026-01-02T00:00:00.000', 1),
      ];
      final reversed = [first[1], first[0]];

      expect(
        gradedHistorySignature(first),
        gradedHistorySignature(reversed),
        reason: 'the fit sorts by time internally, so the key must too',
      );
    });

    test('a collision under the old fold cannot hide a changed history', () {
      // The old fold ends in `startTime.hashCode`, so two DIFFERENT instants
      // whose String hash codes are equal give the same old key for otherwise
      // identical histories (same count, lesson and grade). Search for such a
      // pair in this isolate, then check the exact key still tells them apart:
      // a re-rated history can no longer leave a stale calibration in place.
      final base = DateTime(2026, 1, 1);
      final firstSeen = <int, String>{};
      String? first;
      String? second;
      for (var minute = 0; minute < 600000 && second == null; minute++) {
        final candidate = base.add(Duration(minutes: minute)).toIso8601String();
        final hash = candidate.hashCode;
        final seen = firstSeen[hash];
        if (seen != null && seen != candidate) {
          first = seen;
          second = candidate;
          break;
        }
        firstSeen[hash] = candidate;
      }
      expect(
        first,
        isNotNull,
        reason: 'no String.hashCode collision among 600000 instants',
      );
      expect(second, isNotNull);

      final before = [graded(1, first!, 1)];
      final after = [graded(1, second!, 1)];
      expect(
        legacyKey(before),
        legacyKey(after),
        reason: 'the pair must actually collide under the old fold',
      );
      expect(
        gradedHistorySignature(before),
        isNot(gradedHistorySignature(after)),
        reason: 'the exact key must distinguish two different histories',
      );
    });
  });
}
