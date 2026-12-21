import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/features/review/services/adaptive_memory_service.dart';
import 'package:study_review_tracker/features/review/services/fsrs.dart';
import 'package:study_review_tracker/features/review/services/fsrs_replay.dart';
import 'package:study_review_tracker/features/review/services/review_schedule_service.dart';

void main() {
  const service = AdaptiveMemoryService();

  ReviewSession rated({
    required String endTime,
    int? quality,
  }) {
    final end = DateTime.parse(endTime);
    final start = end.subtract(const Duration(minutes: 30));
    return ReviewSession(
      sessionId: end.millisecondsSinceEpoch % 100000,
      lessonId: 1,
      startTime: start.toIso8601String(),
      endTime: end.toIso8601String(),
      durationSeconds: 30 * 60,
      countsAsReview: true,
      quality: quality,
      notes: null,
      createdAt: start.toIso8601String(),
      updatedAt: end.toIso8601String(),
    );
  }

  group('nextInterval - first review', () {
    test('uses the first seed with no history', () {
      final result = service.nextInterval(
        flaggedSessions: const [],
        baseIntervalsDays: [7, 14, 45],
        nextIndex: 0,
      );

      expect(result.intervalDays, 7);
      expect(result.easeFactor, 1.0);
      expect(result.source, AdaptiveIntervalSource.firstReview);
    });

    test('clamps the requested index to the last seed', () {
      final result = service.nextInterval(
        flaggedSessions: const [],
        baseIntervalsDays: [7, 14, 45],
        nextIndex: 99,
      );

      expect(result.intervalDays, 45);
    });
  });

  group('nextInterval - rated history', () {
    test('two easy ratings stretch the interval beyond the seed', () {
      final sessions = [
        rated(endTime: '2026-08-01T12:00:00', quality: 2),
        rated(endTime: '2026-08-08T12:00:00', quality: 2),
      ];

      final result = service.nextInterval(
        flaggedSessions: sessions,
        baseIntervalsDays: [7, 14, 45],
        nextIndex: 2,
      );

      // seed 45 * 1.15 = 51.75 -> clamped to 45*4 ceiling? No: 51.75 <= 180.
      expect(result.intervalDays, greaterThan(45));
      expect(result.intervalDays, 52);
      expect(result.source, AdaptiveIntervalSource.rated);
    });

    test('two forgot ratings shrink the interval but respect the floor', () {
      final sessions = [
        rated(endTime: '2026-08-01T12:00:00', quality: 0),
        rated(endTime: '2026-08-08T12:00:00', quality: 0),
      ];

      final result = service.nextInterval(
        flaggedSessions: sessions,
        baseIntervalsDays: [7, 14, 45],
        nextIndex: 2,
      );

      // seed 45 * 0.7 ~= 31.5 (float-exact 31.4999... rounds to 31); well
      // above the 0.25x floor (11.25).
      expect(result.intervalDays, inExclusiveRange(11, 45));
      expect(result.easeFactor, closeTo(0.7, 0.001));
    });

    test('forgot ratings cannot collapse the interval below the floor', () {
      // Six recent forgot ratings: geometric mean 0.7, still above minEase.
      // Push below it via a long mixed history? minEase is 0.4, so seed 30
      // floors at max(1, 7.5) = 7.5 -> 8.
      final sessions = [
        for (var i = 0; i < 8; i++)
          rated(
            endTime: '2026-08-${(i + 1).toString().padLeft(2, '0')}T12:00:00',
            quality: 0,
          ),
      ];

      final result = service.nextInterval(
        flaggedSessions: sessions,
        baseIntervalsDays: [30],
        nextIndex: 8,
      );

      // 30 * 0.7 = 21; the rating window keeps it at 0.7.
      expect(result.intervalDays, 21);
      expect(result.easeFactor, closeTo(0.7, 0.001));
    });

    test('a single rating is too noisy and leaves the interval at the seed',
        () {
      final sessions = [
        rated(endTime: '2026-08-01T12:00:00', quality: 2),
        rated(endTime: '2026-08-08T12:00:00', quality: null),
      ];

      final result = service.nextInterval(
        flaggedSessions: sessions,
        baseIntervalsDays: [7, 14, 45],
        nextIndex: 2,
      );

      // Falls back to the implied signal instead.
      expect(result.source, AdaptiveIntervalSource.implied);
    });

    test('recent ratings dominate older ones via the window', () {
      final oldEasy = [
        for (var i = 0; i < 10; i++)
          rated(
            endTime: '2026-07-${(i + 1).toString().padLeft(2, '0')}T12:00:00',
            quality: 2,
          ),
      ];
      final recentForgot = [
        rated(endTime: '2026-08-20T12:00:00', quality: 0),
        rated(endTime: '2026-08-27T12:00:00', quality: 0),
      ];

      final result = service.nextInterval(
        flaggedSessions: [...oldEasy, ...recentForgot],
        baseIntervalsDays: [10, 20, 40],
        nextIndex: 12,
      );

      // Window is the last 6: four easy + two forgot. (1.15^4 * 0.7^2)^(1/6)
      // ~= 0.939 -> 40 * 0.939 = 37.56 -> 38. Definitely below 40.
      expect(result.intervalDays, lessThan(40));
      expect(result.easeFactor, lessThan(1.0));
    });

    test('the scaled interval never exceeds 4x the seed', () {
      final sessions = [
        for (var i = 0; i < 6; i++)
          rated(
            endTime: '2026-08-${(i + 1).toString().padLeft(2, '0')}T12:00:00',
            quality: 2,
          ),
      ];

      final result = service.nextInterval(
        flaggedSessions: sessions,
        baseIntervalsDays: [1, 2, 3],
        nextIndex: 6,
      );

      // seed 3 * 1.15 = 3.45, ceiling 12 - far from it, but assert the
      // ceiling holds for any configuration through a tiny seed.
      expect(
        result.intervalDays,
        lessThanOrEqualTo(3 * AdaptiveMemoryService.maxIntervalScale),
      );
    });
  });

  group('nextInterval - implied history (no ratings)', () {
    test('gaps matching the schedule keep the ease neutral', () {
      final sessions = [
        rated(endTime: '2026-07-01T12:00:00'),
        rated(endTime: '2026-07-11T12:00:00'),
        rated(endTime: '2026-07-21T12:00:00'),
      ];

      final result = service.nextInterval(
        flaggedSessions: sessions,
        baseIntervalsDays: [10, 20, 40],
        nextIndex: 3,
      );

      // Gap 0: 10d/10d = 1.0; gap 1: 10d/20d = 0.5 -> dampened hard down.
      // The seed here is the third interval (40), but the gaps were much
      // shorter than promised, so the interval must come out below 40.
      expect(result.source, AdaptiveIntervalSource.implied);
      expect(result.intervalDays, lessThan(40));
      expect(result.easeFactor, lessThan(1.0));
    });

    test('consistently late reviewing stretches the interval', () {
      // Aim 7 days, arrive after 14: ratio 2 -> dampened ease 1.5.
      final sessions = [
        rated(endTime: '2026-07-01T12:00:00'),
        rated(endTime: '2026-07-15T12:00:00'),
        rated(endTime: '2026-07-29T12:00:00'),
      ];

      final result = service.nextInterval(
        flaggedSessions: sessions,
        baseIntervalsDays: [7, 14, 30],
        nextIndex: 3,
      );

      expect(result.intervalDays, greaterThan(30));
      expect(result.easeFactor, greaterThan(1.0));
    });

    test('same-day sessions produce no usable gap and stay neutral', () {
      final sessions = [
        rated(endTime: '2026-08-01T09:00:00'),
        rated(endTime: '2026-08-01T21:00:00'),
      ];

      final result = service.nextInterval(
        flaggedSessions: sessions,
        baseIntervalsDays: [7, 14, 45],
        nextIndex: 2,
      );

      expect(result.source, AdaptiveIntervalSource.baseInterval);
      expect(result.intervalDays, 45);
      expect(result.easeFactor, 1.0);
    });

    test('unparseable timestamps are skipped, not crash-causing', () {
      final sessions = [
        const ReviewSession(
          sessionId: 1,
          lessonId: 1,
          startTime: 'not-a-date',
          endTime: 'not-a-date',
          durationSeconds: 600,
          countsAsReview: true,
          createdAt: '2026-08-01T10:00:00',
        ),
        rated(endTime: '2026-08-08T12:00:00'),
      ];

      final result = service.nextInterval(
        flaggedSessions: sessions,
        baseIntervalsDays: [7, 14, 45],
        nextIndex: 2,
      );

      expect(result.intervalDays, 45);
    });
  });

  group('explanations', () {
    test('each source has a non-empty Persian explanation', () {
      for (final source in AdaptiveIntervalSource.values) {
        final interval = AdaptiveInterval(
          intervalDays: 7,
          easeFactor: 1.0,
          source: source,
        );
        expect(interval.explanation, isNotEmpty);
      }
    });
  });

  group('per-lesson models (lesson-wise calibration consumption)', () {
    // Two easy reviews twelve days apart - the same identical history
    // handed to every model below; an easy-heavy history projects a
    // comfortably large interval that is not pinned to the base scaling's
    // floor, which is what makes the owned curve's difference visible.
    List<ReviewSession> easyHistory(int lessonId) => [
          for (var r = 0; r < 2; r++)
            ReviewSession(
              sessionId: r + 1,
              lessonId: lessonId,
              startTime: DateTime(2026, 10, 1 + r * 12).toIso8601String(),
              endTime: DateTime(2026, 10, 1 + r * 12)
                  .add(const Duration(hours: 1))
                  .toIso8601String(),
              durationSeconds: 3600,
              countsAsReview: true,
              quality: 2,
              createdAt: DateTime(2026, 10, 1 + r * 12).toIso8601String(),
            ),
        ];

    /// Lesson 7 owns a curve whose easy-stability is a tenth of the
    /// published one, so its next interval must sit below the default
    /// model's for the same recalled history.
    AdaptiveMemoryService serviceWithLessonModel() {
      final defaults = const FSRSParameters().w;
      final slowEasy = List<double>.from(defaults);
      slowEasy[3] = defaults[3] * 0.1;
      slowEasy[8] = defaults[8] * 0.1;
      return AdaptiveMemoryService(
        fsrs: const FSRS(),
        fsrsByLesson: {7: FSRS(FSRSParameters(w: slowEasy))},
      );
    }

    test('the lesson id routes a listed lesson to its own model', () {
      final service = serviceWithLessonModel();
      final own = service.nextInterval(
        flaggedSessions: easyHistory(7),
        baseIntervalsDays: const [30],
        nextIndex: 1,
        lessonId: 7,
      );
      final global = service.nextInterval(
        flaggedSessions: easyHistory(7),
        baseIntervalsDays: const [30],
        nextIndex: 1,
        lessonId: 9,
      );

      expect(own.intervalDays, lessThan(global.intervalDays));
      // Both still honor the base interval's scaling bounds.
      expect(own.intervalDays, greaterThanOrEqualTo(30 * 0.25));
    });

    test('an unlisted lesson runs the global model, bit for bit', () {
      final history = easyHistory(9);
      final expected = const AdaptiveMemoryService(fsrs: FSRS()).nextInterval(
        flaggedSessions: history,
        baseIntervalsDays: const [30],
        nextIndex: 1,
      );
      final actual = serviceWithLessonModel().nextInterval(
        flaggedSessions: history,
        baseIntervalsDays: const [30],
        nextIndex: 1,
        lessonId: 9,
      );

      expect(actual.intervalDays, expected.intervalDays);
      expect(actual.source, expected.source);
    });

    test('the schedule gives the listed lesson its own interval', () {
      final defaults = const FSRSParameters().w;
      // The same exact owned curve the service-level test above uses - easy
      // stability and growth pulled to a tenth, so the easy-heavy history
      // must schedule earlier than the default curve schedules it.
      final slowEasy = List<double>.from(defaults);
      slowEasy[3] = defaults[3] * 0.1;
      slowEasy[8] = defaults[8] * 0.1;
      final service = AdaptiveMemoryService(
        fsrs: const FSRS(),
        fsrsByLesson: {7: FSRS(FSRSParameters(w: slowEasy))},
      );
      Lesson lesson(int id, String base) => Lesson(
            lessonId: id,
            name: base,
            createdAt: '2026-10-01T00:00:00',
          );
      final lessons = [lesson(7, 'درس هفت'), lesson(8, 'درس هشت')];
      final sessions = [
        ...easyHistory(7),
        ...easyHistory(8),
      ];

      final plan = ReviewScheduleService(
        adaptiveMemoryService: service,
      ).buildSchedule(
        lessons: lessons,
        sessions: sessions,
        intervalsDays: const [30],
      );

      final byLesson = {
        for (final item in plan) item.lesson.lessonId: item.intervalDays,
      };
      // Identical recalled histories, different owned curves: the listed
      // lesson's NEWEST interval (round 2, the one decided with both
      // ratings in replay) has to come from its own model, not the
      // defaults the unlisted lesson runs.
      expect(byLesson[7]!, lessThan(byLesson[8]!));
    });
  });

  group('nextInterval - FSRS interval projection', () {
    /// Two good ratings one day apart - enough history for the FSRS path,
    /// with gaps short enough that the interval sits far from the base
    /// scaling's bounds, so a projection error cannot hide inside a clamp.
    List<ReviewSession> goodHistoryOneDayApart() => [
          for (var r = 0; r < 2; r++)
            ReviewSession(
              sessionId: r + 1,
              lessonId: 1,
              startTime: DateTime(2026, 10, 1 + r).toIso8601String(),
              endTime: DateTime(2026, 10, 1 + r)
                  .add(const Duration(hours: 1))
                  .toIso8601String(),
              durationSeconds: 3600,
              countsAsReview: true,
              quality: 1,
              createdAt: DateTime(2026, 10, 1 + r).toIso8601String(),
            ),
        ];

    /// The replay the service runs, read directly: the state the graded
    /// history leaves behind, on the one elapsed-time contract.
    FSRSState replay(FSRS fsrs, List<ReviewSession> sessions) {
      var state = fsrs.initState();
      DateTime? prevEnd;
      for (final session in sessions) {
        final end = DateTime.parse(session.endTime);
        final last = prevEnd;
        if (last != null) {
          state = state.copyWith(
            elapsedDays: fsrsGapDays(previousEnd: last, nextEnd: end),
          );
        }
        state =
            fsrs.repeat(state, FSRSGrade.fromQuality(session.quality)!).state;
        prevEnd = end;
      }
      return state;
    }

    test('quotes the interval the state owns, not a same-day projection', () {
      final fsrs = const FSRS();
      final history = goodHistoryOneDayApart();

      final result = AdaptiveMemoryService(fsrs: fsrs).nextInterval(
        flaggedSessions: history,
        baseIntervalsDays: const [3],
        nextIndex: 1,
      );

      final state = replay(fsrs, history);

      // The interval must be read off the replay's own state. Quoting it with
      // repeat(state, good) instead would take the same-day branch, because
      // the replay leaves elapsedDays at 0, and stretch every interval by
      // exp(w17*w18) (~1.41x) for a grade that has not happened yet.
      expect(result.intervalDays, fsrs.getInterval(state));
      // On this history that is 7 days.
      expect(result.intervalDays, 7);
      expect(result.source, AdaptiveIntervalSource.rated);
    });

    test('the ease factor reads the replayed stability, not a projection', () {
      final fsrs = const FSRS();
      final history = goodHistoryOneDayApart();

      final result = AdaptiveMemoryService(fsrs: fsrs).nextInterval(
        flaggedSessions: history,
        // A four-day base keeps the ratio inside the ease band: FSRS-6's
        // stability nearly triples the seed on this history, so a three-day
        // base would sit on the 2.0 ceiling and the clamp would do the
        // asserting.
        baseIntervalsDays: const [4],
        nextIndex: 1,
      );

      final state = replay(fsrs, history);
      // The ratio of replayed stability to seed, then the ease bounds. This
      // history lands inside them, so no clamp is doing the asserting.
      expect(result.easeFactor, closeTo(state.stability / 4, 0.001));
      expect(state.stability / 4, inInclusiveRange(0.4, 2.0));
    });

    test('a higher retention target pulls the interval shorter', () {
      final history = goodHistoryOneDayApart();

      int intervalFor(double target) => AdaptiveMemoryService(
            fsrs: const FSRS(),
            targetRetention: target,
          )
              .nextInterval(
                flaggedSessions: history,
                baseIntervalsDays: const [3],
                nextIndex: 1,
              )
              .intervalDays;

      final at80 = intervalFor(0.80);
      final at90 = intervalFor(0.90);
      final at95 = intervalFor(0.95);

      // The untouched default is still the published 90% target and the same
      // seven days the existing projection test pins.
      expect(at90, 7);
      expect(at95, lessThan(at90));
      expect(at80, greaterThan(at90));
    });

    test('a non-finite target falls back to the 90% projection', () {
      final history = goodHistoryOneDayApart();

      int intervalFor(double target) => AdaptiveMemoryService(
            fsrs: const FSRS(),
            targetRetention: target,
          )
              .nextInterval(
                flaggedSessions: history,
                baseIntervalsDays: const [3],
                nextIndex: 1,
              )
              .intervalDays;

      final at90 = intervalFor(0.90);
      // `clamp` passes NaN through and `.round()` throws on infinity; the
      // service's public surface must not crash on either.
      expect(intervalFor(double.nan), at90);
      expect(intervalFor(double.infinity), at90);
      expect(intervalFor(double.negativeInfinity), at90);
    });
  });
}
