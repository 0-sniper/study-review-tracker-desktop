import 'dart:math' as math;

import '../../../core/formatting/fa_format.dart';
import '../../../shared/models/lesson.dart';
import '../../../shared/models/review_session.dart';
import '../../../shared/models/session_digest.dart';
import '../../../shared/models/statistics.dart';
import '../models/range_stats.dart';
import '../../review/services/adaptive_memory_service.dart';
import './anomaly_detector.dart';
import './burnout_predictor.dart';
import './study_archetype_service.dart';
import '../../review/services/fsrs_replay.dart';
import './smart_recommender.dart';
import '../../review/services/fsrs.dart';

/// Thresholds and constants for analytics calculations.
class _AnalyticsConstants {
  const _AnalyticsConstants._();

  static const double efficiencyImprovementThreshold = 1.1;
  static const double efficiencyDeclineThreshold = 0.9;
  static const int minDaysForTrendAnalysis = 4;
  static const int secondsPerHour = 3600;
  static const int secondsPerMinute = 60;

  // --- Retention / recommendation model ---
  //
  // The **fallback** retention model: a simplified Ebbinghaus-style decay in
  // which each past review widens the assumed memory "half-life"
  // (stabilityDays). It now applies only to lessons without enough graded
  // history - when the caller supplies the recall grades this app does
  // collect, the estimate comes from FSRS instead: the same calibrated model
  // the review queue already schedules with, so the plan and the
  // recommendations cannot disagree about one lesson's memory state.
  //
  // stabilityDays = retentionBaseStabilityDays * (1 + sqrt(reviewCount))
  // retention     = exp(-daysSinceLastReview / stabilityDays)
  static const double retentionBaseStabilityDays = 2.0;

  /// Graded reviews a lesson needs before FSRS replaces the fallback above.
  /// Two, matching AdaptiveMemoryService: with less than that the replay has
  /// nothing to learn from, and both paths switch models at the same point.
  static const int minRatedSessionsForFsrs = 2;

  /// Below this estimated retention, a lesson is "at risk of being forgotten"
  /// - this is what forgettingRiskLessons now counts, replacing the old flat
  /// 7-day-since-last-review cutoff that could not tell a lesson reviewed 20
  /// times from one reviewed twice.
  static const double criticalRetentionThreshold = 0.35;

  /// Below this, a lesson is worth a gentle mention even if not yet critical.
  static const double moderateRetentionThreshold = 0.6;

  /// How many lessons the recommendation list surfaces at once - enough to
  /// act on, not so many it reads like a second history table. One slot is
  /// always reserved for a balance recommendation (see below) when one
  /// qualifies, so a forgetting-heavy week never crowds it out entirely.
  static const int maxRecommendations = 3;

  // --- Cross-lesson time-balance model ---
  //
  // Separate from retention: retention is about one lesson's own history,
  // balance is about whether recent attention across *all* lessons is
  // lopsided. A lesson can have perfectly fine retention (reviewed often
  // historically, so it decays slowly) while still having been almost
  // entirely ignored this week - retention alone would not catch that.
  static const int balanceWindowDays = 7;

  /// Below this much *total* recent study time across every lesson, there is
  /// not enough signal to call anything "imbalanced" - one short session
  /// should not trigger a balance warning.
  static const int balanceMinTotalSeconds = 20 * secondsPerMinute;

  /// A lesson with history is flagged as neglected this week if its share of
  /// recent study time falls at or below this fraction.
  static const double balanceNeglectedShareThreshold = 0.1;
}

/// Trend direction for study efficiency.
enum EfficiencyTrend { improving, declining, stable }

/// How urgently a lesson needs review, derived from [LessonRecommendation.retentionEstimate].
enum RetentionUrgency { critical, moderate }

/// Why a lesson was recommended - what to show and how to phrase it differs
/// by reason, even though both share the same [LessonRecommendation] shape
/// and the same ranked list in the UI.
enum RecommendationReason {
  /// This lesson's own estimated retention is low - see [RetentionUrgency].
  forgetting,

  /// Not about this lesson's own history - about recent attention being
  /// lopsided across lessons, with this one getting the smallest share.
  balance,
}

/// A single lesson-level recommendation: how well it is likely retained right
/// now, and a ready-to-show Persian sentence explaining why.
///
/// [retentionEstimate] is a 0-1 heuristic, not a measured probability -
/// treat it as a ranking signal (lower = more urgent), not a percentage to
/// quote back to the user. For a [RecommendationReason.balance] entry,
/// [urgency] is always [RetentionUrgency.moderate] and [retentionEstimate]
/// reflects that lesson's own retention (which may well be fine) rather than
/// the balance signal itself - the balance concern lives in [message].
class LessonRecommendation {
  const LessonRecommendation({
    required this.lessonId,
    required this.lessonName,
    required this.retentionEstimate,
    required this.daysSinceLastReview,
    required this.reviewCount,
    required this.urgency,
    required this.message,
    this.reason = RecommendationReason.forgetting,
  });

  final int lessonId;
  final String lessonName;
  final double retentionEstimate;
  final int daysSinceLastReview;
  final int reviewCount;
  final RetentionUrgency urgency;
  final String message;
  final RecommendationReason reason;
}

/// One lesson's memory as the FSRS replay sees it: the forget count and the
/// model's own 1-10 difficulty, produced together.
///
/// The statistics page reads this map twice - the struggling card filters
/// it, the lesson sheet looks one lesson up - so both surfaces answer from one replay
/// and cannot describe two different states of the same memory.
class LessonMemory {
  const LessonMemory({
    required this.lapses,
    required this.difficulty,
    this.personalized = false,
  });

  /// Forgotten graded reviews, the number the card names.
  final int lapses;

  /// FSRS difficulty, 1 (easy) to 10 (hard).
  final double difficulty;

  /// True when this reading came from the lesson's own verified curve rather
  /// than the aggregate fit, so the sentence can say whose model it is.
  final bool personalized;

  /// The line both surfaces print, Persian digits only.
  String get difficultyNote =>
      faDifficultyNote(difficulty, personalized: personalized);
}

/// A lesson the memory model keeps losing: at least two forgotten reviews in
/// its replay, and a retrievability today below the moderate-risk line.
///
/// `FSRSState.lapses` was computed on every replay and read by nothing. This
/// is the one surface that reads it, so the app can say "this lesson is not
/// sticking" without inventing a model or moving a queue.
class StrugglingLesson {
  const StrugglingLesson({
    required this.lessonId,
    required this.lessonName,
    required this.lapses,
    required this.daysSinceLastReview,
    required this.retentionEstimate,
    required this.difficulty,
    this.personalized = false,
    required this.message,
    required this.suggestion,
  });

  /// Two forgotten reviews is the smallest count that reads as a pattern
  /// rather than one bad day.
  static const int minLapses = 2;

  /// At most this many lessons are surfaced at once, worst first.
  static const int maxSurfaced = 3;

  final int lessonId;
  final String lessonName;
  final int lapses;
  final int daysSinceLastReview;
  final double retentionEstimate;

  /// The model's own 1-10 difficulty for the lesson, from the same replay
  /// that counts its lapses. `lapses` says what happened; this says how
  /// hard the memory state already is, before anything is forgotten again.
  final double difficulty;

  /// Ready-to-show Persian reason, numbers already formatted.
  final String message;

  /// The next step that follows from the reason.
  final String suggestion;

  /// Whether the reading came from this lesson's own curve.
  final bool personalized;

  /// The difficulty as a line the card can print, Persian digits only.
  String get difficultyNote =>
      faDifficultyNote(difficulty, personalized: personalized);
}

/// Comprehensive learning analytics derived from study data.
class AnalyticsInsights {
  const AnalyticsInsights({
    required this.learningVelocity,
    required this.consistencyScore,
    required this.peakStudyHour,
    required this.forgettingRiskLessons,
    required this.efficiencyTrend,
    required this.averageSessionMinutes,
    required this.studyStreakDays,
    required this.longestStreakDays,
    required this.weekOverWeekReviewChangePercent,
    required this.recommendations,
    this.observedDays = 0,
    this.burnoutRisk,
    this.smartRecommendations = const [],
    this.studyAnomalies = const [],
    this.studyArchetype,
    this.strugglingLessons = const [],
    this.lessonMemory = const <int, LessonMemory>{},
  });

  final double learningVelocity;
  final int consistencyScore;
  final int? peakStudyHour;
  final int forgettingRiskLessons;
  final EfficiencyTrend efficiencyTrend;
  final double averageSessionMinutes;

  /// Consecutive active days ending on the most recent day in the window.
  final int studyStreakDays;

  /// The longest run of consecutive active days anywhere in the window -
  /// the personal record, separate from whether it is still going.
  final int longestStreakDays;

  /// Percent change in review count between the most recent 7-day window and
  /// the 7 days before it, both within the supplied daily-activity range.
  /// Null when there is not enough history (under 14 days) or when the
  /// previous week had zero reviews and this week has more than zero, since
  /// a percentage change from zero is not a meaningful number to show.
  final int? weekOverWeekReviewChangePercent;

  /// Days of calendar the insights were computed over, including the empty
  /// ones.
  ///
  /// The consistency score needs this to admit when it has too little to go
  /// on: a coefficient of variation over two or three days is noise, and
  /// rendering it as «۰٪» next to «۲۷ روز فعال» is a contradiction rather
  /// than a measurement. Defaults to 0 so every existing caller stays valid
  /// and has to opt in to claiming a score.
  final int observedDays;

  /// Up to [_AnalyticsConstants.maxRecommendations] lessons, most urgent
  /// first. Empty means nothing is currently at risk - the UI shows a calm
  /// "you're on track" message for that case rather than this class
  /// synthesizing one, so display copy for the empty state stays with the
  /// other display copy in the widget layer.
  final List<LessonRecommendation> recommendations;

  /// Burnout/disengagement risk assessment. Null if not computed.
  final BurnoutRisk? burnoutRisk;

  /// Smart "what to study next" recommendations. Empty if not computed.
  final List<SmartRecommendation> smartRecommendations;

  /// Days whose study pattern broke from the user's own baseline (isolation
  /// forest over the daily feature vector; every entry carries its Persian
  /// reason). Empty when the history is too short or nothing qualifies.
  final List<StudyAnomaly> studyAnomalies;

  /// The recurring pattern the last window of activity falls into (k-means
  /// over the active days), or null while the history is too thin.
  final StudyArchetype? studyArchetype;

  /// Lessons the FSRS replay keeps forgetting (see [StrugglingLesson]),
  /// worst first. Empty when no lesson clears the bar - the panel hides
  /// rather than showing an empty frame.
  final List<StrugglingLesson> strugglingLessons;

  /// Every lesson the FSRS replay reached, by id - the same replay that
  /// produced [strugglingLessons], so the card and the lesson sheet read one
  /// number. A lesson absent here has no FSRS-bearing history at all, and
  /// the sheet says so instead of printing a default.
  final Map<int, LessonMemory> lessonMemory;
}

/// Per-lesson study summary the recommendation engine needs: how many times
/// it's been reviewed and when it was last touched. Built once from the
/// session digests and reused by both the forgetting-risk count and the
/// recommendation list, instead of walking the session list twice.
class _LessonReviewSummary {
  _LessonReviewSummary({required this.count, required this.lastReviewedAt});

  int count;
  DateTime lastReviewedAt;
}

/// Calculates advanced learning analytics from study data.
class AnalyticsService {
  /// Analyzes study patterns and returns comprehensive insights.
  ///
  /// [lessons] supplies the display names for [AnalyticsInsights.recommendations]
  /// - the session digests alone only carry lesson ids.
  ///
  /// Optional AI parameters (when provided, enable advanced features):
  /// - [baseIntervalsDays]: user's configured review intervals (for FSRS/AdaptiveMemory)
  /// - [fsrs]: FSRS instance for advanced spaced repetition
  /// - [fsrsByLesson]: lessons that verified their own curve, keyed by lesson
  ///   id. A lesson present here reads its own model everywhere this pass
  ///   estimates memory (retention, risk, recommendations); every other
  ///   lesson reads [fsrs]
  /// - [adaptiveMemory]: legacy adaptive memory service (fallback)
  /// - [ratedSessions]: the flagged sessions with their recall grades
  ///   (quality 0-2). Digests carry no grade, so without these the retention
  ///   estimate cannot leave the fallback heuristic.
  /// - [persona]: user's study persona for smart recommendations
  /// - [dailyGoalMinutes]: the user's daily goal, for burnout adherence
  /// - [feedbackPenalties]: per-lesson `[0, 1]` dismiss penalty from the local
  ///   recommendation log; forwarded to the smart recommender's ranking
  AnalyticsInsights calculateInsights({
    required List<SessionDigest> sessions,
    required List<DailyActivity> dailyActivity,
    required OverallStats overallStats,
    required List<Lesson> lessons,
    DateTime? now,
    List<int>? baseIntervalsDays,
    FSRS? fsrs,
    Map<int, FSRS>? fsrsByLesson,
    AdaptiveMemoryService? adaptiveMemory,
    List<ReviewSession>? ratedSessions,
    StudyPersona persona = StudyPersona.balanced,
    int? dailyGoalMinutes,
    Map<int, double>? feedbackPenalties,
  }) {
    final referenceTime = now ?? DateTime.now();
    final totalHours =
        overallStats.totalSeconds / _AnalyticsConstants.secondsPerHour;
    final velocity =
        totalHours > 0 ? overallStats.totalReviews / totalHours : 0.0;
    final summaryByLesson = _summarizeSessionsByLesson(sessions);
    final ratedByLesson = _groupRatedSessionsByLesson(ratedSessions);

    // The series is zero-filled back to the start of the 90-day window, but
    // the days before the first session are unobserved - not inactive. They
    // must not dilute consistency or stand in for history in burnout, the
    // recommender and the "not enough data" guards, so everything downstream
    // reads the observed slice and its length.
    final observedWindow = _observedWindow(dailyActivity);
    final observedDays = observedWindow.length;

    // Core insights (existing)
    final consistencyScore = _calculateConsistency(observedWindow);
    final peakStudyHour = _findPeakHour(sessions);
    final retentionByLesson = _retentionByLesson(
      summaryByLesson: summaryByLesson,
      ratedByLesson: ratedByLesson,
      fsrs: fsrs,
      fsrsByLesson: fsrsByLesson,
      referenceTime: referenceTime,
    );
    final forgettingRiskLessons = _countAtRisk(retentionByLesson);

    // Trend and week-over-week comparisons must start at the first observed
    // day: the zero-filled stretch before it is unobserved time, not a
    // baseline of inactivity. When there is no activity at all, the full
    // series is still the right input - both weeks are genuinely empty, and
    // the week-over-week answer is a truthful zero rather than null.
    final comparisonWindow =
        observedWindow.isEmpty ? dailyActivity : observedWindow;
    final efficiencyTrend = _calculateEfficiencyTrend(comparisonWindow);
    final averageSessionMinutes = _calculateAverageSessionMinutes(overallStats);
    // The streak is a lifetime fact; [dailyActivity] is only the 90-day
    // heatmap window, so the full digest list is read as well.
    final activeDays = _activeDays(dailyActivity, sessions);
    final studyStreakDays = _calculateStreak(activeDays, referenceTime);

    final longestStreakDays = _calculateLongestStreak(activeDays);
    final weekOverWeekReviewChangePercent = _calculateWeekOverWeekChange(
      comparisonWindow,
    );

    final lessonNameById = <int, String>{
      for (final lesson in lessons)
        if (lesson.lessonId != null) lesson.lessonId!: lesson.name,
    };

    // AI: the lessons the memory model keeps losing. Every FSRS replay
    // already counts `lapses`; this is the pass that finally reads it.
    // One replay feeds two surfaces: the struggling card filters this map,
    // the lesson sheet looks its own lesson up in it.
    final lessonMemory = _memoryByLesson(
      ratedByLesson: ratedByLesson,
      fsrs: fsrs,
      fsrsByLesson: fsrsByLesson,
    );
    final strugglingLessons = _buildStrugglingLessons(
      lessonNameById: lessonNameById,
      summaryByLesson: summaryByLesson,
      retentionByLesson: retentionByLesson,
      memoryByLesson: lessonMemory,
      referenceTime: referenceTime,
    );

    // Core recommendations (existing)
    final recommendations = _buildRecommendations(
      lessonNameById: lessonNameById,
      sessions: sessions,
      summaryByLesson: summaryByLesson,
      retentionByLesson: retentionByLesson,
      referenceTime: referenceTime,
    );

    // The smart recommender gets the full per-lesson signal maps, not just
    // the display list above: that list is capped at three entries, and a
    // fourth at-risk lesson must still be rankable.
    final retentionSignals = _buildRetentionSignalMap(retentionByLesson);
    final balanceSignals = _buildBalanceSignalMap(
      lessonNameById: lessonNameById,
      summaryByLesson: summaryByLesson,
      sessions: sessions,
      referenceTime: referenceTime,
      excludeLessonIds: retentionSignals.keys.toSet(),
    );

    // AI: Burnout risk
    const burnoutPredictor = BurnoutPredictor();
    final burnoutRisk = burnoutPredictor.analyze(
      dailyActivity: dailyActivity,
      sessions: sessions,
      dailyGoalMinutes: dailyGoalMinutes,
      // One clock for the whole pass: AppViewModel's injectable clock must
      // also decide which calendar day is "today" for burnout, otherwise the
      // burnout card can judge a different day than the charts above it.
      now: referenceTime,
      insights: AnalyticsInsights(
        learningVelocity: _roundToTwoDecimals(velocity),
        consistencyScore: consistencyScore,
        peakStudyHour: peakStudyHour,
        forgettingRiskLessons: forgettingRiskLessons,
        efficiencyTrend: efficiencyTrend,
        averageSessionMinutes: averageSessionMinutes.toDouble(),
        studyStreakDays: studyStreakDays,
        longestStreakDays: longestStreakDays,
        weekOverWeekReviewChangePercent: weekOverWeekReviewChangePercent,
        observedDays: observedDays,
        recommendations: recommendations,
      ),
    );

    // AI: Smart recommendations
    final smartRecommender = SmartRecommender(
      persona: persona,
      fsrs: fsrs,
      fsrsByLesson: fsrsByLesson,
      adaptiveMemory: adaptiveMemory,
    );

    // Build a minimal RangeStats for smart recommender
    final rangeStats = RangeStats.forRange(
      range: StatsRange.quarter,
      digests: sessions,
      lessons: lessons,
      now: referenceTime,
    );

    final smartRecommendations = smartRecommender.recommend(
      lessons: lessons,
      sessions: sessions,
      dailyActivity: dailyActivity,
      rangeStats: rangeStats,
      insights: AnalyticsInsights(
        learningVelocity: _roundToTwoDecimals(velocity),
        consistencyScore: consistencyScore,
        peakStudyHour: peakStudyHour,
        forgettingRiskLessons: forgettingRiskLessons,
        efficiencyTrend: efficiencyTrend,
        averageSessionMinutes: averageSessionMinutes.toDouble(),
        studyStreakDays: studyStreakDays,
        longestStreakDays: longestStreakDays,
        weekOverWeekReviewChangePercent: weekOverWeekReviewChangePercent,
        observedDays: observedDays,
        recommendations: recommendations,
      ),
      baseIntervalsDays: baseIntervalsDays ?? const [1, 3, 7, 14, 30],
      ratedSessions: ratedSessions,
      retentionSignals: retentionSignals,
      balanceSignals: balanceSignals,
      feedbackPenalties: feedbackPenalties,
      // The pass owns one clock: the caller already fixed the reference
      // time (AppViewModel passes its injectable clock), and the recommender
      // must rank on the same instant the rest of these insights used.
      now: referenceTime,
    );

    // AI: anomaly detection - which days broke from the user's own baseline.
    final studyAnomalies = const StudyAnomalyDetector().detect(
      sessions: sessions,
      dailyActivity: dailyActivity,
    );

    // AI: persona clustering - which recurring pattern the window matches.
    final studyArchetype = const StudyArchetypeService().classify(
      dailyActivity: dailyActivity,
      sessions: sessions,
      now: referenceTime,
    );

    return AnalyticsInsights(
      learningVelocity: _roundToTwoDecimals(velocity),
      consistencyScore: consistencyScore,
      peakStudyHour: peakStudyHour,
      forgettingRiskLessons: forgettingRiskLessons,
      efficiencyTrend: efficiencyTrend,
      averageSessionMinutes: averageSessionMinutes.toDouble(),
      studyStreakDays: studyStreakDays,
      longestStreakDays: longestStreakDays,
      weekOverWeekReviewChangePercent: weekOverWeekReviewChangePercent,
      observedDays: observedDays,
      recommendations: recommendations,
      burnoutRisk: burnoutRisk,
      smartRecommendations: smartRecommendations,
      studyAnomalies: studyAnomalies,
      studyArchetype: studyArchetype,
      strugglingLessons: strugglingLessons,
      lessonMemory: lessonMemory,
    );
  }

  /// Rounds to 2 decimal places without string parsing.
  double _roundToTwoDecimals(double value) {
    return (value * 100).roundToDouble() / 100;
  }

  /// The part of the zero-filled daily series that is real history: every day
  /// from the first active day to the end of the window. The window is
  /// contiguous by construction (ReviewRepository builds one bucket per local
  /// day), so the first active index also gives the observed day count.
  List<DailyActivity> _observedWindow(List<DailyActivity> dailyActivity) {
    final firstActive = dailyActivity.indexWhere((d) => d.totalSeconds > 0);
    if (firstActive < 0) return const [];
    return dailyActivity.sublist(firstActive);
  }

  /// Calculates consistency score (0-100) based on coefficient of variation
  /// of daily study time. Lower variation = higher consistency.
  ///
  /// Callers pass the observed window (see [_observedWindow]): the zero-filled
  /// days before the learner's first session are not their history, and
  /// counting them as zero-load days would pin every new learner at 0.
  int _calculateConsistency(List<DailyActivity> observedActivity) {
    if (observedActivity.length < 2) return 0;

    final secondsList =
        observedActivity.map((d) => d.totalSeconds.toDouble()).toList();
    final mean = _mean(secondsList);

    if (mean == 0) return 0;

    final stdDev = _standardDeviation(secondsList, mean);
    final coefficientOfVariation = stdDev / mean;

    // CV of 0 => 100 score, CV >= 1 => 0 score
    return ((1 - coefficientOfVariation) * 100).round().clamp(0, 100);
  }

  /// Finds the hour of day (0-23) with the most review sessions.
  ///
  /// Timestamps are stored in UTC, and the result is rendered as a local
  /// clock time in the UI, so the bucket has to be the **local** hour.
  int? _findPeakHour(List<SessionDigest> sessions) {
    if (sessions.isEmpty) return null;

    final hourCounts = <int, int>{};
    for (final session in sessions) {
      final hour = session.startedAt.hour;
      hourCounts.update(hour, (count) => count + 1, ifAbsent: () => 1);
    }
    if (hourCounts.isEmpty) return null;

    return hourCounts.entries.reduce((a, b) => a.value > b.value ? a : b).key;
  }

  /// Builds a map of lessonId -> {review count, most recent review date}, in
  /// one pass over the session digests.
  Map<int, _LessonReviewSummary> _summarizeSessionsByLesson(
    List<SessionDigest> sessions,
  ) {
    final summaryByLesson = <int, _LessonReviewSummary>{};
    for (final session in sessions) {
      final existing = summaryByLesson[session.lessonId];
      if (existing == null) {
        summaryByLesson[session.lessonId] = _LessonReviewSummary(
          count: 1,
          lastReviewedAt: session.completedAt ?? session.startedAt,
        );
      } else {
        existing.count += 1;
        final lastReviewedAt = session.completedAt ?? session.startedAt;
        if (lastReviewedAt.isAfter(existing.lastReviewedAt)) {
          existing.lastReviewedAt = lastReviewedAt;
        }
      }
    }
    return summaryByLesson;
  }

  /// The fallback exponential-decay retention estimate for one lesson - see
  /// the constants above. Used only when a lesson has too little graded
  /// history for [_fsrsRetention] to say anything.
  double _retentionEstimate({
    required int reviewCount,
    required int daysSinceLastReview,
  }) {
    final stabilityDays = _AnalyticsConstants.retentionBaseStabilityDays *
        (1 + math.sqrt(reviewCount));
    return math.exp(-daysSinceLastReview / stabilityDays);
  }

  /// Groups the graded reviews (quality 0-2) by lesson, oldest first.
  ///
  /// A session with a missing or out-of-range grade cannot grade recall and
  /// stays out of the replay, exactly as in AdaptiveMemoryService. Sorting is
  /// needed because the digest query and the flagged-session query order rows
  /// independently.
  Map<int, List<ReviewSession>> _groupRatedSessionsByLesson(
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
      list.sort(_byStartTime);
    }
    return byLesson;
  }

  /// Chronological order by parsed start time; unparsable rows keep their
  /// relative position instead of jumping to the front of the replay.
  static int _byStartTime(ReviewSession a, ReviewSession b) {
    final at = DateTime.tryParse(a.startTime);
    final bt = DateTime.tryParse(b.startTime);
    if (at == null || bt == null) return 0;
    return at.compareTo(bt);
  }

  /// Retention for one lesson: FSRS when the lesson has enough graded
  /// history, the fallback heuristic otherwise.
  double _retentionForLesson(
    int lessonId,
    _LessonReviewSummary summary,
    Map<int, List<ReviewSession>> ratedByLesson,
    FSRS? fsrs,
    Map<int, FSRS>? fsrsByLesson,
    DateTime referenceTime,
  ) {
    // A lesson that verified its own curve reads that curve; every other
    // lesson keeps reading the aggregate model. The two maps are filled by
    // the same calibration pass, so the queue and this pass cannot disagree
    // about which model a lesson runs.
    final model = fsrsByLesson?[lessonId] ?? fsrs;
    final rated = ratedByLesson[lessonId];
    if (model != null &&
        rated != null &&
        rated.length >= _AnalyticsConstants.minRatedSessionsForFsrs) {
      final viaFsrs = _fsrsRetention(model, rated, referenceTime);
      if (viaFsrs != null) return viaFsrs;
    }
    final daysSince = referenceTime.difference(summary.lastReviewedAt).inDays;
    return _retentionEstimate(
      reviewCount: summary.count,
      daysSinceLastReview: daysSince < 0 ? 0 : daysSince,
    );
  }

  /// Retrievability today for a lesson whose graded reviews replay through
  /// FSRS, or null when no session in the history carries a usable timestamp.
  ///
  /// The replay mirrors AdaptiveMemoryService._nextIntervalFSRS - the same
  /// grade mapping, the same real elapsed gaps between reviews - so the
  /// scheduling plan and this analytics pass share one memory model rather
  /// than two that can disagree about the same lesson.
  ///
  /// Every gap, including the one from the last graded review to
  /// [referenceTime], goes through [fsrsGapDays] / [fsrsDaysSinceReview]: the
  /// app's single contract, measured completion to completion - the same wait
  /// the queue's due dates advance by.
  double? _fsrsRetention(
    FSRS fsrs,
    List<ReviewSession> ratedSessions,
    DateTime referenceTime,
  ) {
    final replay = _replayFsrs(fsrs, ratedSessions);
    if (replay == null) return null;
    final elapsed = fsrsDaysSinceReview(
      endedAt: replay.lastEnd,
      now: referenceTime,
    );
    return fsrs.getRetrievability(replay.state, elapsed);
  }

  /// One graded chain replayed through FSRS: the final memory state and the
  /// completion the last graded review is anchored to.
  ///
  /// This is the single replay the analytics pass runs - retention and the
  /// lapse count both read it, so a lesson cannot be "at risk" for one and
  /// "fine" for the other.
  ({FSRSState state, DateTime lastEnd})? _replayFsrs(
    FSRS fsrs,
    List<ReviewSession> ratedSessions,
  ) {
    var state = fsrs.initState();
    DateTime? prevEnd;
    for (final session in ratedSessions) {
      final end = DateTime.tryParse(session.endTime);
      final last = prevEnd;
      if (last != null && end != null) {
        state = state.copyWith(
          elapsedDays: fsrsGapDays(previousEnd: last, nextEnd: end),
        );
      }
      final grade = FSRSGrade.fromQuality(session.quality);
      if (grade == null) continue;
      state = fsrs.repeat(state, grade).state;
      // A row whose completion cannot be read still grades the recall; it just
      // cannot anchor the next wait - exactly how the scheduler replays it.
      if (end != null) prevEnd = end;
    }
    final last = prevEnd;
    if (last == null) return null;
    return (state: state, lastEnd: last);
  }

  /// Forgotten reviews and the model's difficulty per lesson, from the same
  /// replay the retention estimates run. Only lessons with enough graded
  /// history to reach FSRS have either at all - the heuristic fallback
  /// keeps no memory state.
  Map<int, LessonMemory> _memoryByLesson({
    required Map<int, List<ReviewSession>> ratedByLesson,
    FSRS? fsrs,
    Map<int, FSRS>? fsrsByLesson,
  }) {
    final result = <int, LessonMemory>{};
    for (final entry in ratedByLesson.entries) {
      if (entry.value.length < _AnalyticsConstants.minRatedSessionsForFsrs) {
        continue;
      }
      final model = fsrsByLesson?[entry.key] ?? fsrs;
      if (model == null) continue;
      final state = _replayFsrs(model, entry.value)?.state;
      if (state == null) continue;
      result[entry.key] = LessonMemory(
        lapses: state.lapses,
        difficulty: state.difficulty,
        personalized: fsrsByLesson?.containsKey(entry.key) ?? false,
      );
    }
    return result;
  }

  /// The lessons worth naming as hard: [StrugglingLesson.minLapses]
  /// forgotten reviews *and* a retrievability under the moderate-risk line -
  /// a lesson reviewed yesterday with three old lapses is not struggling
  /// today.
  List<StrugglingLesson> _buildStrugglingLessons({
    required Map<int, String> lessonNameById,
    required Map<int, _LessonReviewSummary> summaryByLesson,
    required Map<int, double> retentionByLesson,
    required Map<int, LessonMemory> memoryByLesson,
    required DateTime referenceTime,
  }) {
    final found = <StrugglingLesson>[];
    for (final entry in memoryByLesson.entries) {
      final memory = entry.value;
      final name = lessonNameById[entry.key];
      final summary = summaryByLesson[entry.key];
      final retention = retentionByLesson[entry.key];
      if (name == null || summary == null || retention == null) continue;
      if (memory.lapses < StrugglingLesson.minLapses) continue;
      if (retention >= _AnalyticsConstants.moderateRetentionThreshold) {
        continue;
      }
      final daysSince = referenceTime.difference(summary.lastReviewedAt).inDays;
      final safeDays = daysSince < 0 ? 0 : daysSince;
      found.add(
        StrugglingLesson(
          lessonId: entry.key,
          lessonName: name,
          lapses: memory.lapses,
          daysSinceLastReview: safeDays,
          retentionEstimate: retention,
          difficulty: memory.difficulty,
          personalized: memory.personalized,
          // The calendar date rides beside the elapsed days: the sentence is
          // about when the last review happened, so a reader must be able to
          // point at a date, not only at a count of days.
          message: '«$name» ${faNum(memory.lapses)} بار فراموش شده و آخرین '
              'مرور ${_lastReviewPhrase(safeDays, summary.lastReviewedAt)} '
              'بوده - هنوز جا نیفتاده.',
          suggestion: 'بازهٔ مرورش را کوتاه‌تر کن یا یادداشتش را به چند نکتهٔ '
              'کوتاه بشکن تا هر مرور کم‌هزینه‌تر شود.',
        ),
      );
    }
    found.sort((a, b) {
      final byLapses = b.lapses.compareTo(a.lapses);
      if (byLapses != 0) return byLapses;
      return a.retentionEstimate.compareTo(b.retentionEstimate);
    });
    return found.take(StrugglingLesson.maxSurfaced).toList(growable: false);
  }

  /// Retention for every lesson that has any history, computed once and
  /// shared by the risk count, the recommendation list, and the recommender's
  /// full-coverage signal map.
  Map<int, double> _retentionByLesson({
    required Map<int, _LessonReviewSummary> summaryByLesson,
    required Map<int, List<ReviewSession>> ratedByLesson,
    required DateTime referenceTime,
    FSRS? fsrs,
    Map<int, FSRS>? fsrsByLesson,
  }) {
    return {
      for (final entry in summaryByLesson.entries)
        entry.key: _retentionForLesson(
          entry.key,
          entry.value,
          ratedByLesson,
          fsrs,
          fsrsByLesson,
          referenceTime,
        ),
    };
  }

  int _countAtRisk(Map<int, double> retentionByLesson) {
    return retentionByLesson.values
        .where(
          (retention) =>
              retention < _AnalyticsConstants.criticalRetentionThreshold,
        )
        .length;
  }

  /// Ranks lessons by estimated retention (lowest first), turns the most
  /// urgent ones into ready-to-show Persian recommendations, and - if one
  /// qualifies - appends a single cross-lesson balance recommendation.
  ///
  /// Only considers lessons with at least one recorded session for the
  /// forgetting-based half - a lesson that has never been studied is "not
  /// started", a different situation from "at risk of being forgotten", and
  /// is left to whatever other part of the UI surfaces new/empty lessons.
  List<LessonRecommendation> _buildRecommendations({
    required Map<int, String> lessonNameById,
    required List<SessionDigest> sessions,
    required Map<int, _LessonReviewSummary> summaryByLesson,
    required Map<int, double> retentionByLesson,
    required DateTime referenceTime,
  }) {
    final candidates = <LessonRecommendation>[];
    for (final entry in summaryByLesson.entries) {
      final lessonName = lessonNameById[entry.key];
      if (lessonName == null) {
        continue; // archived/soft-deleted since the digest was built
      }

      final daysSince =
          referenceTime.difference(entry.value.lastReviewedAt).inDays;
      final safeDays = daysSince < 0 ? 0 : daysSince;
      final retention = retentionByLesson[entry.key]!;
      if (retention >= _AnalyticsConstants.moderateRetentionThreshold) continue;

      final urgency = retention < _AnalyticsConstants.criticalRetentionThreshold
          ? RetentionUrgency.critical
          : RetentionUrgency.moderate;

      candidates.add(
        LessonRecommendation(
          lessonId: entry.key,
          lessonName: lessonName,
          retentionEstimate: retention,
          daysSinceLastReview: safeDays,
          reviewCount: entry.value.count,
          urgency: urgency,
          message: _recommendationMessage(
            lessonName: lessonName,
            daysSince: safeDays,
            lastReviewedAt: entry.value.lastReviewedAt,
            reviewCount: entry.value.count,
            urgency: urgency,
          ),
        ),
      );
    }
    candidates.sort(
      (a, b) => a.retentionEstimate.compareTo(b.retentionEstimate),
    );

    // One slot is always reserved for a balance recommendation, so a week
    // full of forgetting-risk lessons never crowds it out - but if nothing
    // qualifies for balance, the reserved slot goes back to the ranked list
    // instead of being left empty.
    final forgettingSlots = _AnalyticsConstants.maxRecommendations - 1;
    final balance = _buildBalanceRecommendation(
      lessonNameById: lessonNameById,
      summaryByLesson: summaryByLesson,
      sessions: sessions,
      retentionByLesson: retentionByLesson,
      referenceTime: referenceTime,
      // A lesson with a forgetting-based concern of its own - critical or
      // just moderate, cut from the final list or not - never also gets a
      // balance message. Balance only ever points at a lesson whose own
      // retention is fine but whose recent share of attention was not;
      // downgrading an already-critical lesson into a milder balance framing
      // would understate it, not add a second, distinct insight.
      excludeLessonIds: candidates.map((c) => c.lessonId).toSet(),
    );

    final result = candidates
        .take(
          balance == null
              ? _AnalyticsConstants.maxRecommendations
              : forgettingSlots,
        )
        .toList();
    if (balance != null) result.add(balance);
    return result;
  }

  String _recommendationMessage({
    required String lessonName,
    required int daysSince,
    required DateTime lastReviewedAt,
    required int reviewCount,
    required RetentionUrgency urgency,
  }) {
    // daysSince == 0 cannot actually reach this function: retention is
    // exp(0) == 1.0 whenever daysSince is 0, always above
    // moderateRetentionThreshold, so _buildRecommendations already filtered
    // it out. The branch stays as a harmless fallback rather than an
    // assumption baked silently into the string below.
    final dayPhrase = _lastReviewPhrase(daysSince, lastReviewedAt);
    if (urgency == RetentionUrgency.critical) {
      return reviewCount <= 2
          ? '«$lessonName» فقط ${faNum(reviewCount)} بار مرور شده و آخرین بار '
              '$dayPhrase بوده - در آستانهٔ فراموشیه، همین حالا مرورش کن.'
          : '«$lessonName» آخرین بار $dayPhrase مرور شده و داره فراموش '
              'می‌شه؛ وقتشه دوباره سراغش بری.';
    }
    return '«$lessonName» مدتیه مرور نشده (آخرین بار $dayPhrase). یه مرور '
        'کوتاه الان کمک می‌کنه پابرجا بمونه.';
  }

  /// «امروز (۱۴۰۵/۰۸/۲۶)» or «۳ روز پیش (۱۴۰۵/۰۸/۲۳)».
  ///
  /// The elapsed days stay because the retention maths is about them, but the
  /// Jalali date must sit beside the count: a sentence that only says «۳ روز
  /// پیش» cannot be checked against the calendar or the history page.
  String _lastReviewPhrase(int days, DateTime lastReviewedAt) {
    final date = faDatePlain(lastReviewedAt);
    return days <= 0 ? 'امروز ($date)' : '${faNum(days)} روز پیش ($date)';
  }

  /// Finds the most-neglected lesson in the trailing [balanceWindowDays], if
  /// recent attention across lessons is lopsided enough to be worth a
  /// separate mention from the per-lesson retention signal.
  ///
  /// Returns null when there is not enough recent activity to judge fairly,
  /// when there is nothing to compare (fewer than two lessons with history),
  /// or when no lesson's share is low enough to qualify.
  LessonRecommendation? _buildBalanceRecommendation({
    required Map<int, String> lessonNameById,
    required Map<int, _LessonReviewSummary> summaryByLesson,
    required List<SessionDigest> sessions,
    required Map<int, double> retentionByLesson,
    required DateTime referenceTime,
    required Set<int> excludeLessonIds,
  }) {
    if (summaryByLesson.length < 2) return null;

    final windowStart = referenceTime.subtract(
      const Duration(days: _AnalyticsConstants.balanceWindowDays),
    );
    final recentSecondsByLesson = _recentSecondsByLesson(
      sessions: sessions,
      lessonNameById: lessonNameById,
      windowStart: windowStart,
    );

    final totalRecentSeconds = recentSecondsByLesson.values.fold<int>(
      0,
      (a, b) => a + b,
    );
    if (totalRecentSeconds < _AnalyticsConstants.balanceMinTotalSeconds) {
      return null;
    }

    // Every lesson with any history is a candidate for "neglected this
    // week", including one with zero recent seconds - it simply is not in
    // recentSecondsByLesson at all, which a share of 0 covers correctly.
    int? neglectedId;
    var neglectedShare = 1.0;
    for (final lessonId in summaryByLesson.keys) {
      if (excludeLessonIds.contains(lessonId)) continue;
      if (!lessonNameById.containsKey(lessonId)) continue;
      final share = (recentSecondsByLesson[lessonId] ?? 0) / totalRecentSeconds;
      if (share < neglectedShare) {
        neglectedShare = share;
        neglectedId = lessonId;
      }
    }
    if (neglectedId == null ||
        neglectedShare > _AnalyticsConstants.balanceNeglectedShareThreshold) {
      return null;
    }

    final dominantEntry = recentSecondsByLesson.entries
        .where((entry) => entry.key != neglectedId)
        .fold<MapEntry<int, int>?>(
          null,
          (best, entry) =>
              best == null || entry.value > best.value ? entry : best,
        );
    final dominantName =
        dominantEntry == null ? null : lessonNameById[dominantEntry.key];
    final neglectedName = lessonNameById[neglectedId]!;
    final neglectedSummary = summaryByLesson[neglectedId]!;
    final daysSince =
        referenceTime.difference(neglectedSummary.lastReviewedAt).inDays;
    final safeDays = daysSince < 0 ? 0 : daysSince;

    return LessonRecommendation(
      lessonId: neglectedId,
      lessonName: neglectedName,
      retentionEstimate: retentionByLesson[neglectedId]!,
      daysSinceLastReview: safeDays,
      reviewCount: neglectedSummary.count,
      urgency: RetentionUrgency.moderate,
      reason: RecommendationReason.balance,
      message: dominantName == null
          ? 'این هفته تقریباً همهٔ وقتت رو روی درس‌های دیگه گذاشتی؛ «$neglectedName» '
              'کمتر از ${faPercent((_AnalyticsConstants.balanceNeglectedShareThreshold * 100).round())} '
              'از توجهت رو گرفته - یه سر بهش بزن.'
          : 'این هفته بیشتر تمرکزت روی «$dominantName» بوده؛ به «$neglectedName» '
              'کمتر از ${faPercent((_AnalyticsConstants.balanceNeglectedShareThreshold * 100).round())} '
              'از وقتت رسیده - بد نیست امروز بهش سر بزنی.',
    );
  }

  /// The retention signal for every lesson with history, not just the three
  /// the display list has room for. Critical and moderate mirror the two
  /// urgencies the recommendation list uses, so the ranking and the card
  /// cannot disagree about a lesson's retention state.
  Map<int, double> _buildRetentionSignalMap(
    Map<int, double> retentionByLesson,
  ) {
    final result = <int, double>{};
    for (final entry in retentionByLesson.entries) {
      if (entry.value < _AnalyticsConstants.criticalRetentionThreshold) {
        result[entry.key] = 1.0;
      } else if (entry.value < _AnalyticsConstants.moderateRetentionThreshold) {
        result[entry.key] = 0.6;
      }
    }
    return result;
  }

  /// The balance signal for every lesson whose recent share of study time is
  /// low enough to count, excluding lessons that already carry a forgetting
  /// concern (balance must not soften a more urgent message). The display
  /// list still shows one balance entry; the ranking can see all of them.
  Map<int, double> _buildBalanceSignalMap({
    required Map<int, String> lessonNameById,
    required Map<int, _LessonReviewSummary> summaryByLesson,
    required List<SessionDigest> sessions,
    required DateTime referenceTime,
    required Set<int> excludeLessonIds,
  }) {
    if (summaryByLesson.length < 2) return const {};
    final windowStart = referenceTime.subtract(
      const Duration(days: _AnalyticsConstants.balanceWindowDays),
    );
    final recentSecondsByLesson = _recentSecondsByLesson(
      sessions: sessions,
      lessonNameById: lessonNameById,
      windowStart: windowStart,
    );
    final totalRecentSeconds = recentSecondsByLesson.values.fold<int>(
      0,
      (a, b) => a + b,
    );
    if (totalRecentSeconds < _AnalyticsConstants.balanceMinTotalSeconds) {
      return const {};
    }
    final result = <int, double>{};
    for (final lessonId in summaryByLesson.keys) {
      if (excludeLessonIds.contains(lessonId)) continue;
      if (!lessonNameById.containsKey(lessonId)) continue;
      final share = (recentSecondsByLesson[lessonId] ?? 0) / totalRecentSeconds;
      if (share <= _AnalyticsConstants.balanceNeglectedShareThreshold) {
        result[lessonId] = 1.0;
      }
    }
    return result;
  }

  /// Study seconds per lesson inside the trailing balance window, limited to
  /// lessons that still exist. One owner for the balance recommendation and
  /// the full-coverage balance signal map.
  Map<int, int> _recentSecondsByLesson({
    required List<SessionDigest> sessions,
    required Map<int, String> lessonNameById,
    required DateTime windowStart,
  }) {
    final result = <int, int>{};
    for (final session in sessions) {
      if (session.startedAt.isBefore(windowStart)) continue;
      if (!lessonNameById.containsKey(session.lessonId)) continue;
      result.update(
        session.lessonId,
        (seconds) => seconds + session.durationSeconds,
        ifAbsent: () => session.durationSeconds,
      );
    }
    return result;
  }

  /// Compares first half vs second half of daily activity to detect trend.
  EfficiencyTrend _calculateEfficiencyTrend(List<DailyActivity> dailyActivity) {
    if (dailyActivity.length < _AnalyticsConstants.minDaysForTrendAnalysis) {
      return EfficiencyTrend.stable;
    }

    final mid = dailyActivity.length ~/ 2;
    final firstHalf = dailyActivity.sublist(0, mid);
    final secondHalf = dailyActivity.sublist(mid);

    final firstAvg = _mean(
      firstHalf.map((d) => d.reviewCount.toDouble()).toList(),
    );
    final secondAvg = _mean(
      secondHalf.map((d) => d.reviewCount.toDouble()).toList(),
    );

    if (secondAvg >
        firstAvg * _AnalyticsConstants.efficiencyImprovementThreshold) {
      return EfficiencyTrend.improving;
    }
    if (secondAvg < firstAvg * _AnalyticsConstants.efficiencyDeclineThreshold) {
      return EfficiencyTrend.declining;
    }
    return EfficiencyTrend.stable;
  }

  double _calculateAverageSessionMinutes(OverallStats stats) {
    if (stats.totalReviews == 0) return 0.0;
    return (stats.totalSeconds / stats.totalReviews) /
        _AnalyticsConstants.secondsPerMinute;
  }

  /// Day index of a local calendar day, DST-proof: two midnights in the same
  /// local day always produce the same index, and consecutive days differ by 1.
  int _dayIndex(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;

  /// Every calendar day the learner actually studied.
  ///
  /// [dailyActivity] is the 90-day window the heatmap draws, while [sessions]
  /// spans the whole history. Counting from the window alone capped a 120-day
  /// run at "90", and made an older best run invisible - the HUD then reported
  /// a streak the learner could see was wrong next to the heatmap.
  Set<int> _activeDays(
    List<DailyActivity> dailyActivity,
    List<SessionDigest> sessions,
  ) {
    final days = <int>{
      for (final day in dailyActivity)
        if (day.reviewCount > 0 || day.totalSeconds > 0) _dayIndex(day.date),
      for (final session in sessions) _dayIndex(session.startedAt),
    };
    return days;
  }

  /// Counts consecutive active days ending today.
  ///
  /// An empty today does not end the streak: the day has not ended yet, so
  /// counting back starts from yesterday when today is still blank. Only one
  /// day is ever skipped, and only when it is actually today - an empty
  /// yesterday still breaks the run.
  int _calculateStreak(Set<int> activeDays, DateTime now) {
    if (activeDays.isEmpty) return 0;

    var cursor = _dayIndex(now);
    if (!activeDays.contains(cursor)) cursor--;
    var streak = 0;
    while (activeDays.contains(cursor)) {
      streak++;
      cursor--;
    }
    return streak;
  }

  /// The longest run of consecutive active days anywhere in the history.
  int _calculateLongestStreak(Set<int> activeDays) {
    final days = activeDays.toList()..sort();
    var longest = 0;
    var current = 0;
    int? previous;
    for (final day in days) {
      current = (previous != null && day == previous + 1) ? current + 1 : 1;
      previous = day;
      if (current > longest) longest = current;
    }
    return longest;
  }

  /// Percent change in review count between the most recent 7 days and the 7
  /// days before that, both within [dailyActivity] (oldest-first). Null when
  /// there are fewer than 14 days to compare, or when the previous week had
  /// zero reviews and this week has more than zero (an undefined percentage).
  int? _calculateWeekOverWeekChange(List<DailyActivity> dailyActivity) {
    const window = _AnalyticsConstants.balanceWindowDays;
    if (dailyActivity.length < window * 2) return null;

    final thisWeek = dailyActivity.sublist(dailyActivity.length - window);
    final lastWeek = dailyActivity.sublist(
      dailyActivity.length - window * 2,
      dailyActivity.length - window,
    );
    final thisWeekReviews = thisWeek.fold<int>(0, (a, d) => a + d.reviewCount);
    final lastWeekReviews = lastWeek.fold<int>(0, (a, d) => a + d.reviewCount);

    if (lastWeekReviews == 0) {
      return thisWeekReviews == 0 ? 0 : null;
    }
    return (((thisWeekReviews - lastWeekReviews) / lastWeekReviews) * 100)
        .round();
  }

  // --- Math helpers ---

  double _mean(List<double> values) {
    if (values.isEmpty) return 0.0;
    return values.reduce((a, b) => a + b) / values.length;
  }

  double _standardDeviation(List<double> values, double mean) {
    if (values.length < 2) return 0.0;
    final variance =
        values.map((v) => (v - mean) * (v - mean)).reduce((a, b) => a + b) /
            values.length;
    return math.sqrt(variance);
  }
}
