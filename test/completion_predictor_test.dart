import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/features/statistics/services/completion_predictor.dart';

// The completion predictor turns review chains into a survival curve per
// step: how long does the gap from round r to round r+1 last, across every
// lesson's experience, with still-open lessons censored rather than counted
// as slow? The median and its 90% interval must come out of the Kaplan-Meier
// bookkeeping, not out of a plain average.
void main() {
  ReviewSession round(
    int lessonId,
    int round,
    String start,
  ) {
    return ReviewSession(
      lessonId: lessonId,
      startTime: start,
      endTime: start,
      durationSeconds: 0,
      countsAsReview: true,
      quality: null,
      reviewRound: round,
      createdAt: start,
    );
  }

  /// One lesson's chain: round r sits at starts[r - 1].
  List<ReviewSession> chain(int lessonId, List<String> starts) {
    return [
      for (var r = 1; r <= starts.length; r++)
        round(lessonId, r, starts[r - 1]),
    ];
  }

  test('no sessions at all means nothing to predict', () {
    final out = const CompletionPredictor().timelines(
      flaggedSessions: const [],
      now: DateTime(2026, 9, 9),
    );
    expect(out, isEmpty);
  });

  test('sessions that do not count as review carry no rounds', () {
    final sessions = [
      const ReviewSession(
        lessonId: 1,
        startTime: '2026-09-01T09:00:00',
        endTime: '2026-09-01T09:00:00',
        durationSeconds: 0,
        countsAsReview: false,
        quality: null,
        reviewRound: 1,
        createdAt: '2026-09-01T09:00:00',
      ),
      const ReviewSession(
        lessonId: 1,
        startTime: '2026-09-08T09:00:00',
        endTime: '2026-09-08T09:00:00',
        durationSeconds: 0,
        countsAsReview: false,
        quality: null,
        reviewRound: 2,
        createdAt: '2026-09-08T09:00:00',
      ),
    ];
    final out = const CompletionPredictor().timelines(
      flaggedSessions: sessions,
      now: DateTime(2026, 9, 9),
    );
    expect(out, isEmpty);
  });

  test('too few completions at a step is not a prediction', () {
    final out = const CompletionPredictor().timelines(
      flaggedSessions: chain(1, ['2026-09-01T09:00:00', '2026-09-08T09:00:00']),
      now: DateTime(2026, 9, 9),
    );
    expect(out, isEmpty);
  });

  test('five simultaneous step-one finishes quote the step as the median', () {
    final sessions = [
      for (var lesson = 1; lesson <= 5; lesson++)
        ...chain(lesson, ['2026-09-01T09:00:00', '2026-09-08T09:00:00']),
    ];
    final out = const CompletionPredictor().timelines(
      flaggedSessions: sessions,
      now: DateTime(2026, 9, 9),
    );
    final step = out[1];
    expect(step, isNotNull);
    expect(step!.deaths, 5);
    expect(step.censored, 0);
    expect(step.medianDays, 7.0);
    expect(step.lowDays, 7.0);
    expect(step.highDays, 7.0);
  });

  test('a spread of gaps quotes the survival median, not the mean', () {
    // Step-1 gaps of 5, 7, 9, 10, 12 days, five lessons of two rounds each:
    // S drops a fifth per death, so the first crossing of 0.5 sits at the
    // third-gap finisher (9 days), and the plain average would say 8.6. The
    // interval read-off is pointwise: at t=10, S=0.2 with sigma 0.18, so
    // 0.2 is already at-or-below 0.5 - 1.64*0.18 and the high lands on 10.
    final sessions = [
      ...chain(1, ['2026-09-01T09:00:00', '2026-09-06T09:00:00']),
      ...chain(2, ['2026-09-01T09:00:00', '2026-09-08T09:00:00']),
      ...chain(3, ['2026-09-01T09:00:00', '2026-09-10T09:00:00']),
      ...chain(4, ['2026-09-01T09:00:00', '2026-09-11T09:00:00']),
      ...chain(5, ['2026-09-01T09:00:00', '2026-09-13T09:00:00']),
    ];
    final out = const CompletionPredictor().timelines(
      flaggedSessions: sessions,
      now: DateTime(2026, 9, 14),
    );
    final step = out[1];
    expect(step!.medianDays, 9.0);
    expect(step.lowDays, lessThan(9.0));
    expect(step.highDays, 10.0);
  });

  test('a chain still open inside the observed horizon is censored out', () {
    // Four finishers at 10 days, plus one lesson still open after 3 and
    // one still open after 8 days: neither may count as a death at t=10,
    // and neither extends the at-risk set past the times it reached.
    final sessions = [
      for (var lesson = 1; lesson <= 3; lesson++)
        ...chain(lesson, ['2026-09-01T09:00:00', '2026-09-11T09:00:00']),
      ...chain(4, ['2026-09-08T09:00:00']),
      ...chain(5, ['2026-09-03T09:00:00']),
    ];
    final out = const CompletionPredictor().timelines(
      flaggedSessions: sessions,
      now: DateTime(2026, 9, 11),
    );
    final step = out[1];
    expect(step!.deaths, 3);
    expect(step.censored, 2);
    expect(step.medianDays, 10.0);
  });

  test('a chain still open past the horizon keeps the risk set fat', () {
    // Same four ten-day finishers, but the two open lessons have already
    // survived 15 and 20 days - longer than any death - so the deaths must
    // not read as five-out-of-five. The median survives as 10, and the
    // interval cannot close behind a bound that was never reached.
    final sessions = [
      for (var lesson = 1; lesson <= 3; lesson++)
        ...chain(lesson, ['2026-09-01T09:00:00', '2026-09-11T09:00:00']),
      ...chain(4, ['2026-08-27T09:00:00']),
      ...chain(5, ['2026-08-22T09:00:00']),
    ];
    final out = const CompletionPredictor().timelines(
      flaggedSessions: sessions,
      now: DateTime(2026, 9, 11),
    );
    final step = out[1];
    expect(step!.medianDays, 10.0);
    expect(step.censored, 2);
    expect(step.highDays, isNull);
  });

  test('each step is its own curve', () {
    // Six lessons with three rounds: step 1 gap 5 days, step 2 gap 9 days.
    // The two steps must be pooled separately, so step 2 does not use
    // step 1's shorter gaps.
    final sessions = [
      for (var lesson = 1; lesson <= 6; lesson++)
        ...chain(lesson, [
          '2026-09-01T09:00:00',
          '2026-09-06T09:00:00',
          '2026-09-15T09:00:00',
        ]),
    ];
    final out = const CompletionPredictor().timelines(
      flaggedSessions: sessions,
      now: DateTime(2026, 9, 16),
    );
    expect(out.keys, containsAll([1, 2]));
    expect(out[1]!.medianDays, 5.0);
    expect(out[2]!.medianDays, 9.0);
  });

  test('the same chains always produce the same timelines', () {
    final sessions = [
      for (var lesson = 1; lesson <= 5; lesson++)
        ...chain(lesson, ['2026-09-01T09:00:00', '2026-09-08T09:00:00']),
    ];
    final predictor = const CompletionPredictor();
    final first = predictor.timelines(
      flaggedSessions: sessions,
      now: DateTime(2026, 9, 9),
    );
    final second = predictor.timelines(
      flaggedSessions: sessions,
      now: DateTime(2026, 9, 9),
    );
    expect(first.toString(), equals(second.toString()));
  });

  // The per-lesson completion date: the configured plan ends at round
  // `targetRounds` (the chain itself never ends), and every step up to that
  // round contributes its pooled median. A step the pool cannot answer
  // silences the whole date rather than being left out of the sum.
  group('predictCompletion', () {
    RoundTimeline step(int round, double? median) => RoundTimeline(
          fromRound: round,
          deaths: 5,
          censored: 0,
          medianDays: median,
          lowDays: null,
          highDays: null,
        );

    test('sums the medians up to the configured round', () {
      final date = const CompletionPredictor().predictCompletion(
        timelines: {1: step(1, 3), 2: step(2, 4)},
        currentRound: 1,
        targetRounds: 3,
        now: DateTime(2026, 10, 23, 18),
      );

      expect(date, DateTime(2026, 10, 30));
    });

    test('one missing step silences the whole date', () {
      final date = const CompletionPredictor().predictCompletion(
        timelines: {1: step(1, 3)},
        currentRound: 1,
        targetRounds: 3,
        now: DateTime(2026, 10, 23, 18),
      );

      expect(date, isNull);
    });

    test('a lesson at its configured round has no date', () {
      final date = const CompletionPredictor().predictCompletion(
        timelines: {1: step(1, 3)},
        currentRound: 3,
        targetRounds: 3,
        now: DateTime(2026, 10, 23),
      );

      expect(date, isNull);
    });

    test('a lesson past its configured rounds has no date', () {
      final date = const CompletionPredictor().predictCompletion(
        timelines: {1: step(1, 3)},
        currentRound: 4,
        targetRounds: 3,
        now: DateTime(2026, 10, 23),
      );

      expect(date, isNull);
    });

    test('a lesson outside the chains has no date', () {
      final date = const CompletionPredictor().predictCompletion(
        timelines: {1: step(1, 3)},
        currentRound: 0,
        targetRounds: 3,
        now: DateTime(2026, 10, 23),
      );

      expect(date, isNull);
    });

    test('steps start at the lesson own round, not at round one', () {
      final date = const CompletionPredictor().predictCompletion(
        timelines: {1: step(1, 3), 2: step(2, 4), 3: step(3, 5)},
        currentRound: 2,
        targetRounds: 4,
        now: DateTime(2026, 10, 23),
      );

      // Steps 2 and 3 only: 4 + 5 days, not the round-1 curve.
      expect(date, DateTime(2026, 11, 1));
    });

    test('a zero-day median lands on today', () {
      final date = const CompletionPredictor().predictCompletion(
        timelines: {1: step(1, 0)},
        currentRound: 1,
        targetRounds: 2,
        now: DateTime(2026, 10, 23, 18),
      );

      expect(date, DateTime(2026, 10, 23));
    });
  });
}
