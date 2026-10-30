import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/models/backtest_result.dart';
import 'package:study_review_tracker/models/review_session.dart';
import 'package:study_review_tracker/services/fsrs.dart';
import 'package:study_review_tracker/services/fsrs_backtest_service.dart';

void main() {
  group('FsrsBacktestService', () {
    const service = FsrsBacktestService();
    final defaultParams = FSRSParameters.defaultParams();

    test('empty result when no sessions', () {
      final result = service.runBacktest(
        sessions: [],
        defaultParams: defaultParams,
        calibratedParams: defaultParams,
      );

      expect(result.totalReviews, 0);
      expect(result.defaultAccuracy, 0.0);
      expect(result.calibratedAccuracy, 0.0);
    });

    test('empty result when no graded sessions in window', () {
      final now = DateTime(2026, 10, 11);
      final oldDay = now.subtract(const Duration(days: 60));
      final sessions = <ReviewSession>[
        ReviewSession(
          sessionId: 1,
          lessonId: 1,
          startTime: oldDay.toIso8601String(),
          endTime: oldDay.toIso8601String(),
          durationSeconds: 600,
          quality: 1,
          createdAt: oldDay.toIso8601String(),
        ),
        ReviewSession(
          sessionId: 2,
          lessonId: 1,
          startTime: now.toIso8601String(),
          endTime: now.toIso8601String(),
          durationSeconds: 600,
          quality: 1,
          createdAt: now.toIso8601String(),
        ),
      ];

      final result = service.runBacktest(
        sessions: sessions,
        defaultParams: defaultParams,
        calibratedParams: defaultParams,
        windowDays: 30,
      );

      // The window anchors on the most recent review, so the 60-day-old
      // session falls outside it and only the recent one is scored.
      expect(result.totalReviews, 1);
      expect(result.actualCorrect, 1);
    });

    test('input order does not change the result', () {
      final now = DateTime(2026, 10, 11);
      final sessions = <ReviewSession>[];
      for (int i = 0; i < 20; i++) {
        final day = now.subtract(Duration(days: 29 - i));
        sessions.add(
          ReviewSession(
            sessionId: i + 1,
            lessonId: 1,
            startTime: day.toIso8601String(),
            endTime: day.toIso8601String(),
            durationSeconds: 600,
            createdAt: '2026-10-11T00:00:00',
            quality: i % 4 == 0 ? 0 : 1,
          ),
        );
      }

      BacktestResult run(List<ReviewSession> input) => service.runBacktest(
            sessions: input,
            defaultParams: defaultParams,
            calibratedParams: defaultParams,
            windowDays: 30,
          );

      final inOrder = run(sessions);
      final shuffled = run(sessions.reversed.toList());

      expect(shuffled.totalReviews, inOrder.totalReviews);
      expect(shuffled.actualCorrect, inOrder.actualCorrect);
      expect(shuffled.defaultLogLoss, closeTo(inOrder.defaultLogLoss, 1e-9));
      expect(shuffled.defaultBrier, closeTo(inOrder.defaultBrier, 1e-9));
      expect(
        shuffled.calibratedLogLoss,
        closeTo(inOrder.calibratedLogLoss, 1e-9),
      );
    });

    test('computes accuracy for successful recalls', () {
      final now = DateTime(2026, 10, 11);
      final sessions = <ReviewSession>[];

      // Create 20 reviews over 30 days, 15 successful (quality 1 or 2).
      for (int i = 0; i < 20; i++) {
        final day = now.subtract(Duration(days: 29 - i));
        sessions.add(
          ReviewSession(
            sessionId: i + 1,
            lessonId: 1,
            startTime: day.toIso8601String(),
            endTime: day.toIso8601String(),
            durationSeconds: 600,
            createdAt: '2026-10-11T00:00:00',
            quality: i < 15 ? 1 : 0, // First 15 recalled, last 5 forgot
          ),
        );
      }

      final result = service.runBacktest(
        sessions: sessions,
        defaultParams: defaultParams,
        calibratedParams: defaultParams,
        windowDays: 30,
      );

      // The first review of the chain seeds the model but carries no
      // elapsed-time information, so it is replayed but never scored.
      expect(result.totalReviews, 19);
      expect(result.actualCorrect, 14);
      // Default and calibrated are the same, so accuracy should match.
      expect(result.defaultAccuracy, result.calibratedAccuracy);
      expect(result.calibratedIsBetter, false);
    });

    test('calibrated beats default when params differ', () {
      final now = DateTime(2026, 10, 11);
      final calibratedParams = FSRSParameters(
        w: List<double>.from(defaultParams.w)
          ..[2] = 1.5 // S0(Good) reduced from 3.173 to 1.5
          ..[3] = 8.0, // S0(Easy) reduced from 15.69 to 8.0
      );

      // Simulate a fast-forgetting learner whose behaviour follows the
      // calibrated parameters; the default parameters must mispredict it.
      final sessions = _simulateLearner(
        params: calibratedParams,
        lessons: 4,
        reviewsPerLesson: 12,
        gapDays: 5,
        threshold: 0.85,
        now: now,
      );

      final result = service.runBacktest(
        sessions: sessions,
        defaultParams: defaultParams,
        calibratedParams: calibratedParams,
        windowDays: 30,
      );

      // The 30-day window covers only the recent tail of each chain.
      expect(result.totalReviews, greaterThan(0));
      expect(result.totalReviews, lessThan(sessions.length));
      // The calibrated model generated this data, so it must predict the
      // observed lapses better (lower log-loss).
      expect(result.calibratedLogLoss, lessThan(result.defaultLogLoss));
      expect(result.calibratedIsBetter, true);
    });

    test('handles multiple lessons independently', () {
      final now = DateTime(2026, 10, 11);
      final sessions = <ReviewSession>[];

      // Lesson 1: 10 reviews, all recalled.
      for (int i = 0; i < 10; i++) {
        final day = now.subtract(Duration(days: 29 - i));
        sessions.add(
          ReviewSession(
            sessionId: i + 1,
            lessonId: 1,
            startTime: day.toIso8601String(),
            endTime: day.toIso8601String(),
            durationSeconds: 600,
            createdAt: '2026-10-11T00:00:00',
            quality: 1,
          ),
        );
      }

      // Lesson 2: 10 reviews, all forgot.
      for (int i = 0; i < 10; i++) {
        final day = now.subtract(Duration(days: 29 - i));
        sessions.add(
          ReviewSession(
            sessionId: i + 11,
            lessonId: 2,
            startTime: day.toIso8601String(),
            endTime: day.toIso8601String(),
            durationSeconds: 600,
            createdAt: '2026-10-11T00:00:00',
            quality: 0,
          ),
        );
      }

      final result = service.runBacktest(
        sessions: sessions,
        defaultParams: defaultParams,
        calibratedParams: defaultParams,
        windowDays: 30,
      );

      // Each lesson's first review seeds its chain and is never scored.
      expect(result.totalReviews, 18);
      expect(result.actualCorrect, 9); // Only lesson 1 recalled.
    });

    test('drops the first review of each chain from scoring', () {
      final now = DateTime(2026, 10, 11);
      final sessions = <ReviewSession>[
        ReviewSession(
          sessionId: 1,
          lessonId: 1,
          startTime: now.toIso8601String(),
          endTime: now.toIso8601String(),
          durationSeconds: 600,
          createdAt: '2026-10-11T00:00:00',
          quality: 1,
        ),
      ];

      final result = service.runBacktest(
        sessions: sessions,
        defaultParams: defaultParams,
        calibratedParams: defaultParams,
        windowDays: 30,
      );

      // A lone first review seeds the chain but scores nothing: the model
      // has no elapsed-time information for a card it has never seen.
      expect(result.totalReviews, 0);
      expect(result.actualCorrect, 0);
      expect(result.defaultLogLoss, 0.0);
    });

    test('clamps a confident mistake instead of overflowing', () {
      final now = DateTime(2026, 10, 11);
      final sessions = <ReviewSession>[
        ReviewSession(
          sessionId: 1,
          lessonId: 1,
          startTime: now.toIso8601String(),
          endTime: now.toIso8601String(),
          durationSeconds: 600,
          createdAt: '2026-10-11T00:00:00',
          quality: 1,
        ),
        // Same-day second review: elapsed 0 means R == 1 under every
        // parameter set, so forgetting it is the model's worst surprise.
        ReviewSession(
          sessionId: 2,
          lessonId: 1,
          startTime: now.toIso8601String(),
          endTime: now.toIso8601String(),
          durationSeconds: 600,
          createdAt: '2026-10-11T00:00:00',
          quality: 0,
        ),
      ];

      final result = service.runBacktest(
        sessions: sessions,
        defaultParams: defaultParams,
        calibratedParams: defaultParams,
        windowDays: 30,
      );

      expect(result.totalReviews, 1);
      expect(result.defaultLogLoss.isFinite, isTrue);
      // -log(1e-4): the same two-sided clamp the optimizer scores with.
      expect(result.defaultLogLoss, closeTo(9.2103, 1e-2));
      expect(result.defaultAccuracy, inInclusiveRange(0.0, 1.0));
      expect(result.calibratedAccuracy, inInclusiveRange(0.0, 1.0));
    });

    test('skips malformed timestamps and out-of-range quality', () {
      final now = DateTime(2026, 10, 11);
      final day = now.subtract(const Duration(days: 1));
      final sessions = <ReviewSession>[
        ReviewSession(
          sessionId: 1,
          lessonId: 1,
          startTime: day.toIso8601String(),
          endTime: day.toIso8601String(),
          durationSeconds: 600,
          createdAt: '2026-10-11T00:00:00',
          quality: 1,
        ),
        // Malformed endTime: must not abort the whole backtest.
        ReviewSession(
          sessionId: 2,
          lessonId: 1,
          startTime: now.toIso8601String(),
          endTime: 'not-a-date',
          durationSeconds: 600,
          createdAt: '2026-10-11T00:00:00',
          quality: 1,
        ),
        // Out-of-range grade: no FSRS grade exists for it (3 is "hard"
        // since the fourth rating option, so the invalid example is 4).
        ReviewSession(
          sessionId: 3,
          lessonId: 1,
          startTime: now.toIso8601String(),
          endTime: now.toIso8601String(),
          durationSeconds: 600,
          createdAt: '2026-10-11T00:00:00',
          quality: 4,
        ),
        ReviewSession(
          sessionId: 4,
          lessonId: 1,
          startTime: now.toIso8601String(),
          endTime: now.toIso8601String(),
          durationSeconds: 600,
          createdAt: '2026-10-11T00:00:00',
          quality: 1,
        ),
      ];

      final result = service.runBacktest(
        sessions: sessions,
        defaultParams: defaultParams,
        calibratedParams: defaultParams,
        windowDays: 30,
      );

      // Only the two valid reviews score (session 1 seeds, session 4 scores).
      expect(result.totalReviews, 1);
      expect(result.actualCorrect, 1);
      expect(result.defaultLogLoss.isFinite, isTrue);
    });
  });

  group('BacktestResult', () {
    test('empty result has zero metrics', () {
      expect(BacktestResult.empty.totalReviews, 0);
      expect(BacktestResult.empty.defaultAccuracy, 0.0);
      expect(BacktestResult.empty.calibratedIsBetter, false);
    });
  });
}

/// Simulates a learner whose reviews follow the given parameters: the first
/// review of each card is recalled (seeding S0), then each later review is
/// recalled iff its current retrievability clears [threshold], otherwise it
/// lapses. Reviews are spaced [gapDays] days apart. Used to generate data
/// that one model understands better than another.
List<ReviewSession> _simulateLearner({
  required FSRSParameters params,
  required int lessons,
  required int reviewsPerLesson,
  required int gapDays,
  required double threshold,
  required DateTime now,
}) {
  final fsrs = FSRS(params);
  final sessions = <ReviewSession>[];
  var nextId = 1;
  for (var lesson = 1; lesson <= lessons; lesson++) {
    var state = fsrs.initState();
    for (var i = 0; i < reviewsPerLesson; i++) {
      final day = now.subtract(
        Duration(days: gapDays * (reviewsPerLesson - 1 - i)),
      );
      final r = fsrs.getRetrievability(state, state.elapsedDays);
      final quality = (i == 0 || r >= threshold) ? 1 : 0;
      sessions.add(
        ReviewSession(
          sessionId: nextId++,
          lessonId: lesson,
          startTime: day.toIso8601String(),
          endTime: day.toIso8601String(),
          durationSeconds: 600,
          quality: quality,
          createdAt: day.toIso8601String(),
        ),
      );
      state = fsrs
          .repeat(state, FSRSGrade.fromQuality(quality)!, now: day)
          .state
          .copyWith(elapsedDays: gapDays);
    }
  }
  return sessions;
}
