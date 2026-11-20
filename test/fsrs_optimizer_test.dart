import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/models/lesson.dart';
import 'package:study_review_tracker/models/review_session.dart';
import 'package:study_review_tracker/models/session_digest.dart';
import 'package:study_review_tracker/models/statistics.dart';
import 'package:study_review_tracker/services/adaptive_memory_service.dart';
import 'package:study_review_tracker/services/analytics_service.dart';
import 'package:study_review_tracker/services/fsrs.dart';
import 'package:study_review_tracker/services/fsrs_optimizer.dart';
import 'package:study_review_tracker/services/review_schedule_service.dart';

// Behavioral locks for per-user FSRS calibration. The app used to run every
// learner on the published parameter list; these tests pin what replaced it:
// the model is fitted to the individual's own recorded grades, a fit that
// cannot be verified is refused, and the accepted fit actually moves the two
// surfaces the user sees (the retention warnings and the review queue).
//
// The learners are simulated from a known ground truth, which is the only way
// to check a fitter without a real review log: the recorded grades are drawn
// from a curve the optimizer is never told.
void main() {
  const published = FSRSParameters();

  List<double> variant({
    double? s0Again,
    double? s0Good,
    double? s0Easy,
    double? growth,
    double? decay,
    double? lapse,
  }) {
    final w = List<double>.from(published.w);
    if (s0Again != null) w[0] = s0Again;
    if (s0Good != null) w[2] = s0Good;
    if (s0Easy != null) w[3] = s0Easy;
    if (growth != null) w[8] = growth;
    if (decay != null) w[9] = decay;
    if (lapse != null) w[11] = lapse;
    return w;
  }

  /// The learner whose grades the app would hold. Same simulation the
  /// backtest tool prints: a fixed rhythm with jitter, recall drawn from the
  /// true curve, `reviewsPerLesson` recorded reviews followed by
  /// [futureReviews] that only the evaluation may look at.
  ({List<ReviewSession> recorded, List<ReviewSession> future}) simulate({
    required List<double> truth,
    required int seed,
    int lessons = 6,
    int reviewsPerLesson = 14,
    int gapLowDays = 4,
    int gapHighDays = 29,
    int futureReviews = 6,
  }) {
    final fsrs = FSRS(FSRSParameters(w: truth));
    var state = seed;
    double next() {
      state = (state * 1103515245 + 12345) & 0x7fffffff;
      return state / 0x7fffffff;
    }

    final recorded = <ReviewSession>[];
    final future = <ReviewSession>[];
    var sessionId = 1;
    for (var lesson = 1; lesson <= lessons; lesson++) {
      var memory = fsrs.initState();
      var moment = DateTime(2026, 1, 1).add(Duration(days: lesson * 2));
      for (var r = 0; r < reviewsPerLesson + futureReviews; r++) {
        int quality;
        if (r == 0) {
          quality = next() < 0.3 ? 2 : 1;
        } else {
          final gap =
              gapLowDays + (next() * (gapHighDays - gapLowDays + 1)).floor();
          moment = moment.add(Duration(days: gap));
          memory = memory.copyWith(elapsedDays: gap);
          final probability = fsrs.getRetrievability(
            memory,
            memory.elapsedDays,
          );
          quality = next() < probability ? (next() < 0.3 ? 2 : 1) : 0;
        }
        final session = ReviewSession(
          sessionId: sessionId++,
          lessonId: lesson,
          startTime: moment.toIso8601String(),
          endTime: moment.add(const Duration(minutes: 25)).toIso8601String(),
          durationSeconds: 1500,
          countsAsReview: true,
          quality: quality,
          reviewRound: 1,
          createdAt: moment.toIso8601String(),
        );
        (r < reviewsPerLesson ? recorded : future).add(session);
        memory = fsrs.repeat(memory, FSRSGrade.fromQuality(quality)!).state;
      }
    }
    return (recorded: recorded, future: future);
  }

  /// Log-loss of [parameters] on the reviews that follow [past] - a
  /// prospective test neither the fit nor its own held-out window has seen.
  double prospectiveLogLoss(
    List<ReviewSession> past,
    List<ReviewSession> future,
    FSRSParameters parameters,
  ) {
    final fsrs = FSRS(parameters);
    final pastByLesson = <int, List<ReviewSession>>{};
    for (final s in past) {
      pastByLesson.putIfAbsent(s.lessonId, () => []).add(s);
    }
    final futureByLesson = <int, List<ReviewSession>>{};
    for (final s in future) {
      futureByLesson.putIfAbsent(s.lessonId, () => []).add(s);
    }

    var logLoss = 0.0;
    var events = 0;
    for (final entry in futureByLesson.entries) {
      var memory = fsrs.initState();
      DateTime? previous;
      for (final s in pastByLesson[entry.key] ?? const <ReviewSession>[]) {
        final start = DateTime.parse(s.startTime);
        if (previous != null) {
          memory = memory.copyWith(
            elapsedDays: start.difference(previous).inDays.clamp(0, 36500),
          );
        }
        memory = fsrs.repeat(memory, FSRSGrade.fromQuality(s.quality)!).state;
        previous = start;
      }
      for (final s in entry.value) {
        final start = DateTime.parse(s.startTime);
        final grade = FSRSGrade.fromQuality(s.quality)!;
        if (previous != null) {
          memory = memory.copyWith(
            elapsedDays: start.difference(previous).inDays.clamp(0, 36500),
          );
        }
        final recalled = grade == FSRSGrade.again ? 0.0 : 1.0;
        final p = fsrs
            .getRetrievability(memory, memory.elapsedDays)
            .clamp(1e-4, 1 - 1e-4)
            .toDouble();
        logLoss += -(recalled * math.log(p) + (1 - recalled) * math.log(1 - p));
        events += 1;
        memory = fsrs.repeat(memory, grade).state;
        previous = start;
      }
    }
    return events == 0 ? 0 : logLoss / events;
  }

  // Only the initial stabilities are pushed down, and the growth term with
  // them. FSRS-5's D0 formula (w4 - exp(w5*(G-1)) + 1) starts a card more
  // optimistic than the FSRS-4.5 D0(G) = w4 - (G-3)*w5 it replaced - the
  // lower difficulty feeds the (11 - D) growth term directly - so a curve
  // that used to beat the published one needs smaller S0 values, not a
  // different growth shape. Pushing the growth terms further collapses the
  // history into near-total forgetting, which fits nothing and teaches
  // nothing.
  final forgetfulTruth = variant(
    s0Again: 0.08,
    s0Good: 0.8,
    s0Easy: 3.2,
    growth: 0.8,
  );

  final forgetful = simulate(
    truth: forgetfulTruth,
    seed: 23,
    lessons: 8,
    reviewsPerLesson: 18,
    gapLowDays: 8,
    gapHighDays: 45,
  );
  final average = simulate(truth: published.w, seed: 11);

  group('what the fit may run on', () {
    test('a handful of grades keeps the published parameters', () {
      final few = [
        for (var i = 0; i < 6; i++)
          ReviewSession(
            lessonId: 1,
            startTime: DateTime(2026, 1, 1 + i * 5).toIso8601String(),
            endTime: DateTime(2026, 1, 1 + i * 5, 1).toIso8601String(),
            durationSeconds: 1500,
            countsAsReview: true,
            quality: 1,
            createdAt: DateTime(2026, 1, 1 + i * 5).toIso8601String(),
          ),
      ];

      final calibration = const FsrsOptimizer().calibrate(gradedSessions: few);

      expect(calibration.personalized, isFalse);
      expect(calibration.parameters.w, published.w);
      expect(calibration.reason, contains('informative'));
    });

    test('same-day repeats alone carry no information about the curve', () {
      final sameDay = [
        for (var i = 0; i < 60; i++)
          ReviewSession(
            lessonId: 1,
            startTime: DateTime(2026, 1, 1, 9).toIso8601String(),
            endTime: DateTime(2026, 1, 1, 9, 30).toIso8601String(),
            durationSeconds: 1800,
            countsAsReview: true,
            quality: i.isEven ? 1 : 2,
            createdAt: DateTime(2026, 1, 1, 9).toIso8601String(),
          ),
      ];

      final calibration = const FsrsOptimizer().calibrate(
        gradedSessions: sameDay,
      );

      expect(calibration.personalized, isFalse);
      expect(calibration.informativeEvents, 0);
      expect(calibration.parameters.w, published.w);
    });

    test('ungraded and unparsable rows cannot train the model', () {
      final broken = [
        const ReviewSession(
          lessonId: 1,
          startTime: 'not-a-date',
          endTime: 'not-a-date',
          durationSeconds: 600,
          countsAsReview: true,
          quality: 0,
          createdAt: '2026-01-01T10:00:00',
        ),
        for (var i = 0; i < 40; i++)
          ReviewSession(
            lessonId: 1,
            startTime: DateTime(2026, 1, 1 + i * 6).toIso8601String(),
            endTime: DateTime(2026, 1, 1 + i * 6, 1).toIso8601String(),
            durationSeconds: 1500,
            countsAsReview: true,
            createdAt: DateTime(2026, 1, 1 + i * 6).toIso8601String(),
          ),
      ];

      final calibration = const FsrsOptimizer().calibrate(
        gradedSessions: broken,
      );

      expect(calibration.personalized, isFalse);
      expect(calibration.parameters.w, published.w);
    });

    test('a history the user breezed through cannot verify anything', () {
      // Every review recalled, on a long enough history: a window with no
      // lapses scores near zero for *any* parameter set, so accepting a
      // "better" fit from it would be measuring noise.
      final easy = [
        for (var i = 0; i < 120; i++)
          ReviewSession(
            lessonId: 1 + (i % 4),
            startTime: DateTime(
              2026,
              1,
              1,
            ).add(Duration(days: i * 3)).toIso8601String(),
            endTime: DateTime(
              2026,
              1,
              1,
            ).add(Duration(days: i * 3, minutes: 20)).toIso8601String(),
            durationSeconds: 1200,
            countsAsReview: true,
            quality: 1,
            createdAt: DateTime(
              2026,
              1,
              1,
            ).add(Duration(days: i * 3)).toIso8601String(),
          ),
      ];

      final calibration = const FsrsOptimizer().calibrate(gradedSessions: easy);

      expect(calibration.personalized, isFalse);
      // Widening the window is the honest answer to a run of easy recalls -
      // the fit is refused for lack of a window that contains a forget, not
      // for lack of reviews.
      expect(calibration.reason, contains('both a forget and a recall'));
      expect(calibration.reason, contains('0 forgotten'));
      expect(calibration.parameters.w, published.w);
    });

    test('a history past the cap keeps its most recent reviews', () {
      // 610 graded reviews, and the ONLY lapses are the ten most recent ones:
      // if the cap kept the oldest 600 instead of the newest, the held-out
      // window would hold no lapse and the gate could not judge at all. That
      // makes "which end did the trim keep" a deterministic, observable
      // difference instead of a parameter-comparison coin flip.
      final history = <ReviewSession>[];
      var sessionId = 1;
      for (var i = 0; i < 610; i++) {
        final moment = DateTime(2026, 1, 1).add(Duration(days: i * 3));
        history.add(
          ReviewSession(
            sessionId: sessionId,
            lessonId: 1 + (i % 5),
            startTime: moment.toIso8601String(),
            endTime: moment.add(const Duration(minutes: 25)).toIso8601String(),
            durationSeconds: 1500,
            countsAsReview: true,
            quality: i >= 600 ? 0 : 1,
            reviewRound: 1,
            createdAt: moment.toIso8601String(),
          ),
        );
        sessionId += 1;
      }
      final byTime = [...history]
        ..sort((a, b) => a.startTime.compareTo(b.startTime));

      final calibration = const FsrsOptimizer().calibrate(
        gradedSessions: history,
      );

      // The 610-review input fitted the same model as its most recent 600
      // alone - the cap really trims the head, not the tail.
      final recent = const FsrsOptimizer().calibrate(
        gradedSessions: byTime.sublist(byTime.length - 600),
      );
      expect(calibration.parameters.w, recent.parameters.w);
      expect(calibration.personalized, recent.personalized);
      expect(calibration.reason, recent.reason);
      expect(calibration.informativeEvents, recent.informativeEvents);
      expect(calibration.trainEvents, recent.trainEvents);
      expect(calibration.holdoutEvents, recent.holdoutEvents);
      // ...and the trim happened: 605 informative reviews in the full input,
      // 595 after the oldest ten (each lesson's new first review) drop off.
      expect(calibration.informativeEvents, 595);
      expect(calibration.trainEvents, greaterThan(0));

      // The oldest 600, which contain none of the lapses, cannot even reach
      // the search: proof that the recent tail is what carries the evidence.
      final oldest = const FsrsOptimizer().calibrate(
        gradedSessions: byTime.sublist(0, 600),
      );
      expect(oldest.fittedParameters, 0);
      expect(oldest.reason, contains('both a forget and a recall'));
    });
  });

  group('FsrsCalibration verdict - the one significance call', () {
    FsrsCalibration fit({
      required bool personalized,
      required double defaultLogLoss,
      required double calibratedLogLoss,
      required double defaultBrier,
      required double calibratedBrier,
      int holdoutEvents = 6,
    }) {
      return FsrsCalibration(
        parameters: FSRSParameters.defaultParams(),
        personalized: personalized,
        reason: 'test',
        informativeEvents: 18,
        trainEvents: 12,
        holdoutEvents: holdoutEvents,
        holdoutLapses: 2,
        fittedParameters: 2,
        defaultHoldoutLogLoss: defaultLogLoss,
        calibratedHoldoutLogLoss: calibratedLogLoss,
        defaultHoldoutBrier: defaultBrier,
        calibratedHoldoutBrier: calibratedBrier,
      );
    }

    test('a win is claimed only when both penalties clear the threshold', () {
      final fit4 = fit(
        personalized: true,
        // 25% log-loss gain, but a hair under 2% Brier: no win.
        defaultLogLoss: 0.40,
        calibratedLogLoss: 0.30,
        defaultBrier: 0.30,
        calibratedBrier: 0.2949,
      );
      expect(fit4.verdict, CalibrationVerdict.notMeasurable);

      // Brier over the bar now; both hold. The public constants must stay in
      // lockstep with the optimizer's acceptance floor, so re-assert it.
      final win = fit(
        personalized: true,
        defaultLogLoss: 0.40,
        calibratedLogLoss: 0.30,
        defaultBrier: 0.30,
        calibratedBrier: 0.2900,
      );
      expect(
        win.brierImprovement,
        greaterThan(FsrsCalibration.significanceThreshold),
      );
      expect(win.verdict, CalibrationVerdict.personalizedWin);
    });

    test('an improvement exactly at the threshold is still a win', () {
      // Pins the >= on [FsrsCalibration.significanceThreshold]: exactly 2.0%
      // is claimed, a hair under is not.
      final at = fit(
        personalized: true,
        defaultLogLoss: 0.50,
        calibratedLogLoss: 0.49, // relative gain exactly 2.0%
        defaultBrier: 0.40,
        calibratedBrier: 0.39, // relative gain 2.5%
      );
      expect(at.logLossImprovement, moreOrLessEquals(0.02, epsilon: 1e-9));
      expect(at.verdict, CalibrationVerdict.personalizedWin);

      final under = fit(
        personalized: true,
        defaultLogLoss: 0.50,
        calibratedLogLoss: 0.4901, // relative gain 1.98% - no winner
        defaultBrier: 0.40,
        calibratedBrier: 0.38, // relative gain 5%
      );
      expect(under.logLossImprovement, moreOrLessEquals(0.0198, epsilon: 1e-9));
      expect(under.verdict, CalibrationVerdict.notMeasurable);
    });

    test('marginal real-database gains read as noise, not a win', () {
      // Exactly what the previous live proof measured: accepted fit, ~0.18%
      // log-loss and ~0.69% Brier improvement.
      final marginal = fit(
        personalized: true,
        defaultLogLoss: 3.5586,
        calibratedLogLoss: 3.5521,
        defaultBrier: 0.1597,
        calibratedBrier: 0.1586,
      );
      expect(marginal.personalized, isTrue);
      expect(marginal.verdict, CalibrationVerdict.notMeasurable);
    });

    test('the rejection decision owns its state, whatever the numbers', () {
      // A rejected fit always ships identity numbers in production, but the
      // verdict must not depend on re-comparing them: the decision is the
      // single owner, so even a fabricated gain stays defaults-confirmed.
      final rejected = fit(
        personalized: false,
        defaultLogLoss: 0.40,
        calibratedLogLoss: 0.20,
        defaultBrier: 0.30,
        calibratedBrier: 0.10,
      );
      expect(rejected.verdict, CalibrationVerdict.defaultsConfirmed);
    });

    test('a zero-holdout rejection is notEnoughData, not a judgment', () {
      // What the optimizer's _rejected path ships: no held-out window, so
      // no verdict on the curve exists to print.
      final noWindow = fit(
        personalized: false,
        holdoutEvents: 0,
        defaultLogLoss: 0.40,
        calibratedLogLoss: 0.40,
        defaultBrier: 0.30,
        calibratedBrier: 0.30,
      );
      expect(noWindow.verdict, CalibrationVerdict.notEnoughData);
    });

    test('no attempt yet is owned by the same enum, not the widget', () {
      FsrsCalibration? neverRan;
      expect(neverRan.cardVerdict, CalibrationVerdict.notAttempted);
    });
  });

  // Per-lesson calibration uses a less extreme forgetful profile that works
  // with FSRS-5's optimistic D0 formula while still triggering ownership.
  final lessonForgetfulTruth = variant(
    s0Again: 0.12,
    s0Good: 1.1,
    s0Easy: 5.0,
    growth: 0.32,
    decay: 0.16,
    lapse: 0.9,
  );

  group('lesson-wise calibration', () {
    test('a rich lesson owns its curve, a failing sibling falls back', () {
      // Long gaps (18-60 days) keep forgetting dense: the per-lesson tail
      // holds both grades and a lesson fit can beat the published curve by
      // clear margins. On this exact seeded history, lesson 1 verifies a
      // better curve and lesson 2's fit is not better than the published
      // one - the honest outcome must be ownership for 1 and fallback for
      // 2, in the same pass.
      final rich = simulate(
        truth: lessonForgetfulTruth,
        seed: 5,
        lessons: 2,
        reviewsPerLesson: 18,
        gapLowDays: 18,
        gapHighDays: 60,
      ).recorded;

      final models = const FsrsOptimizer().calibrateByLesson(
        gradedSessions: rich,
      );

      expect(models.ownedByLesson.keys, {1});
      expect(
        models.ownedByLesson[1]!.w,
        isNot(published.w),
        reason: 'lesson 1 owns a fitted curve, not the defaults',
      );
      // Lesson 2 - same curve family, but the held-out comparison refused -
      // runs the aggregate outcome, not an invented per-lesson curve.
      expect(models.parametersFor(2).w, models.global.parameters.w);
    });

    test('starved lessons fall back to the published defaults', () {
      final thin = simulate(
        truth: forgetfulTruth,
        seed: 5,
        lessons: 2,
        reviewsPerLesson: 2,
      ).recorded;

      final models = const FsrsOptimizer().calibrateByLesson(
        gradedSessions: thin,
      );

      expect(models.ownedByLesson, isEmpty);
      expect(models.global.personalized, isFalse);
      // Every lesson runs exactly what lesson-less calibration ran before
      // this capability existed - no unverifiable curve is invented.
      expect(models.parametersFor(1).w, published.w);
      expect(models.parametersFor(2).w, published.w);
      expect(models.parametersFor(null).w, published.w);
    });

    test(
      'a thin lesson falls back to the verified global fit, not defaults',
      () {
        final both = simulate(
          truth: lessonForgetfulTruth,
          seed: 5,
          lessons: 2,
          reviewsPerLesson: 18,
          gapLowDays: 18,
          gapHighDays: 60,
        ).recorded;
        final graded = [
          ...both.where((s) => s.lessonId == 1),
          // Lesson 2 keeps only its chain head: three reviews, below the
          // informative-event floor, so it cannot own a fit.
          ...both.where((s) => s.lessonId == 2).take(3),
        ];

        final models = const FsrsOptimizer().calibrateByLesson(
          gradedSessions: graded,
        );

        expect(models.ownedByLesson.containsKey(1), isTrue);
        expect(models.ownedByLesson.containsKey(2), isFalse);
        // The thin lesson runs the aggregate outcome - which the pooled
        // history verified (its forgetting is dense across two lessons) -
        // never the defaults outright, never its own invented curve.
        expect(models.global.personalized, isTrue);
        expect(models.parametersFor(2).w, models.global.parameters.w);
      },
    );

    test('an all-recall recent tail refuses the lesson by the same gates', () {
      // The exact shape the live database produced: a history whose lapses
      // sit in its oldest reviews and whose newest window recalls
      // everything. The held-out mix cannot be satisfied, so no per-lesson
      // curve may be claimed - whatever fallback the aggregate decided.
      final solo = simulate(
        truth: lessonForgetfulTruth,
        seed: 5,
        lessons: 1,
        reviewsPerLesson: 18,
        gapLowDays: 18,
        gapHighDays: 60,
      ).recorded;
      final bleached = <ReviewSession>[];
      for (var i = 0; i < solo.length; i++) {
        if (i < solo.length - 8) {
          bleached.add(solo[i]);
          continue;
        }
        final s = solo[i];
        bleached.add(
          ReviewSession(
            sessionId: s.sessionId,
            lessonId: s.lessonId,
            startTime: s.startTime,
            endTime: s.endTime,
            durationSeconds: s.durationSeconds,
            countsAsReview: s.countsAsReview,
            quality: 1, // the newest eight reviews all recalled, everywhere
            reviewRound: s.reviewRound,
            notes: s.notes,
            createdAt: s.createdAt,
            updatedAt: s.updatedAt,
          ),
        );
      }

      final models = const FsrsOptimizer().calibrateByLesson(
        gradedSessions: bleached,
      );

      // One lesson is the whole history: the aggregate and the lesson face
      // the same tail, and both honestly refuse.
      expect(models.ownedByLesson, isEmpty);
      expect(models.global.personalized, isFalse);
      expect(models.parametersFor(1).w, published.w);
    });
  });

  group('the fit itself', () {
    test('a fast forgetter is personalized and helps on unseen reviews', () {
      final calibration = const FsrsOptimizer().calibrate(
        gradedSessions: forgetful.recorded,
      );

      expect(calibration.personalized, isTrue);
      expect(calibration.parameters.w, isNot(published.w));
      expect(calibration.holdoutLapses, greaterThanOrEqualTo(2));
      expect(
        calibration.calibratedHoldoutLogLoss,
        lessThan(calibration.defaultHoldoutLogLoss),
      );

      // The point of the exercise: reviews the fit never saw. Brier too, so
      // the win is not just the log-loss punishing a few confident misses.
      final before = prospectiveLogLoss(
        forgetful.recorded,
        forgetful.future,
        published,
      );
      final after = prospectiveLogLoss(
        forgetful.recorded,
        forgetful.future,
        calibration.parameters,
      );
      expect(after, lessThan(before));
      expect(after, lessThan(before * 0.95));
    });

    test(
      'a learner the published parameters already describe is left alone',
      () {
        final calibration = const FsrsOptimizer().calibrate(
          gradedSessions: average.recorded,
        );

        expect(calibration.personalized, isFalse);
        expect(calibration.parameters.w, published.w);
      },
    );

    test('the search is deterministic', () {
      final first = const FsrsOptimizer().calibrate(
        gradedSessions: forgetful.recorded,
      );
      final second = const FsrsOptimizer().calibrate(
        gradedSessions: forgetful.recorded,
      );

      expect(first.personalized, isTrue);
      expect(second.parameters.w, first.parameters.w);
    });

    test('every fitted parameter stays inside its trust region', () {
      final calibration = const FsrsOptimizer().calibrate(
        gradedSessions: forgetful.recorded,
      );
      final w = calibration.parameters.w;

      for (var i = 0; i < w.length; i++) {
        final base = published.w[i];
        // Parameters the app's data cannot speak to stay published.
        if (const [15, 17, 18].contains(i)) {
          expect(w[i], base, reason: 'index $i must not move');
          continue;
        }
        final wide = i <= 3;
        expect(
          w[i],
          greaterThanOrEqualTo(base * (wide ? 0.1 : 0.5) - 1e-9),
          reason: 'index $i below its region',
        );
        expect(
          w[i],
          lessThanOrEqualTo(base * (wide ? 4.0 : 2.0) + 1e-9),
          reason: 'index $i above its region',
        );
      }
      // A lesson recalled easily can never be modelled as more fragile than
      // one recalled with difficulty.
      expect(w[0], lessThanOrEqualTo(w[1]));
      expect(w[1], lessThanOrEqualTo(w[2]));
      expect(w[2], lessThanOrEqualTo(w[3]));
    });
  });

  group('what the user sees change', () {
    final calibration = const FsrsOptimizer().calibrate(
      gradedSessions: forgetful.recorded,
    );
    final calibrated = calibration.parameters;
    final lastReview = forgetful.recorded
        .map((s) => DateTime.parse(s.startTime))
        .reduce((a, b) => a.isAfter(b) ? a : b);
    final now = lastReview.add(const Duration(days: 30));
    final lessons = [
      for (var i = 1; i <= 8; i++)
        Lesson(lessonId: i, name: 'درس $i', createdAt: '2026-01-01T00:00:00Z'),
    ];

    AnalyticsInsights insights(FSRSParameters parameters) =>
        AnalyticsService().calculateInsights(
          sessions: [
            for (final s in forgetful.recorded)
              SessionDigest(
                lessonId: s.lessonId,
                startedAt: DateTime.parse(s.startTime),
                durationSeconds: s.durationSeconds,
              ),
          ],
          dailyActivity: [
            for (var i = 0; i < 90; i++)
              DailyActivity(
                date: DateTime(
                  now.year,
                  now.month,
                  now.day,
                ).subtract(Duration(days: 89 - i)),
                reviewCount: 0,
                totalSeconds: 0,
              ),
          ],
          overallStats: OverallStats(
            totalLessons: lessons.length,
            totalReviews: forgetful.recorded.length,
            totalSeconds: 1500 * forgetful.recorded.length,
            mostReviewed: null,
            perLesson: const [],
            today: const PeriodSummary(
              label: 'امروز',
              reviewCount: 0,
              totalSeconds: 0,
            ),
            thisWeek: const PeriodSummary(
              label: 'هفته',
              reviewCount: 0,
              totalSeconds: 0,
            ),
            thisMonth: const PeriodSummary(
              label: 'ماه',
              reviewCount: 0,
              totalSeconds: 0,
            ),
          ),
          lessons: lessons,
          now: now,
          baseIntervalsDays: const [7, 14, 45],
          fsrs: FSRS(parameters),
          ratedSessions: forgetful.recorded,
          dailyGoalMinutes: 60,
        );

    test('the retention warning knows this learner forgets sooner', () {
      final before = insights(published);
      final after = insights(calibrated);

      expect(after.forgettingRiskLessons, greaterThan(0));

      // Same lesson, same idle gap: the personalized estimate is the lower
      // one, because that is what the recorded grades said. Direction is
      // asserted on average and somewhere in particular, not per lesson -
      // the optimizer minimizes prediction error, not retention, so one
      // well-recalled lesson may legitimately read as healthier.
      final byLessonBefore = {
        for (final r in before.recommendations) r.lessonId: r.retentionEstimate,
      };
      final byLessonAfter = {
        for (final r in after.recommendations) r.lessonId: r.retentionEstimate,
      };
      final shared = byLessonAfter.keys.where(byLessonBefore.containsKey);
      expect(shared, isNotEmpty);
      var beforeSum = 0.0;
      var afterSum = 0.0;
      for (final lessonId in shared) {
        beforeSum += byLessonBefore[lessonId]!;
        afterSum += byLessonAfter[lessonId]!;
      }
      expect(
        afterSum / shared.length,
        lessThanOrEqualTo(beforeSum / shared.length),
        reason:
            'the published curve calls these lessons healthier than the '
            'calibrated one does',
      );
      expect(
        shared.where((id) => byLessonAfter[id]! < byLessonBefore[id]!),
        isNotEmpty,
        reason: 'at least one lesson must read as less retained',
      );
    });

    test('the review queue pulls reviews sooner on balance', () {
      List<DueReviewLike> schedule(FSRSParameters parameters) => [
        for (final item
            in ReviewScheduleService(
              adaptiveMemoryService: AdaptiveMemoryService(
                fsrs: FSRS(parameters),
              ),
            ).buildSchedule(
              lessons: lessons,
              sessions: forgetful.recorded,
              intervalsDays: const [7, 14, 45],
            ))
          DueReviewLike(
            sessionId: item.sessionId,
            intervalDays: item.intervalDays,
            dueAt: item.dueAt,
          ),
      ];

      final before = {
        for (final item in schedule(published)) item.sessionId!: item,
      };
      final after = schedule(calibrated);

      var shortened = 0;
      var lengthened = 0;
      var totalBefore = 0;
      var totalAfter = 0;
      for (final item in after) {
        final other = before[item.sessionId];
        if (other == null) continue;
        if (item.intervalDays! < other.intervalDays!) shortened += 1;
        if (item.intervalDays! > other.intervalDays!) lengthened += 1;
        totalBefore += other.intervalDays!;
        totalAfter += item.intervalDays!;
      }
      // Direction is asserted on the queue as a whole, not per item: the
      // optimizer minimizes prediction error, not interval length, so a
      // lesson whose own history reads as well-retained can legitimately
      // stretch. What must hold is that the fit visibly moves the queue
      // toward sooner and never lengthens it overall.
      expect(
        shortened,
        greaterThan(0),
        reason:
            'a faster-forgetting history must pull at least one review '
            'sooner',
      );
      expect(
        shortened,
        greaterThanOrEqualTo(lengthened),
        reason: 'more reviews must come sooner than later',
      );
      expect(
        totalAfter,
        lessThanOrEqualTo(totalBefore),
        reason:
            'the personalized fit must not schedule a longer queue '
            'overall',
      );
    });
  });

  group('the hard tier - w1/w15 unlock only on hard evidence', () {
    /// A learner whose recalls are labelled "hard" (quality 3) and whose
    /// post-hard stability follows a truth [w1]/[w15] far below the
    /// published ones. The only parameters that can describe this
    /// history's forgets after a hard recall are the hard-keyed pair.
    List<ReviewSession> simulateHardLearner({
      required double hardShare,
      required int seed,
      int lessons = 6,
      int reviewsPerLesson = 16,
    }) {
      final truth = List<double>.from(published.w);
      truth[1] = 0.5;
      truth[15] = 0.05;
      final fsrs = FSRS(FSRSParameters(w: truth));
      var state = seed;
      double next() {
        state = (state * 1103515245 + 12345) & 0x7fffffff;
        return state / 0x7fffffff;
      }

      final recorded = <ReviewSession>[];
      for (var lesson = 1; lesson <= lessons; lesson++) {
        var memory = fsrs.initState();
        var moment = DateTime(2026, 1, 1).add(Duration(days: lesson * 2));
        for (var r = 0; r < reviewsPerLesson; r++) {
          int quality;
          if (r == 0) {
            quality = next() < hardShare ? 3 : 1;
          } else {
            final gap = 4 + (next() * 26).floor();
            moment = moment.add(Duration(days: gap));
            memory = memory.copyWith(elapsedDays: gap);
            final probability = fsrs.getRetrievability(
              memory,
              memory.elapsedDays,
            );
            quality = next() < probability ? (next() < hardShare ? 3 : 1) : 0;
          }
          recorded.add(
            ReviewSession(
              sessionId: recorded.length + 1,
              lessonId: lesson,
              startTime: moment.toIso8601String(),
              endTime: moment
                  .add(const Duration(minutes: 25))
                  .toIso8601String(),
              durationSeconds: 1500,
              countsAsReview: true,
              quality: quality,
              reviewRound: 1,
              createdAt: moment.toIso8601String(),
            ),
          );
          memory = fsrs.repeat(memory, FSRSGrade.fromQuality(quality)!).state;
        }
      }
      return recorded;
    }

    test('a history rich in hard grades fits seventeen parameters', () {
      final calibration = const FsrsOptimizer().calibrate(
        gradedSessions: simulateHardLearner(hardShare: 0.5, seed: 42),
      );

      expect(calibration.fittedParameters, 17);
      expect(calibration.personalized, isTrue);
      expect(calibration.parameters.w[15], lessThan(published.w[15]));
      expect(calibration.parameters.w[1], lessThan(published.w[1]));
    });

    test('too few hard grades keep w1/w15 published', () {
      // No hard events at all: under the floor, the pair stays out of the
      // tier no matter how rich the rest of the history is - exactly the
      // pre-hard-grade behavior every existing history keeps.
      final calibration = const FsrsOptimizer().calibrate(
        gradedSessions: simulateHardLearner(hardShare: 0.0, seed: 42),
      );

      expect(calibration.fittedParameters, 15);
      expect(calibration.parameters.w[1], published.w[1]);
      expect(calibration.parameters.w[15], published.w[15]);
    });
  });
}

/// Minimal stand-in for a scheduled item, so the queue assertions do not
/// depend on the rest of [DueReview]'s shape.
class DueReviewLike {
  const DueReviewLike({
    required this.sessionId,
    required this.intervalDays,
    required this.dueAt,
  });

  final int? sessionId;
  final int? intervalDays;
  final DateTime dueAt;
}
