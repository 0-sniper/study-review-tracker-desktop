import 'dart:math' as math;

import '../../../shared/models/review_session.dart';
import './chain_rounds.dart';
import './fsrs.dart';
import './fsrs_replay.dart';

/// The result of the adaptive model for one lesson: the interval to use for
/// the next review, plus enough context for the UI to explain where it came
/// from. The interval is always expressed in whole days, like the user's own
/// configured intervals.
class AdaptiveInterval {
  const AdaptiveInterval({
    required this.intervalDays,
    required this.easeFactor,
    required this.source,
    this.unclampedIntervalDays,
    this.baseIntervalDays,
  });

  final int intervalDays;

  /// The model's projection before the [minIntervalScale]/[maxIntervalScale]
  /// clamp, when this interval came from the FSRS curve. Null for the legacy
  /// ease and first-review paths, which have no retention projection.
  final int? unclampedIntervalDays;

  /// The seed interval the clamp was applied against. Null outside the FSRS
  /// path; [unclampedIntervalDays] and this travel together.
  final int? baseIntervalDays;

  /// The model's current stability multiplier for this lesson (1.0 = neutral,
  /// >1 = retention is strong, <1 = retention is shaky). A ranking signal,
  /// not a percentage to quote back to the user.
  final double easeFactor;

  /// Where the interval came from, so the UI can show an honest one-liner.
  final AdaptiveIntervalSource source;

  /// A short Persian explanation of why this interval was chosen.
  String get explanation => switch (source) {
        AdaptiveIntervalSource.firstReview => 'نوبت اول: فاصلهٔ پایهٔ شما',
        AdaptiveIntervalSource.rated => 'بر اساس بازخورد مرورهای قبلی',
        AdaptiveIntervalSource.implied => 'بر اساس فاصلهٔ واقعی مرورهای قبلی',
        AdaptiveIntervalSource.baseInterval => 'فاصلهٔ پایهٔ شما',
      };
}

/// How the model arrived at the interval.
enum AdaptiveIntervalSource {
  /// No prior flagged session - the first seed interval applies.
  firstReview,

  /// Enough quality ratings exist to drive the interval.
  rated,

  /// No usable ratings yet, but real gaps between past reviews are usable.
  implied,

  /// Too little history to adapt anything - the matching base interval.
  baseInterval,
}

/// Adapts the next review interval per lesson, seeded by the user's own
/// configured intervals (the "base" intervals).
///
/// Supports two modes:
/// - **FSRS** (default when available): Free Spaced Repetition Scheduler,
///   scientifically validated on 100M+ reviews. Models stability (S) and
///   difficulty (D) separately. Pure Dart port of FSRS-4.5.
/// - **Legacy pseudo-SM-2** (fallback): The original ease-factor model kept
///   for backward compatibility and users who prefer it.
///
/// Both modes respect the user's configured base intervals as the starting
/// seed and never invent intervals outside [minIntervalScale, maxIntervalScale]
/// of the base.
///
/// Pure and synchronous: no DB, no clock, no platform.
class AdaptiveMemoryService {
  const AdaptiveMemoryService({
    this.fsrs,
    this.fsrsByLesson,
    this.targetRetention = defaultTargetRetention,
  });

  /// The chance the learner should still recall a card when its next review
  /// comes due. Applies to the FSRS path only - the legacy ease model has no
  /// retention curve to target. Higher values pull intervals shorter, lower
  /// values stretch them.
  static const double defaultTargetRetention = 0.9;
  final double targetRetention;

  /// Optional FSRS instance. If provided, FSRS is used; otherwise legacy mode.
  final FSRS? fsrs;

  /// Per-lesson models from the calibration: parameters fitted only to that
  /// lesson's own graded reviews. An unlisted lesson - or a NULL [lessonId]
  /// - runs [fsrs], so both fields keep today's behavior bit for bit.
  final Map<int, FSRS>? fsrsByLesson;

  // Quality ratings (what the post-session dialog records).
  static const int qualityForgot = 0;
  static const int qualityNormal = 1;
  static const int qualityEasy = 2;

  /// Recalled, but with difficulty. The value 3 is an ID, not a rung: it
  /// carries no ordering against 1 and 2 (FSRS puts "hard" between forgot
  /// and good), and it exists so the FSRS parameters w1/w15 - the hard
  /// stability seed and the hard penalty - can be fitted from real history.
  static const int qualityHard = 3;

  static const double _easeEasyMultiplier = 1.15;
  static const double _easeNormalMultiplier = 1.0;
  static const double _easeForgotMultiplier = 0.7;

  static const double minEase = 0.4;
  static const double maxEase = 2.0;

  /// How far the model may push the base interval in either direction.
  /// 0.25x keeps a user-configured 45-day interval from collapsing toward
  /// nothing; 4x keeps one hard session from stretching it absurdly.
  static const double minIntervalScale = 0.25;
  static const double maxIntervalScale = 4.0;

  /// How many of the most recent ratings feed the ease factor.
  static const int _recentRatingsWindow = 6;

  /// How many past gaps the implied fallback considers. One gap is noise.
  static const int _recentGapsWindow = 4;

  /// The model one lesson runs: its own verified curve when the calibration
  /// owns one for it, [fsrs] otherwise, and null when neither exists (the
  /// legacy ease path). One owner for that choice - [nextInterval] and the
  /// workload preview both ask this, so a lesson can never be projected with
  /// a model it does not schedule with.
  FSRS? modelFor(int? lessonId) =>
      (lessonId == null ? null : fsrsByLesson?[lessonId]) ?? fsrs;

  /// The next interval for one lesson, given its flagged sessions.
  ///
  /// [flaggedSessions] must be only this lesson's non-deleted flagged
  /// sessions, oldest first (the ordering [ReviewScheduleService] already
  /// works with). [baseIntervalsDays] is the user's configured schedule.
  /// [nextIndex] is 0-based into [baseIntervalsDays]: for a session already
  /// carrying round r pass r-1; for the lesson's *next* review pass the
  /// latest round R (which selects seed[R], clamped).
  ///
  /// [assignedRounds] optionally pins each session's chain link (1:1 with
  /// [flaggedSessions]), as computed by [assignChainRounds] over the full
  /// ordered history. Without it the rounds are derived from the passed
  /// prefix alone - fine for direct calls, but prefixes of one history can
  /// then disagree about the same session's link.
  AdaptiveInterval nextInterval({
    required List<ReviewSession> flaggedSessions,
    required List<int> baseIntervalsDays,
    required int nextIndex,
    List<int>? assignedRounds,
    int? lessonId,
  }) {
    if (baseIntervalsDays.isEmpty) {
      baseIntervalsDays = const [1];
    }
    final safeIndex = nextIndex.clamp(0, baseIntervalsDays.length - 1);
    final seed = baseIntervalsDays[safeIndex];

    if (flaggedSessions.isEmpty) {
      return AdaptiveInterval(
        intervalDays: seed,
        easeFactor: 1.0,
        source: AdaptiveIntervalSource.firstReview,
      );
    }

    // Use FSRS if available - this lesson's own fitted model when the
    // calibration owns one for it, the global model otherwise.
    final model = modelFor(lessonId);
    if (model != null) {
      return _nextIntervalFSRS(
        flaggedSessions,
        baseIntervalsDays,
        nextIndex,
        seed,
        assignedRounds,
        model,
      );
    }

    // Legacy pseudo-SM-2
    final ease = _easeFor(
      flaggedSessions,
      baseIntervalsDays,
      assignedRounds: assignedRounds,
    );
    final scaled = seed * ease;
    final floor = math.max(1.0, seed * minIntervalScale);
    final ceiling = math.max(floor, seed * maxIntervalScale);
    final clamped = scaled.clamp(floor, ceiling).roundToDouble();

    return AdaptiveInterval(
      intervalDays: math.max(1, clamped.round()),
      easeFactor: ease,
      source: _sourceFor(
        flaggedSessions,
        baseIntervalsDays,
        assignedRounds: assignedRounds,
      ),
    );
  }

  /// The interval a replayed state already owns, clamped to the user's seed.
  ///
  /// `repeat(state, good)` is deliberately not used to project it: the replay
  /// leaves `elapsedDays` at 0, so the same-day branch would stretch every
  /// interval, and it would price a grade the user has not given yet.
  AdaptiveInterval _intervalFromState({
    required FSRS model,
    required FSRSState state,
    required int seed,
  }) {
    final safeSeed = math.max(1, seed);
    // Product paths sanitize the preset before it gets here, but this is a
    // pure public service: a direct caller can pass NaN/Infinity, which
    // `double.clamp` would pass through and `.round()` would throw on.
    final retention = targetRetention.isFinite
        ? targetRetention.clamp(0.01, 0.99)
        : defaultTargetRetention;
    final projected = model.getInterval(state, targetRetention: retention);
    final lo = (safeSeed * minIntervalScale).round();
    final hi = (safeSeed * maxIntervalScale).round();
    final interval = math.max(1, math.min(hi, math.max(lo, projected)));
    final ease =
        (state.stability / safeSeed).clamp(minEase, maxEase).toDouble();
    return AdaptiveInterval(
      intervalDays: interval,
      easeFactor: ease,
      source: AdaptiveIntervalSource.rated,
      unclampedIntervalDays: projected,
      baseIntervalDays: safeSeed,
    );
  }

  /// Every interval for one lesson's ordered history, in one pass.
  ///
  /// [ReviewScheduleService.buildSchedule] used to call [nextInterval] once per
  /// session with a fresh sublist of the prefix; each call replayed the lesson's
  /// whole rated history, so a lesson with 140 reviews replayed roughly ten
  /// thousand of them (measured: 516 ms for 1,667 flagged sessions). This walks
  /// the history once and emits the same values, index by index - pinned against
  /// the per-prefix call in `test/adaptive_memory_batch_test.dart`.
  ///
  /// The legacy (no-FSRS) mode and the first-rated-sessions fallback still go
  /// through [nextInterval], because their ease reads the last few ratings and
  /// gaps positionally; a second implementation of those rules is exactly the
  /// kind of drift this file's doc comments warn about.
  List<AdaptiveInterval> intervalsForHistory({
    required List<ReviewSession> flaggedSessions,
    required List<int> baseIntervalsDays,
    required List<int> rounds,
    int? lessonId,
  }) {
    if (flaggedSessions.isEmpty) return const [];
    final seeds =
        baseIntervalsDays.isEmpty ? const <int>[1] : baseIntervalsDays;
    final model = (lessonId == null ? null : fsrsByLesson?[lessonId]) ?? fsrs;
    final intervals = <AdaptiveInterval>[];

    if (model == null) {
      for (var index = 0; index < flaggedSessions.length; index++) {
        intervals.add(
          nextInterval(
            flaggedSessions: flaggedSessions.sublist(0, index + 1),
            baseIntervalsDays: seeds,
            nextIndex: rounds[index] - 1,
            assignedRounds: rounds.sublist(0, index + 1),
            lessonId: lessonId,
          ),
        );
      }
      return intervals;
    }

    var state = model.initState();
    DateTime? previousEnd;
    var ratedCount = 0;
    for (var index = 0; index < flaggedSessions.length; index++) {
      final session = flaggedSessions[index];
      final end = DateTime.tryParse(session.endTime);
      final quality = session.quality;

      // The per-prefix call quotes index i from the prefix that already
      // contains session i, so the replay is advanced before the interval is
      // read. Only rated sessions enter the replay, and only they move the gap
      // axis - exactly like [_nextIntervalFSRS].
      if (quality != null && quality >= 0 && quality <= 3) {
        if (previousEnd != null && end != null) {
          state = state.copyWith(
            elapsedDays: fsrsGapDays(previousEnd: previousEnd, nextEnd: end),
          );
        }
        state = model.repeat(state, FSRSGrade.fromQuality(quality)!).state;
        ratedCount++;
        if (end != null) previousEnd = end;
      }

      final seed = seeds[(rounds[index] - 1).clamp(0, seeds.length - 1)];
      if (ratedCount >= 2) {
        intervals.add(
          _intervalFromState(model: model, state: state, seed: seed),
        );
      } else {
        intervals.add(
          nextInterval(
            flaggedSessions: flaggedSessions.sublist(0, index + 1),
            baseIntervalsDays: seeds,
            nextIndex: rounds[index] - 1,
            assignedRounds: rounds.sublist(0, index + 1),
            lessonId: lessonId,
          ),
        );
      }
    }
    return intervals;
  }

  AdaptiveInterval _nextIntervalFSRS(
    List<ReviewSession> flaggedSessions,
    List<int> baseIntervalsDays,
    int nextIndex,
    int seed,
    List<int>? assignedRounds,
    FSRS model,
  ) {
    // FSRS path: replay the rated sessions with their real elapsed gaps so
    // the curve sees time, not just order. Unrated or out-of-range sessions
    // stay out of the replay (they cannot grade recall); with fewer than
    // two rated sessions the history is too thin and we fall back to legacy.
    // Every gap comes from [fsrsGapDays], the one contract the scheduler,
    // the stats pass, the recommender and the calibration fit all share:
    // completion to completion, the axis the queue's due dates advance by.
    final safeSeed = math.max(1, seed);
    final ratedSessions = flaggedSessions
        .where(
          (s) => s.quality != null && s.quality! >= 0 && s.quality! <= 3,
        )
        .toList();

    if (ratedSessions.length >= 2) {
      var state = model.initState();
      DateTime? prevEnd;
      for (final session in ratedSessions) {
        final end = DateTime.tryParse(session.endTime);
        final last = prevEnd;
        if (last != null && end != null) {
          state = state.copyWith(
            elapsedDays: fsrsGapDays(previousEnd: last, nextEnd: end),
          );
        }
        final grade = FSRSGrade.fromQuality(session.quality)!;
        state = model.repeat(state, grade).state;
        if (end != null) prevEnd = end;
      }

      // Quote the interval the replayed state already owns: the next review
      // is due when the current stability decays to the target retention.
      return _intervalFromState(
        model: model,
        state: state,
        seed: safeSeed,
      );
    }

    // Not enough ratings - fall back to legacy
    final ease = _easeFor(
      flaggedSessions,
      baseIntervalsDays,
      assignedRounds: assignedRounds,
    );
    final scaled = safeSeed * ease;
    final floor = math.max(1.0, safeSeed * minIntervalScale);
    final ceiling = math.max(floor, safeSeed * maxIntervalScale);
    final clamped = scaled.clamp(floor, ceiling).roundToDouble();

    return AdaptiveInterval(
      intervalDays: math.max(1, clamped.round()),
      easeFactor: ease,
      source: _sourceFor(
        flaggedSessions,
        baseIntervalsDays,
        assignedRounds: assignedRounds,
      ),
    );
  }

  double _easeFor(
    List<ReviewSession> sessions,
    List<int> seeds, {
    List<int>? assignedRounds,
  }) {
    final ratedCount = sessions.where((s) => s.quality != null).length;
    if (ratedCount >= 2) return _easeFromRatings(sessions);
    final implied = _easeFromGaps(
      sessions,
      seeds,
      assignedRounds: assignedRounds,
    );
    if (implied != null) return implied;
    return 1.0;
  }

  AdaptiveIntervalSource _sourceFor(
    List<ReviewSession> sessions,
    List<int> seeds, {
    List<int>? assignedRounds,
  }) {
    final ratedCount = sessions.where((s) => s.quality != null).length;
    if (ratedCount >= 2) return AdaptiveIntervalSource.rated;
    if (_usableGaps(
      sessions,
      seeds,
      assignedRounds: assignedRounds,
    ).isNotEmpty) {
      return AdaptiveIntervalSource.implied;
    }
    return AdaptiveIntervalSource.baseInterval;
  }

  /// Geometric-mean multiplier over the most recent ratings, clamped. With
  /// fewer than two ratings the caller never reaches this method - a single
  /// rating is too noisy to move the interval on its own.
  double _easeFromRatings(List<ReviewSession> sessions) {
    final rated =
        sessions.where((s) => s.quality != null).toList(growable: false);
    final window = rated.length > _recentRatingsWindow
        ? rated.sublist(rated.length - _recentRatingsWindow)
        : rated;
    var product = 1.0;
    for (final session in window) {
      product *= switch (session.quality) {
        qualityEasy => _easeEasyMultiplier,
        qualityForgot => _easeForgotMultiplier,
        _ => _easeNormalMultiplier,
      };
    }
    final factor = math.pow(product, 1.0 / window.length).toDouble();
    return factor.clamp(minEase, maxEase);
  }

  /// Implied ease from the real gaps between consecutive reviews versus the
  /// base interval each gap was aiming at (the interval indexed by the
  /// earlier session's round). Returns null when there is no usable gap.
  ///
  /// [baseIntervalsDays] anchors each gap: gap i sits between round i-1 and
  /// round i, and round i-1's interval is what the schedule promised for it.
  double? _easeFromGaps(
    List<ReviewSession> sessions,
    List<int> baseIntervalsDays, {
    List<int>? assignedRounds,
  }) {
    final gaps = _usableGaps(
      sessions,
      baseIntervalsDays,
      assignedRounds: assignedRounds,
    );
    if (gaps.isEmpty) return null;

    final window = gaps.length > _recentGapsWindow
        ? gaps.sublist(gaps.length - _recentGapsWindow)
        : gaps;
    var product = 1.0;
    for (final gap in window) {
      product *= gap.ratio;
    }
    final meanRatio = math.pow(product, 1.0 / window.length).toDouble();
    // Dampen: half the deviation from 1.0. Real behaviour drifts for reasons
    // the model cannot see (exam weeks, holidays); a full-strength reaction
    // overcorrects.
    final factor = 1.0 + ((meanRatio - 1.0) * 0.5);
    return factor.clamp(minEase, maxEase);
  }

  /// Real day gaps between consecutive flagged sessions, each paired with the
  /// base interval that was in force (indexed by the earlier session's chain
  /// link from [assignChainRounds]). Gaps of 0 days (two sessions the same
  /// day) say nothing about retention and are skipped; sessions with
  /// unparseable end times too.
  List<_Gap> _usableGaps(
    List<ReviewSession> sessions,
    List<int> seeds, {
    List<int>? assignedRounds,
  }) {
    // A caller-supplied alignment must match 1:1; a stale slice is worse
    // than recomputing, so a mismatch falls back to the shared rule.
    final rounds =
        assignedRounds != null && assignedRounds.length == sessions.length
            ? assignedRounds
            : assignChainRounds(sessions);
    final gaps = <_Gap>[];
    for (var i = 1; i < sessions.length; i++) {
      final previousEnd = DateTime.tryParse(sessions[i - 1].endTime);
      final currentEnd = DateTime.tryParse(sessions[i].endTime);
      if (previousEnd == null || currentEnd == null) continue;
      final days = currentEnd.difference(previousEnd).inDays;
      if (days <= 0) continue;
      // The earlier session's own chain link is the target the schedule
      // promised for surviving that gap - not its position in the list.
      final targetIndex = (rounds[i - 1] - 1).clamp(0, seeds.length - 1);
      gaps.add(_Gap(days: days, targetDays: seeds[targetIndex]));
    }
    return gaps;
  }
}

/// One observed gap between consecutive reviews, judged against the interval
/// the schedule would have aimed at for that round.
class _Gap {
  const _Gap({required this.days, required this.targetDays});

  final int days;
  final int targetDays;

  /// Ratio of the observed gap to the target interval. A non-positive target
  /// (a malformed seed list) is treated as a neutral 1.0 instead of dividing
  /// by zero.
  double get ratio => targetDays <= 0 ? 1.0 : days / targetDays;
}
