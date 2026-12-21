// Smart "What to Study Next" recommendation engine.
//
// Combines multiple signals into a ranked list of lessons with explanations.
// Pure Dart, configurable weights, explainable output.

import '../../../shared/models/lesson.dart';
import '../../../shared/models/session_digest.dart';
import '../../../shared/models/statistics.dart';
import '../../../shared/models/review_session.dart';
import '../models/range_stats.dart';
import './analytics_service.dart';
import '../../review/services/adaptive_memory_service.dart';
import '../../review/services/fsrs.dart';
import '../../review/services/fsrs_replay.dart';

/// User persona affecting recommendation weights.
enum StudyPersona {
  /// Prioritizes streak continuity, daily habit
  consistencySeeker,

  /// Prioritizes due lessons, clearing backlog
  goalOriented,

  /// Balanced across all signals
  balanced,

  /// Prioritizes weak/neglected lessons
  catchUp,
}

/// Weight configuration for recommendation signals.
class RecommenderWeights {
  const RecommenderWeights({
    this.retentionUrgency = 0.35,
    this.balanceNeglect = 0.20,
    this.dueSoon = 0.30,
    this.streakContinuity = 0.15,
  });

  final double retentionUrgency; // From AnalyticsService (forgetting risk)
  final double
      balanceNeglect; // From AnalyticsService (balance recommendations)
  final double dueSoon; // From AdaptiveMemoryService/FSRS (due today)
  final double streakContinuity; // Lessons that extend current streak

  // Persona presets, and the cap is the config surface: the four live
  // weights sum to exactly 1.0 by the literals themselves, and
  // streakContinuity never exceeds 0.20 anywhere - a lesson must not keep
  // ranking on being already studied. The slot the dead goal signal used to
  // hold is gone outright, and the freed mass went to dueSoon and
  // retentionUrgency. Each persona keeps its character: consistencySeeker is
  // still the most streak-tilted, catchUp the most retention-heavy,
  // goalOriented the most due-heavy.
  static RecommenderWeights forPersona(StudyPersona persona) =>
      switch (persona) {
        StudyPersona.consistencySeeker => const RecommenderWeights(
            retentionUrgency: 0.30,
            balanceNeglect: 0.15,
            dueSoon: 0.35,
            streakContinuity: 0.20,
          ),
        StudyPersona.goalOriented => const RecommenderWeights(
            retentionUrgency: 0.30,
            balanceNeglect: 0.15,
            dueSoon: 0.45,
            streakContinuity: 0.10,
          ),
        StudyPersona.catchUp => const RecommenderWeights(
            retentionUrgency: 0.45,
            balanceNeglect: 0.25,
            dueSoon: 0.20,
            streakContinuity: 0.10,
          ),
        StudyPersona.balanced => const RecommenderWeights(),
      };

  /// Normalize weights to sum to 1.0
  RecommenderWeights normalized() {
    final sum = retentionUrgency + balanceNeglect + dueSoon + streakContinuity;
    if (sum == 0) return const RecommenderWeights();
    return RecommenderWeights(
      retentionUrgency: retentionUrgency / sum,
      balanceNeglect: balanceNeglect / sum,
      dueSoon: dueSoon / sum,
      streakContinuity: streakContinuity / sum,
    );
  }
}

/// A single lesson recommendation with full explanation.
class SmartRecommendation {
  const SmartRecommendation({
    required this.lesson,
    required this.score,
    required this.signals,
    required this.primaryReason,
    required this.explanation,
    this.confidence = 1.0,
    this.feedbackPenalty = 0.0,
  });

  final Lesson lesson;
  final double score; // Composite, after the feedback deduction.
  final Map<String, double> signals; // Individual signal scores

  /// The bounded local dismiss penalty in `[0, 1]` subtracted from this
  /// lesson's composite score (see [SmartRecommender.feedbackWeight]).
  final double feedbackPenalty;

  /// The signal that decided this lesson's rank, see
  /// `SmartRecommender._primarySignal`.
  final String primaryReason;
  final String explanation; // Human-readable Persian
  final double confidence; // How confident we are (0-1)

  @override
  String toString() =>
      'SmartRecommendation(${lesson.name}, score=${score.toStringAsFixed(2)}, reason=$primaryReason)';
}

/// Smart recommendation engine.
class SmartRecommender {
  SmartRecommender({
    this.persona = StudyPersona.balanced,
    this.fsrs,
    this.fsrsByLesson,
    this.adaptiveMemory,
  }) : _weights = RecommenderWeights.forPersona(persona).normalized();

  final StudyPersona persona;
  final RecommenderWeights _weights;
  final FSRS? fsrs;

  /// Lessons that verified their own curve, keyed by lesson id. A lesson
  /// present here replays its own history through that model; every other
  /// lesson keeps [fsrs]. Filled by the same calibration pass that feeds the
  /// review queue, so the queue and this ranking cannot disagree.
  final Map<int, FSRS>? fsrsByLesson;
  final AdaptiveMemoryService? adaptiveMemory;

  /// Below this many graded reviews a lesson's graded replay has nothing to
  /// say and the grade-blind digest replay runs instead. Mirrors
  /// `AnalyticsService.minRatedSessionsForFsrs` and the rule
  /// `AdaptiveMemoryService` applies to the same history.
  static const int _minRatedSessionsForFsrs = 2;

  /// Generate ranked recommendations for what to study next.
  ///
  /// [ratedSessions] are the flagged sessions with the recall grade the user
  /// recorded (quality 0-2). Digests carry no grade, so without these a
  /// lesson's due signal must assume every past review was recalled "good";
  /// with them the replay uses the real grades.
  ///
  /// [feedbackPenalties] maps lesson ids to a `[0, 1]` penalty from the local
  /// recommendation log: a lesson the learner dismissed recently is demoted
  /// by at most [feedbackWeight]. The map is optional and empty by default,
  /// so a caller without the log gets exactly the four-signal ranking.
  ///
  /// Returns up to [maxResults] lessons, most recommended first.
  List<SmartRecommendation> recommend({
    required List<Lesson> lessons,
    required List<SessionDigest> sessions,
    required List<DailyActivity> dailyActivity,
    required RangeStats rangeStats,
    required AnalyticsInsights insights,
    required List<int> baseIntervalsDays,
    List<ReviewSession>? ratedSessions,
    Map<int, double>? retentionSignals,
    Map<int, double>? balanceSignals,
    Map<int, double>? feedbackPenalties,
    int maxResults = 5,
    DateTime? now,
  }) {
    final reference = now ?? DateTime.now();
    final ratedByLesson = _groupRatedByLesson(ratedSessions);

    // Build signals for each lesson
    final lessonSignals = <int, _LessonSignals>{};

    // 1. Retention urgency. AnalyticsService passes the full per-lesson map
    // when it has one; direct callers that only have the capped insights
    // list keep the original fallback.
    final retentionByLesson =
        retentionSignals ?? _buildRetentionSignals(insights);
    for (final e in retentionByLesson.entries) {
      lessonSignals.putIfAbsent(e.key, () => _LessonSignals()).retention =
          e.value;
    }

    // 2. Balance neglect, same contract as retention above.
    final balanceByLesson = balanceSignals ?? _buildBalanceSignals(insights);
    for (final e in balanceByLesson.entries) {
      lessonSignals.putIfAbsent(e.key, () => _LessonSignals()).balance =
          e.value;
    }

    // 3. Due soon (from FSRS/AdaptiveMemoryService)
    final dueSignals = _buildDueSignals(
      lessons,
      sessions,
      baseIntervalsDays,
      reference,
      ratedByLesson: ratedByLesson,
    );
    for (final e in dueSignals.entries) {
      lessonSignals.putIfAbsent(e.key, () => _LessonSignals()).dueSoon =
          e.value;
    }

    // 4. Streak continuity (lessons studied in current streak)
    final streakSignals =
        _buildStreakSignals(dailyActivity, lessons, sessions, reference);
    for (final e in streakSignals.entries) {
      lessonSignals.putIfAbsent(e.key, () => _LessonSignals()).streak = e.value;
    }

    // Score every lesson, rank them, then explain each one against the lesson
    // it actually beat - explaining needs the final order, so the reason is
    // built after the sort rather than while scoring.
    final scored = <({Lesson lesson, double score, _LessonSignals signals})>[];
    for (final lesson in lessons) {
      final signals = lessonSignals[lesson.lessonId!] ?? _LessonSignals();
      signals.feedback =
          (feedbackPenalties?[lesson.lessonId!] ?? 0.0).clamp(0.0, 1.0);
      final score = _computeScore(signals);
      if (score <= 0) continue;
      scored.add((lesson: lesson, score: score, signals: signals));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));

    final recommendations = <SmartRecommendation>[];
    for (var i = 0; i < scored.length; i++) {
      final entry = scored[i];
      final next = i + 1 < scored.length ? scored[i + 1].signals : null;
      final reason = _primarySignal(entry.signals, next);
      recommendations.add(
        SmartRecommendation(
          lesson: entry.lesson,
          score: entry.score,
          signals: {
            'retention': entry.signals.retention,
            'balance': entry.signals.balance,
            'dueSoon': entry.signals.dueSoon,
            'streak': entry.signals.streak,
            'feedback': entry.signals.feedback,
          },
          primaryReason: reason.signal,
          explanation: _buildExplanation(entry.signals, reason),
          confidence: _confidence(entry.signals),
          feedbackPenalty: entry.signals.feedback,
        ),
      );
    }

    return recommendations.take(maxResults).toList();
  }

  /// The largest amount a full-strength dismiss penalty can subtract from a
  /// composite score. Judgement, not a fitted constant: it is big enough to
  /// change the order of nearby lessons and too small to hide a lesson that
  /// still has a strong signal (a lesson can be dismissed for a day, never
  /// silenced forever by the log).
  static const double feedbackWeight = 0.25;

  double _computeScore(_LessonSignals s) {
    return _weights.retentionUrgency * s.retention +
        _weights.balanceNeglect * s.balance +
        _weights.dueSoon * s.dueSoon +
        _weights.streakContinuity * s.streak -
        feedbackWeight * s.feedback;
  }

  /// What each signal contributes to [s]'s score, in the same weights
  /// [_computeScore] sums - so a reason read off this map is a reason the
  /// score was actually made of, unlike a raw signal threshold.
  Map<String, double> _contributions(_LessonSignals s) => {
        'retention': s.retention * _weights.retentionUrgency,
        'balance': s.balance * _weights.balanceNeglect,
        'dueSoon': s.dueSoon * _weights.dueSoon,
        'streak': s.streak * _weights.streakContinuity,
      };

  /// The raw, unweighted value behind a signal key (0 for an unknown one).
  double _rawSignal(_LessonSignals s, String key) => switch (key) {
        'retention' => s.retention,
        'balance' => s.balance,
        'dueSoon' => s.dueSoon,
        'streak' => s.streak,
        _ => 0.0,
      };

  /// Why this lesson ranked where it did.
  ///
  /// [next] is the lesson ranked immediately below it (null for the last
  /// one). The signal chosen is the largest weighted *margin* over [next] -
  /// the part of the score the two lessons do not share, meaning the part that
  /// decided the order between them - and `decisive` is true for that pick so
  /// the caller can phrase it as a comparison instead of as an absolute claim.
  /// A margin counts only when the signal itself differs by more than
  /// [_decisiveMargin]; a hair's difference in a 0-1 signal is a rounding
  /// artefact of the scoring, not a reason to show a user. When there is no
  /// next lesson, or no margin clears that bar (the two are effectively tied),
  /// the pick falls back to the largest weighted contribution with `decisive`
  /// false.
  ///
  /// Ties inside each scan keep the earliest key in `_contributions` order
  /// (retention, balance, dueSoon, streak), so the same ranking always
  /// explains itself the same way.
  ({String signal, bool decisive}) _primarySignal(
    _LessonSignals s,
    _LessonSignals? next,
  ) {
    final mine = _contributions(s);
    if (next != null) {
      final theirs = _contributions(next);
      var best = 'retention';
      var bestMargin = 0.0;
      for (final entry in mine.entries) {
        final rawMargin =
            _rawSignal(s, entry.key) - _rawSignal(next, entry.key);
        if (rawMargin < _decisiveMargin) continue;
        final margin = entry.value - (theirs[entry.key] ?? 0.0);
        if (margin > bestMargin) {
          bestMargin = margin;
          best = entry.key;
        }
      }
      if (bestMargin > 0) return (signal: best, decisive: true);
    }

    var top = 'retention';
    var topValue = 0.0;
    for (final entry in mine.entries) {
      if (entry.value > topValue) {
        topValue = entry.value;
        top = entry.key;
      }
    }
    return (signal: top, decisive: false);
  }

  double _confidence(_LessonSignals s) {
    final vals = [s.retention, s.balance, s.dueSoon, s.streak];
    final nonZero = vals.where((v) => v > 0).length;
    return (nonZero / 4.0).clamp(0.3, 1.0);
  }

  /// The sentence the stats card shows: why this lesson, then what else is
  /// strong about it.
  ///
  /// The first clause is the signal that decided the rank. It is phrased as a
  /// comparison when the pick won on its margin over the next lesson (the
  /// margin is what justifies it, not the signal's own size), by strength when
  /// the signal is genuinely strong, and softly when there was nothing to
  /// compare against at all. The «دلایل:» clause lists only the remaining
  /// signals that are strong in absolute terms - the threshold the labels were
  /// written for - so the list cannot overclaim, and the clause is dropped
  /// entirely when there are none (it used to render as a dangling «دلایل:»).
  String _buildExplanation(
    _LessonSignals signals,
    ({String signal, bool decisive}) reason,
  ) {
    final others = _contributions(signals)
        .entries
        .where(
          (e) =>
              e.key != reason.signal &&
              _rawSignal(signals, e.key) > _strongSignal,
        )
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final headline = _headline(signals, reason);
    if (others.isEmpty) return headline;
    final parts = [for (final e in others) _strongLabel[e.key]!];
    return '$headline. دلایل: ${parts.join('، ')}';
  }

  /// Above this, a signal is strong enough for the labels that claim it
  /// outright - the threshold these strings were written against.
  static const double _strongSignal = 0.3;

  /// How far two lessons must differ on a signal's own 0-1 scale before that
  /// difference is presented as the reason one outranks the other. Like
  /// [_strongSignal], this is a judgement about what is worth telling a user,
  /// not a fitted constant.
  static const double _decisiveMargin = 0.05;

  String _headline(
    _LessonSignals signals,
    ({String signal, bool decisive}) reason,
  ) {
    if (_rawSignal(signals, reason.signal) > _strongSignal) {
      return _strongHeadline[reason.signal]!;
    }
    return reason.decisive
        ? _comparativeHeadline[reason.signal]!
        : _softHeadline[reason.signal]!;
  }

  /// Strong signal, claimed outright.
  static const Map<String, String> _strongHeadline = {
    'retention': 'این درس در خطر فراموشی است',
    'balance': 'این هفته به این درس کمتر وقت داده شده',
    'dueSoon': 'مرور این درس به موعد رسیده',
    'streak': 'مطالعه این درس رکورد روزانه‌تان را حفظ می‌کند',
  };

  /// Won on its margin over the next lesson, so the comparison is the claim.
  static const Map<String, String> _comparativeHeadline = {
    'retention': 'این درس نسبت به بقیه بیشتر در معرض فراموشی است',
    'balance': 'این درس نسبت به بقیه کمتر دیده شده',
    'dueSoon': 'مرور این درس نسبت به بقیه عقب‌تر افتاده',
    'streak': 'این درس بیشتر از بقیه رکورد روزانه‌تان را حفظ می‌کند',
  };

  /// Nothing to compare against (last place, or a tie): state the signal at
  /// its own size, without claiming it is the strongest.
  static const Map<String, String> _softHeadline = {
    'retention': 'کمی افت حافظه در این درس دیده می‌شود',
    'balance': 'این درس این هفته کمتر دیده شده',
    'dueSoon': 'کمی از موعد مرور این درس گذشته',
    'streak': 'این درس در حفظ رکورد روزانه‌تان نقش دارد',
  };

  /// Short form of a strong signal, for the «دلایل:» list.
  static const Map<String, String> _strongLabel = {
    'retention': 'فراموشی بالا',
    'balance': 'از نظر تعادل ضعیف',
    'dueSoon': 'به موعد نزدیک',
    'streak': 'رکورد را ادامه می‌دهد',
  };

  /// The per-lesson forgetting score this ranking's due signal is built from:
  /// `1 - retrievability` under the lesson's own fitted model (or [fsrs] for
  /// a lesson without one), or the spent share of the adaptive interval when
  /// no FSRS state can be reconstructed. Zero means "nothing is owed".
  ///
  /// Exposed as one owner so the review queue can order by the same evidence
  /// (`queue_risk_order.dart`) instead of re-deriving it, while the ranking
  /// itself is untouched and still consumes the map through [recommend].
  Map<int, double> forgettingRiskByLesson({
    required List<Lesson> lessons,
    required List<SessionDigest> sessions,
    required List<int> baseIntervalsDays,
    List<ReviewSession>? ratedSessions,
    DateTime? now,
  }) {
    return _buildDueSignals(
      lessons,
      sessions,
      baseIntervalsDays,
      now ?? DateTime.now(),
      ratedByLesson: _groupRatedByLesson(ratedSessions),
    );
  }

  Map<int, double> _buildRetentionSignals(AnalyticsInsights insights) {
    final result = <int, double>{};
    for (final rec in insights.recommendations) {
      if (rec.reason == RecommendationReason.forgetting) {
        // urgency: critical=1.0, moderate=0.6
        final urgency = rec.urgency == RetentionUrgency.critical ? 1.0 : 0.6;
        result[rec.lessonId] = urgency;
      }
    }
    return result;
  }

  Map<int, double> _buildBalanceSignals(AnalyticsInsights insights) {
    final result = <int, double>{};
    for (final rec in insights.recommendations) {
      if (rec.reason == RecommendationReason.balance) {
        result[rec.lessonId] =
            1.0; // balance recommendations are equally important
      }
    }
    return result;
  }

  Map<int, double> _buildDueSignals(
    List<Lesson> lessons,
    List<SessionDigest> sessions,
    List<int> baseIntervalsDays,
    DateTime reference, {
    required Map<int, List<ReviewSession>> ratedByLesson,
  }) {
    final result = <int, double>{};

    // Group sessions by lesson
    final sessionsByLesson = <int, List<SessionDigest>>{};
    for (final s in sessions) {
      sessionsByLesson.putIfAbsent(s.lessonId, () => []).add(s);
    }

    for (final lesson in lessons) {
      final lessonSessions = sessionsByLesson[lesson.lessonId!] ?? [];
      final flagged = lessonSessions
          .where(
            (s) => s.durationSeconds > 0 && s.countsAsReview != false,
          )
          .toList()
        ..sort((a, b) => a.completionTime.compareTo(b.completionTime));

      double dueScore = 0.0;

      final model = fsrsByLesson?[lesson.lessonId!] ?? fsrs;
      if (model != null) {
        // Prefer the grades the user actually recorded. The digest-only
        // replay has to assume every past review was recalled "good", which
        // is what keeps stability high after a review the user marked
        // "forgot"; a lesson with too little graded history keeps that
        // assumption. Lower retrievability means more due.
        final state = _buildFSRSState(
              model,
              _ratedSteps(ratedByLesson[lesson.lessonId!]),
              reference,
            ) ??
            _buildFSRSState(
              model,
              [
                for (final s in flagged)
                  (
                    start: s.startedAt,
                    // Prefer the recorded wall-clock end (which includes
                    // pauses), with a duration-derived fallback only for
                    // callers that construct incomplete digests.
                    end: s.completionTime,
                    grade: FSRSGrade.good,
                  ),
              ],
              reference,
            );
        if (state != null) {
          final r = model.getRetrievability(state, state.elapsedDays);
          dueScore = (1 - r).clamp(0.0, 1.0).toDouble();
        }
      } else if (adaptiveMemory != null) {
        // Fallback to adaptive memory service. Attach the recorded grades to
        // the digests by start instant, otherwise the service's rated path is
        // unreachable and it can only re-derive an interval from the gaps.
        final qualityByStart = <int, int>{};
        for (final s
            in ratedByLesson[lesson.lessonId!] ?? const <ReviewSession>[]) {
          final start = DateTime.tryParse(s.startTime);
          if (start == null) continue;
          qualityByStart[start.millisecondsSinceEpoch] = s.quality!;
        }
        final interval = adaptiveMemory!.nextInterval(
          flaggedSessions: flagged.map((s) {
            final end = s.completionTime;
            return ReviewSession(
              lessonId: lesson.lessonId!,
              startTime: s.startedAt.toIso8601String(),
              endTime: end.toIso8601String(),
              durationSeconds: s.durationSeconds,
              countsAsReview: true,
              quality: qualityByStart[s.startedAt.millisecondsSinceEpoch],
              createdAt: DateTime.now().toIso8601String(),
            );
          }).toList(),
          baseIntervalsDays: baseIntervalsDays,
          nextIndex: flagged.length,
        );
        // The share of the interval already spent: waiting 25 of 30 days is
        // nearly due, a review finished today owes nothing, and once the
        // wait reaches the interval the score saturates at 1.0 on its own -
        // so the old small-interval special case has nothing left to do.
        // No flagged history means nothing has elapsed yet.
        if (flagged.isEmpty) {
          dueScore = 0.0;
        } else {
          final lastEnd = flagged.last.completionTime;
          dueScore =
              (reference.difference(lastEnd).inDays / interval.intervalDays)
                  .clamp(0.0, 1.0)
                  .toDouble();
        }
      } else {
        // Simple heuristic: days since last review vs base interval
        if (flagged.isNotEmpty) {
          final last = flagged.last;
          final lastEnd = last.completionTime;
          final daysSince = reference.difference(lastEnd).inDays;
          final target =
              baseIntervalsDays.isNotEmpty ? baseIntervalsDays[0] : 7;
          dueScore = (daysSince / target).clamp(0.0, 1.0);
        }
      }

      result[lesson.lessonId!] = dueScore.clamp(0.0, 1.0);
    }

    return result;
  }

  /// Replays a lesson's review steps through FSRS with the real elapsed gaps
  /// between them. The resulting state's elapsedDays is the days from the
  /// last step to [reference], so retrievability reflects today. Returns null
  /// when there is nothing to replay.
  ///
  /// The gaps come from [fsrsGapDays] / [fsrsDaysSinceReview] - completion to
  /// completion, and [reference] minus the last completion - the same contract
  /// `AnalyticsService._fsrsRetention` and the queue's due dates use.
  FSRSState? _buildFSRSState(
    FSRS model,
    List<({DateTime start, DateTime end, FSRSGrade grade})> steps,
    DateTime reference,
  ) {
    if (steps.isEmpty) return null;
    var state = model.initState();
    DateTime? prevEnd;
    for (final step in steps) {
      final last = prevEnd;
      if (last != null) {
        state = state.copyWith(
          elapsedDays: fsrsGapDays(previousEnd: last, nextEnd: step.end),
        );
      }
      state = model.repeat(state, step.grade).state;
      prevEnd = step.end;
    }
    return state.copyWith(
      elapsedDays: fsrsDaysSinceReview(
        endedAt: steps.last.end,
        now: reference,
      ),
    );
  }

  /// The lesson's graded reviews as FSRS replay steps, oldest first, or empty
  /// when the lesson has fewer than [_minRatedSessionsForFsrs] of them - one
  /// rating is too noisy to move the model.
  ///
  /// Each step carries the session's start *and* end: the start orders the
  /// chain, the end anchors the wait (see [fsrsGapDays]). The elapsed time
  /// runs from the last *graded* review, mirroring
  /// `AnalyticsService._fsrsRetention` so both the analytics pass and this
  /// ranking read the same history the same way.
  List<({DateTime start, DateTime end, FSRSGrade grade})> _ratedSteps(
    List<ReviewSession>? rated,
  ) {
    // Filter first, count after: the floor is about *usable* steps. A row
    // with an unparsable date or grade cannot anchor a wait, so two rated
    // rows with one bad date are thin history, not a one-step replay.
    final steps = <({DateTime start, DateTime end, FSRSGrade grade})>[];
    if (rated == null) return steps;
    for (final session in rated) {
      final start = DateTime.tryParse(session.startTime);
      final end = DateTime.tryParse(session.endTime);
      final grade = FSRSGrade.fromQuality(session.quality);
      if (start == null || end == null || grade == null) continue;
      steps.add((start: start, end: end, grade: grade));
    }
    if (steps.length < _minRatedSessionsForFsrs) return const [];
    return steps;
  }

  /// Groups the sessions the user actually graded (quality 0-2) by lesson,
  /// oldest first. A session without a usable grade cannot grade recall and
  /// stays out, exactly as in AdaptiveMemoryService.
  Map<int, List<ReviewSession>> _groupRatedByLesson(
    List<ReviewSession>? ratedSessions,
  ) {
    final byLesson = <int, List<ReviewSession>>{};
    if (ratedSessions == null) return byLesson;
    for (final session in ratedSessions) {
      final quality = session.quality;
      if (quality == null || quality < 0 || quality > 3) continue;
      byLesson
          .putIfAbsent(session.lessonId, () => <ReviewSession>[])
          .add(session);
    }
    for (final list in byLesson.values) {
      list.sort((a, b) {
        final at = DateTime.tryParse(a.startTime);
        final bt = DateTime.tryParse(b.startTime);
        if (at == null || bt == null) return 0;
        return at.compareTo(bt);
      });
    }
    return byLesson;
  }

  Map<int, double> _buildStreakSignals(
    List<DailyActivity> dailyActivity,
    List<Lesson> lessons,
    List<SessionDigest> sessions,
    DateTime reference,
  ) {
    final result = <int, double>{};
    final activeDays = dailyActivity.where((d) => d.totalSeconds > 0).toList()
      ..sort((a, b) => b.date.compareTo(a.date)); // newest first

    // Current streak in calendar days. An empty today does not reset a live
    // streak (same grace as AnalyticsService._calculateStreak): matching
    // compares dates, never instants, so a time-bearing reference works.
    final today = DateTime(reference.year, reference.month, reference.day);
    var cursor = today;
    if (activeDays.isNotEmpty && activeDays.first.date != today) {
      cursor = today.subtract(const Duration(days: 1));
    }
    int streak = 0;
    for (final day in activeDays) {
      if (day.date == cursor) {
        streak++;
        cursor = cursor.subtract(const Duration(days: 1));
      } else {
        break;
      }
    }

    // Lessons studied during current streak get bonus
    final streakDates = activeDays.take(streak).map((d) => d.date).toSet();
    for (final lesson in lessons) {
      final lessonSessions =
          sessions.where((s) => s.lessonId == lesson.lessonId).toList();
      int streakSessions = 0;
      for (final s in lessonSessions) {
        if (streakDates.contains(
          DateTime(s.startedAt.year, s.startedAt.month, s.startedAt.day),
        )) {
          streakSessions++;
        }
      }
      result[lesson.lessonId!] =
          (streakSessions / (streak + 1)).clamp(0.0, 1.0);
    }

    return result;
  }
}

/// Internal signal holder for one lesson.
class _LessonSignals {
  double retention = 0.0;
  double balance = 0.0;
  double dueSoon = 0.0;
  double streak = 0.0;
  double feedback = 0.0;
}
