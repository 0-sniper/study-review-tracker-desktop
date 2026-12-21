import 'dart:math' as math;

import '../../../shared/models/review_session.dart';
import '../../../shared/utils/time_utils.dart';

/// One step's survival curve summary: how long, pooled across every lesson's
/// past chains, the gap from review round [fromRound] to round
/// [fromRound + 1] has taken.
///
/// [medianDays] is the Kaplan-Meier median (the first observed gap time where
/// at most half the at-risk chains are still open). [lowDays]/[highDays] are
/// the 90% interval around that median, read off the same curve: the first
/// times the true survival probability can be lower. Null stays null when the
/// curve never crosses its bound inside the observed horizon - that honesty
/// is the whole point of not publishing a made-up number.
class RoundTimeline {
  const RoundTimeline({
    required this.fromRound,
    required this.deaths,
    required this.censored,
    required this.medianDays,
    required this.lowDays,
    required this.highDays,
  });

  /// The gap this curve is about: from review round [fromRound] to the next.
  final int fromRound;

  /// How many chains completed this step with an observed gap.
  final int deaths;

  /// How many chains are still open (their round-`fromRound` tail has no
  /// next round yet) and only reached their current age before going silent.
  final int censored;

  /// First gap time where the survival probability dropped to 0.5 or below.
  final double? medianDays;

  /// First gap time where S(t) at-or-below 0.5 + z * σ, the interval's low.
  final double? lowDays;

  /// First gap time where S(t) at-or-below 0.5 − z * σ, the interval's high.
  final double? highDays;

  @override
  String toString() {
    return 'RoundTimeline('
        'fromRound=$fromRound, deaths=$deaths, censored=$censored, '
        'median=${medianDays?.toStringAsFixed(3)}, '
        'low=${lowDays?.toStringAsFixed(3)}, '
        'high=${highDays?.toStringAsFixed(3)})';
  }
}

/// Kaplan-Meier over the user's review chains (AI.md §3.3): for each step,
/// the observed gaps between consecutive rounds are the deaths, and lessons
/// still sitting between rounds are censored at their current age - censoring
/// keeps "the lesson that has not come back to round r+1 yet" from dragging
/// the median as if it had never come back.
///
/// Every lesson contributes its own chain; the curves are pooled per step so
/// round 2 can be slower than round 1 without one polluting the other. A step
/// with fewer than [minStepDeaths] observed completions is not published at
/// all - a median from one or two samples is not a prediction, it is a
/// coincidence. The interval uses the plain pointwise Greenwood read-off (S
/// moved by z * σ); no log transform, deliberately, so the numbers stay
/// explainable - and σ is dropped from a step that lost its whole risk set at
/// once, where the curve itself ends.
///
/// Deterministic and pure: the same chains always produce the same timelines.
class CompletionPredictor {
  const CompletionPredictor({
    this.minStepDeaths = 3,
    this.zScore = 1.6449,
  });

  /// Fewer completions than this and the step is left out entirely.
  final int minStepDeaths;

  /// Two-sided 90% normal quantile for the interval read-off.
  final double zScore;

  /// Per-step Kaplan-Meier timelines over the pooled chains. Only sessions
  /// that both count as review and carry a round number participate; the
  /// result is unmodifiable, and a missing step means "not enough evidence".
  Map<int, RoundTimeline> timelines({
    required List<ReviewSession> flaggedSessions,
    required DateTime now,
  }) {
    final chains = _chains(flaggedSessions);
    final events = <int, List<double>>{};
    final censorings = <int, List<double>>{};
    for (final chain in chains) {
      for (var i = 0; i < chain.length; i++) {
        if (i + 1 < chain.length) {
          events
              .putIfAbsent(chain[i].round, () => [])
              .add(_days(chain[i + 1].start.difference(chain[i].start)));
        } else {
          censorings
              .putIfAbsent(chain[i].round, () => [])
              .add(_days(now.difference(chain[i].start)));
        }
      }
    }

    final out = <int, RoundTimeline>{};
    for (final step in events.keys) {
      final deaths = events[step]!;
      final censored = censorings[step] ?? const <double>[];
      final distinct = deaths.toSet().toList()..sort();
      var survivors = 1.0;
      var cumVariance = 0.0;
      double? median;
      double? low;
      double? high;
      for (final time in distinct) {
        final atRisk = deaths.where((g) => g >= time).length +
            censored.where((g) => g >= time).length;
        final died = deaths.where((g) => g == time).length;
        final stillOpen = atRisk - died;
        if (stillOpen > 0) {
          cumVariance += died / (atRisk * stillOpen);
        }
        survivors *= 1 - died / atRisk;
        // A step that emptied its whole risk set ends the curve; its sigma
        // would be inf*0, which is why the Greenwood sum skips those terms.
        final sigma = survivors * math.sqrt(cumVariance);
        if (median == null && survivors <= 0.5) median = time;
        if (low == null && survivors <= 0.5 + zScore * sigma) low = time;
        if (high == null && survivors <= 0.5 - zScore * sigma) high = time;
      }
      out[step] = RoundTimeline(
        fromRound: step,
        deaths: deaths.length,
        censored: censored.length,
        medianDays: median,
        lowDays: low,
        highDays: high,
      );
    }
    final published = out.entries
        .where((entry) => entry.value.deaths >= minStepDeaths)
        .map((entry) => MapEntry(entry.key, entry.value))
        .toList();
    return Map.unmodifiable({
      for (final entry in published) entry.key: entry.value,
    });
  }

  /// The date the lesson is predicted to finish the review plan its owner set.
  ///
  /// "Finished" is the end of the configured schedule, not the empty queue: the
  /// chain itself is endless (past the last configured interval
  /// `AdaptiveMemoryService` keeps reusing that interval), so a lesson is done
  /// when it reaches round [targetRounds] - the number of intervals the user
  /// configured. Every step from [currentRound] up to `targetRounds - 1`
  /// contributes its pooled Kaplan-Meier median; the sum is added as calendar
  /// days so a DST transition cannot drift the answer.
  ///
  /// Honesty is the contract: if any step the sum needs has no median (a thin
  /// pool), this returns null rather than a total built from the steps that
  /// happen to have numbers - a half-guessed date is worse than no date. A
  /// lesson already at or past its configured rounds, and a lesson outside the
  /// chains, stay silent for the same reason.
  DateTime? predictCompletion({
    required Map<int, RoundTimeline> timelines,
    required int currentRound,
    required int targetRounds,
    required DateTime now,
  }) {
    if (currentRound <= 0 || currentRound >= targetRounds) return null;
    var days = 0.0;
    for (var round = currentRound; round < targetRounds; round++) {
      final median = timelines[round]?.medianDays;
      if (median == null) return null;
      days += median;
    }
    return addLocalDays(now, days.round());
  }

  /// One chain per lesson, rounds in order. Sessions that do not count as
  /// review or carry no round number are not part of any chain.
  List<List<_RoundAnchor>> _chains(List<ReviewSession> flaggedSessions) {
    final byLesson = <int, List<_RoundAnchor>>{};
    for (final session in flaggedSessions) {
      if (!session.countsAsReview) continue;
      final roundNumber = session.reviewRound;
      if (roundNumber == null) continue;
      final start = DateTime.tryParse(session.startTime);
      if (start == null) continue;
      byLesson.putIfAbsent(session.lessonId, () => []).add(
            _RoundAnchor(round: roundNumber, start: start),
          );
    }
    return [
      for (final chain in byLesson.values)
        chain..sort((a, b) => a.round.compareTo(b.round)),
    ];
  }

  double _days(Duration duration) {
    return duration.inSeconds / 86400.0;
  }
}

class _RoundAnchor {
  const _RoundAnchor({required this.round, required this.start});

  final int round;
  final DateTime start;
}
