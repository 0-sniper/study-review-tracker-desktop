// FSRS (Free Spaced Repetition Scheduler) — pure Dart port of FSRS-6.
//
// Forgetting curve: R(t,S) = (1 + FACTOR*t/S)^(-w20) with
// FACTOR = 0.9^(-1/w20) - 1, so I(0.9, S) == S for every decay.
// Initial difficulty: D0(G) = w4 - exp(w5*(G-1)) + 1 (unchanged from FSRS-5).
// Mean-reversion target: D0(4) = w4 - exp(w5*3) + 1.
// Same-day stability: S' = S * exp(w17*(G-3+w18)) * S^(-w19)  (w19 is new).
// Post-lapse stability cap: min(S_f, S / exp(w17*w18)).
// 21 parameters matching the published FSRS-6 defaults.

import 'dart:math' as math;

/// Grade of a review (matches Anki/FSRS convention).
enum FSRSGrade {
  again(1), // Forgot completely
  hard(2), // Recalled with difficulty
  good(3), // Recalled normally
  easy(4); // Recalled perfectly

  const FSRSGrade(this.value);
  final int value;

  /// Maps our quality ratings (0=forgot, 1=normal, 2=easy, 3=hard) to FSRS
  /// grades. Returns null for missing or out-of-range ratings so callers fall
  /// back explicitly instead of silently upgrading unrated reviews to "good".
  ///
  /// The numeric scale is an ID list, not a ladder: 3 is "hard" (recalled
  /// with difficulty), which sits *between* forgot and normal on the FSRS
  /// grade axis, so every "was it recalled?" check must read
  /// `grade != FSRSGrade.again` (or `quality > 0`) rather than compare
  /// against a cutoff on the number itself.
  static FSRSGrade? fromQuality(int? quality) {
    return switch (quality) {
      0 => FSRSGrade.again,
      1 => FSRSGrade.good,
      2 => FSRSGrade.easy,
      3 => FSRSGrade.hard,
      _ => null,
    };
  }
}

/// FSRS model parameters (21 values; defaults match the published FSRS-6
/// list). These can be personalized per user via parameter optimization.
class FSRSParameters {
  const FSRSParameters({
    this.w = const [
      0.212,
      1.2931,
      2.3065,
      8.2956,
      6.4133,
      0.8334,
      3.0194,
      0.001,
      1.8722,
      0.1666,
      0.796,
      1.4835,
      0.0614,
      0.2629,
      1.6483,
      0.6014,
      1.8729,
      0.5425,
      0.0912,
      0.0658,
      0.1542,
    ],
  });

  /// 21 parameters controlling the FSRS algorithm. `w19` is the same-day
  /// exponent and `w20` the trainable forgetting-curve decay - the two slots
  /// FSRS-6 adds to FSRS-5's nineteen.
  final List<double> w;

  /// Create default parameters.
  factory FSRSParameters.defaultParams() => const FSRSParameters();

  /// Create from a list (e.g., loaded from user settings).
  factory FSRSParameters.fromList(List<double> list) {
    if (list.length != 21) {
      throw ArgumentError('FSRS requires exactly 21 parameters');
    }
    return FSRSParameters(w: List.of(list));
  }

  /// The FSRS-5 model this app ran before the FSRS-6 port, expressed in the
  /// 21-value layout: the 19 published FSRS-5 weights, `w19 = 0` (no
  /// same-day exponent) and `w20 = 0.5` (the fixed decay). It reproduces the
  /// old curve exactly - `0.9^(-1/0.5) - 1` is `19/81` - and exists so
  /// `tool/fsrs_version_backtest.dart` can score both engines on one history.
  factory FSRSParameters.legacyFsrs5() => const FSRSParameters(
        w: [
          0.40255,
          1.18385,
          3.173,
          15.69105,
          7.1949,
          0.5345,
          1.4604,
          0.0046,
          1.54575,
          0.1192,
          1.01925,
          1.9395,
          0.1105,
          0.29605,
          2.2698,
          0.2315,
          2.9898,
          0.51655,
          0.6621,
          // FSRS-5 had no same-day exponent...
          0.0,
          // ...and a fixed decay of 0.5.
          0.5,
        ],
      );

  List<double> toList() => List.of(w);
}

/// Memory state for a single card/lesson.
class FSRSState {
  const FSRSState({
    this.stability = 0.0,
    this.difficulty = 0.0,
    this.elapsedDays = 0,
    this.scheduledDays = 0,
    this.reps = 0,
    this.lapses = 0,
    this.lastReview,
  });

  /// Memory stability (days). Higher = longer retention.
  final double stability;

  /// Memory difficulty (1-10). Higher = harder to remember.
  final double difficulty;

  /// Days since last review.
  final int elapsedDays;

  /// Days until next scheduled review.
  final int scheduledDays;

  /// Number of reviews so far.
  final int reps;

  /// Number of times forgotten (Again).
  final int lapses;

  /// Timestamp of last review.
  final DateTime? lastReview;

  FSRSState copyWith({
    double? stability,
    double? difficulty,
    int? elapsedDays,
    int? scheduledDays,
    int? reps,
    int? lapses,
    DateTime? lastReview,
  }) {
    return FSRSState(
      stability: stability ?? this.stability,
      difficulty: difficulty ?? this.difficulty,
      elapsedDays: elapsedDays ?? this.elapsedDays,
      scheduledDays: scheduledDays ?? this.scheduledDays,
      reps: reps ?? this.reps,
      lapses: lapses ?? this.lapses,
      lastReview: lastReview ?? this.lastReview,
    );
  }

  Map<String, dynamic> toMap() => {
        'stability': stability,
        'difficulty': difficulty,
        'elapsedDays': elapsedDays,
        'scheduledDays': scheduledDays,
        'reps': reps,
        'lapses': lapses,
        'lastReview': lastReview?.toIso8601String(),
      };

  factory FSRSState.fromMap(Map<String, dynamic> map) => FSRSState(
        stability: (map['stability'] as num?)?.toDouble() ?? 0.0,
        difficulty: (map['difficulty'] as num?)?.toDouble() ?? 0.0,
        elapsedDays: map['elapsedDays'] as int? ?? 0,
        scheduledDays: map['scheduledDays'] as int? ?? 0,
        reps: map['reps'] as int? ?? 0,
        lapses: map['lapses'] as int? ?? 0,
        lastReview: map['lastReview'] != null
            ? DateTime.parse(map['lastReview'] as String)
            : null,
      );
}

/// Result of scheduling a review.
class FSRSSchedulingInfo {
  const FSRSSchedulingInfo({
    required this.state,
    required this.intervalDays,
    required this.retrievability,
  });

  final FSRSState state;
  final int intervalDays;
  final double retrievability;
}

/// Main FSRS algorithm implementation.
class FSRS {
  const FSRS([this.parameters = const FSRSParameters()]);

  final FSRSParameters parameters;

  static const int _maxIntervalDays = 36500;

  /// The trainable decay magnitude of the forgetting curve (FSRS-6's w20).
  /// The published range is 0.1-0.8; the clamp only keeps a malformed
  /// parameter set from dividing by zero.
  double get _decay => parameters.w[20].clamp(0.01, 1.0).toDouble();

  /// The curve's factor, derived from [_decay] so that R(S, S) == 0.9 for
  /// every decay: `0.9^(-1/decay) - 1`. FSRS-5 pinned this to `19/81`
  /// because its decay was fixed at 0.5.
  double get _factor => math.pow(0.9, -1 / _decay).toDouble() - 1;

  /// Initialize a new card with default state.
  FSRSState initState({DateTime? now}) => FSRSState(
        stability: 0,
        difficulty: 0,
        elapsedDays: 0,
        scheduledDays: 0,
        reps: 0,
        lapses: 0,
        lastReview: now,
      );

  /// Compute retrievability at given elapsed days.
  double getRetrievability(FSRSState state, int elapsedDays) {
    if (state.stability <= 0) return 0.0;
    final t = math.max(0, elapsedDays).toDouble();
    final r = math.pow(1 + _factor * t / state.stability, -_decay).toDouble();
    return r.clamp(0.0, 1.0).toDouble();
  }

  /// Get the interval for a given target retrievability (default 0.9).
  /// I(r,S) = S/FACTOR * (r^(-1/decay) - 1), so I(0.9, S) == S.
  int getInterval(FSRSState state, {double targetRetention = 0.9}) {
    if (state.stability <= 0) return 1;
    final r = targetRetention.clamp(0.01, 0.99);
    final interval =
        (state.stability / _factor * (math.pow(r, -1 / _decay) - 1)).round();
    return math.max(1, math.min(_maxIntervalDays, interval));
  }

  /// Schedule next review after a grade.
  ///
  /// New cards (reps == 0) seed S0(G) = w[G-1] and D0(G) = w4 - (G-3)*w5.
  /// Same-day reviews use the short-term update; reviews after elapsed days
  /// use the long-term recall/forget formulas. Difficulty updates on every
  /// review with linear damping toward D0(4).
  FSRSSchedulingInfo repeat(
    FSRSState state,
    FSRSGrade grade, {
    DateTime? now,
    double targetRetention = 0.9,
  }) {
    final w = parameters.w;
    final g = grade.value;
    final lapses = state.lapses + (grade == FSRSGrade.again ? 1 : 0);

    late final double stability;
    late final double difficulty;
    if (state.reps == 0) {
      stability = w[g - 1];
      difficulty = _initDifficulty(w, g);
    } else {
      difficulty = _nextDifficulty(w, state.difficulty, g);
      final r = getRetrievability(state, state.elapsedDays);
      if (state.elapsedDays <= 0) {
        // FSRS-6 keeps the short-term heuristic and adds w19: repeated
        // same-day reviews can no longer grow stability without bound.
        stability = state.stability *
            math.exp(w[17] * (g - 3 + w[18])) *
            math.pow(state.stability, -w[19]).toDouble();
      } else if (grade == FSRSGrade.again) {
        double s = w[11] *
            math.pow(state.difficulty, -w[12]).toDouble() *
            (math.pow(state.stability + 1, w[13]).toDouble() - 1) *
            math.exp(w[14] * (1 - r));

        // FSRS-5 post-lapse cap: min(S_f, S / exp(w17*w18))
        final cap = state.stability / math.exp(w[17] * w[18]);
        if (s > cap) s = cap;
        stability = s;
      } else {
        final hardPenalty = grade == FSRSGrade.hard ? w[15] : 1.0;
        final easyBonus = grade == FSRSGrade.easy ? w[16] : 1.0;
        stability = state.stability *
            (math.exp(w[8]) *
                    (11 - state.difficulty) *
                    math.pow(state.stability, -w[9]).toDouble() *
                    (math.exp(w[10] * (1 - r)) - 1) *
                    hardPenalty *
                    easyBonus +
                1);
      }
    }

    final probe = FSRSState(stability: stability, difficulty: difficulty);
    final interval = getInterval(probe, targetRetention: targetRetention);
    return FSRSSchedulingInfo(
      state: FSRSState(
        stability: stability,
        difficulty: difficulty,
        elapsedDays: 0,
        scheduledDays: interval,
        reps: state.reps + 1,
        lapses: lapses,
        lastReview: now,
      ),
      intervalDays: interval,
      retrievability: targetRetention,
    );
  }

  /// D0(G) = w4 - exp(w5*(G-1)) + 1 (FSRS-5), clamped to [1, 10].
  /// D0(4) = w4 - exp(w5*3) + 1 is the mean-reversion target.
  double _initDifficulty(List<double> w, int g) {
    return (w[4] - math.exp(w[5] * (g - 1)) + 1).clamp(1.0, 10.0).toDouble();
  }

  /// D' = D + ΔD*(10-D)/9 with ΔD = -w6*(G-3), damped toward D0(4):
  /// D0(4) = w4 - exp(w5*3) + 1 (FSRS-5).
  /// D'' = w7*D0(4) + (1-w7)*D'.
  double _nextDifficulty(List<double> w, double d, int g) {
    final d0_4 = w[4] - math.exp(w[5] * 3) + 1;
    final delta = -w[6] * (g - 3);
    final linear = d + delta * (10 - d) / 9;
    final damped = w[7] * d0_4 + (1 - w[7]) * linear;
    return damped.clamp(1.0, 10.0).toDouble();
  }

  /// The retention target that yields [desiredReviewsPerDay] reviews/day:
  /// I = 1/desired interval in days, so
  /// R = (1 + factor/(desired*S))^(-decay). Non-positive demand saturates
  /// high.
  double optimalRetention(FSRSState state, double desiredReviewsPerDay) {
    if (state.stability <= 0 || desiredReviewsPerDay <= 0) return 0.97;
    final r = math
        .pow(
          1 + _factor / (desiredReviewsPerDay * state.stability),
          -_decay,
        )
        .toDouble();
    return r.clamp(0.7, 0.97).toDouble();
  }
}
