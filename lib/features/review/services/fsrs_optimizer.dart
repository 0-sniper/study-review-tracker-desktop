// Per-user calibration of the FSRS memory model.
//
// The scheduler has always run on the published FSRS-5 parameter list, which
// is a fit to a public corpus - one average learner. `FSRSParameters` was even
// documented as "can be personalized per user via parameter optimization", but
// nothing did the optimization, so every user's intervals and forgetting-risk
// estimates came from the same population average.
//
// This file does the optimization with what the app already stores: the
// post-session recall grades (quality 0-3) and the real timestamps of the
// reviews. It replays the user's own history through FSRS and searches for the
// parameters under which the grades the user actually reported were the most
// likely - i.e. it minimizes the log-loss of "predicted recall against
// recorded recall", the standard scoring rule for a probabilistic memory
// model.
//
// Three properties keep this honest:
//
// 1. **Bounded.** Each fitted parameter stays inside a trust region around its
//    published value, so a fit from a few dozen noisy self-reports cannot
//    invent an absurd forgetting curve.
// 2. **Held out.** A parameter set is only accepted when it beats the
//    published parameters on the most recent reviews, which the search never
//    trained on. A fit that merely memorized the training history is rejected
//    and the app keeps the defaults.
// 3. **Identifiable-only.** Only the parameters this app's data can speak to
//    are fitted: the hard-keyed pair w1/w15 joins the search only when the
//    history holds enough "hard" grades (quality 3, see
//    [FSRSGrade.fromQuality]), and same-day repeats are excluded because the
//    model's curve says R(t=0) == 1 for every parameter set - those events
//    carry no information about it.
//
// Pure Dart, no Flutter, no clock, no RNG: the same history always produces the
// same parameters.

import 'dart:math' as math;

import '../../../shared/models/review_session.dart';
import './fsrs.dart';
import './fsrs_replay.dart';

/// Every state the calibration evidence card can be in, in one place - the
/// card only renders what this enum says, so no state decision is duplicated
/// in the widget. The first three are judgments on held-out evidence;
/// [notEnoughData] is a rejected fit with no held-out comparison to show;
/// [notAttempted] means no calibration attempt has been seen yet.
enum CalibrationVerdict {
  /// The fitted parameters beat the published ones by at least
  /// [FsrsCalibration.significanceThreshold] on both held-out penalties.
  personalizedWin,

  /// The fit was accepted and runs the scheduler, but its edge over the
  /// model it replaced is thinner than the threshold this calibration
  /// records - calling it "better" would sell noise to the user. The
  /// optimizer's own gate cannot produce this state: acceptance and this
  /// verdict share one predicate, so every accepted fit clears the bar it
  /// was judged against. It remains a safety state for hand-built or future
  /// stored calibrations whose acceptance bar differs from
  /// [FsrsCalibration.requiredRelativeImprovement].
  notMeasurable,

  /// A held-out comparison existed and the fit failed the adoption bar; the
  /// model it replaced keeps running.
  defaultsConfirmed,

  /// The attempt was refused before any held-out comparison could be scored
  /// - there is nothing on the curve the window could test, so there is no
  /// verdict to print, only the blocker. See [CalibrationBlocker] for which
  /// one.
  notEnoughData,

  /// No calibration has been attempted in this app run yet.
  notAttempted,
}

/// Why a calibration attempt stopped before it could produce a held-out
/// verdict. Carried as a typed field so the card never parses the English
/// `reason` string and never has to guess between "not enough reviews" and
/// "enough reviews, but the recent window cannot test a curve".
enum CalibrationBlocker {
  /// No blocker: the attempt reached a verdict.
  none,

  /// Fewer informative graded reviews than the activation floor.
  belowFloor,

  /// The history has enough informative reviews, but no recent window holds
  /// the required forget/recall mix, so nothing can verify a fit.
  holdoutMix,

  /// Too few training reviews remain after the holdout to identify even one
  /// parameter tier.
  tierTooThin,

  /// The fit was scored on a held-out window and did not clear the adoption
  /// bar, so the model it replaced keeps running.
  notImproved,
}

/// Relative reduction from [baseline] to [attempt], the one formula the
/// adoption gate and [FsrsCalibration]'s display getters share. A non-positive
/// baseline has no meaningful relative improvement, so it reads 0.
double relativeImprovement(double baseline, double attempt) =>
    baseline <= 0 ? 0 : (baseline - attempt) / baseline;

/// One point of the reliability curve: the held-out reviews whose predicted
/// recall fell inside `[lower, upper)`, and what actually happened among them.
class CalibrationBin {
  const CalibrationBin({
    required this.lower,
    required this.upper,
    required this.predicted,
    required this.observed,
    required this.count,
  });

  /// Probability interval this bin covers, `[lower, upper)`.
  final double lower;
  final double upper;

  /// Mean predicted recall of the reviews in the bin.
  final double predicted;

  /// Fraction of the reviews in the bin the user actually recalled.
  final double observed;

  /// How many held-out reviews fell in this bin.
  final int count;

  /// Builds the reliability curve of a set of predictions in [binCount]
  /// equal-width probability bins. Empty bins are dropped, so the curve only
  /// shows where evidence exists.
  static List<CalibrationBin> curve(
    Iterable<({double predicted, bool recalled})> observations, {
    int binCount = 10,
  }) {
    assert(binCount > 0, 'a curve needs at least one bin');
    final counts = List<int>.filled(binCount, 0);
    final predicted = List<double>.filled(binCount, 0);
    final observed = List<double>.filled(binCount, 0);
    for (final observation in observations) {
      final p = observation.predicted.clamp(0.0, 1.0);
      final index = math.min(binCount - 1, (p * binCount).floor());
      counts[index] += 1;
      predicted[index] += p;
      observed[index] += observation.recalled ? 1 : 0;
    }
    return [
      for (var i = 0; i < binCount; i++)
        if (counts[i] > 0)
          CalibrationBin(
            lower: i / binCount,
            upper: (i + 1) / binCount,
            predicted: predicted[i] / counts[i],
            observed: observed[i] / counts[i],
            count: counts[i],
          ),
    ];
  }

  /// Expected calibration error: the count-weighted mean absolute gap
  /// between the predicted recall and the observed recall rate. Zero is a
  /// perfectly calibrated window; this is a *measurement of the window*, not
  /// a second acceptance gate - the optimizer's decision stays the two
  /// penalties it always used.
  static double expectedError(List<CalibrationBin> bins) {
    var total = 0;
    var weighted = 0.0;
    for (final bin in bins) {
      total += bin.count;
      weighted += bin.count * (bin.observed - bin.predicted).abs();
    }
    return total == 0 ? 0 : weighted / total;
  }
}

/// Outcome of one calibration attempt, including the evidence for it.
///
/// [parameters] is always safe to hand to [FSRS]: the fitted vector when
/// [personalized] is true, the model this attempt would otherwise replace
/// when it is false.
class FsrsCalibration {
  const FsrsCalibration({
    required this.parameters,
    required this.personalized,
    required this.reason,
    required this.informativeEvents,
    required this.trainEvents,
    required this.holdoutEvents,
    required this.holdoutLapses,
    required this.fittedParameters,
    required this.defaultHoldoutLogLoss,
    required this.calibratedHoldoutLogLoss,
    required this.defaultHoldoutBrier,
    required this.calibratedHoldoutBrier,
    this.gradedEvents = 0,
    this.requiredInformativeEvents = FsrsOptimizer.defaultMinInformativeEvents,
    this.reliability = const [],
    this.attemptedHoldoutLogLoss,
    this.attemptedHoldoutBrier,
    this.blocker = CalibrationBlocker.none,
    this.requiredRelativeImprovement =
        FsrsOptimizer.defaultMinRelativeImprovement,
  });

  /// The parameters to run [FSRS] with.
  final FSRSParameters parameters;

  /// Whether the fitted vector beat the model it replaces on held-out reviews.
  final bool personalized;

  /// Why the fit was accepted or rejected. Human-readable English, for logs
  /// and tests - not UI copy.
  final String reason;

  /// Graded reviews that could speak to the curve (a whole-day gap behind
  /// them). Zero means the history has nothing to fit.
  final int informativeEvents;

  final int trainEvents;
  final int holdoutEvents;

  /// How many of the held-out reviews the user reported forgetting. Zero
  /// means the window cannot tell a calibrated curve from an over-optimistic
  /// one, and the fit is refused.
  final int holdoutLapses;

  /// How many parameters the search was allowed to move, from the size of the
  /// training set: one per four training reviews, up to fifteen identifiable
  /// shape/stability terms, plus the hard-keyed pair when the training window
  /// also holds enough hard grades.
  final int fittedParameters;

  /// Mean log-loss on the held-out reviews: what the app's memory model
  /// "cost" when predicting the user's recorded recalls. Lower is better.
  ///
  /// [defaultHoldoutLogLoss] scores the model this attempt would replace
  /// (the published defaults for the aggregate fit, the aggregate fit for a
  /// lesson). [calibratedHoldoutLogLoss] scores the model that actually runs:
  /// the fitted vector when accepted, the fallback when refused.
  final double defaultHoldoutLogLoss;
  final double calibratedHoldoutLogLoss;

  /// The same comparison under the Brier score, which weights by how far the
  /// predicted probability missed rather than by surprise alone.
  final double defaultHoldoutBrier;
  final double calibratedHoldoutBrier;

  /// The fitted vector's own scores on the held-out window, kept even when
  /// the adoption gate refused it. Null when no fit was scored (below the
  /// floor, no usable holdout window, too thin a tier).
  ///
  /// This exists so the evidence card can print what it actually judged: on
  /// a rejection, [calibratedHoldoutLogLoss] is the deployed fallback's score
  /// and would otherwise make the refused fit look identical to the model
  /// that replaced it.
  final double? attemptedHoldoutLogLoss;
  final double? attemptedHoldoutBrier;

  /// Why the attempt stopped before a verdict, if it did. A typed answer so
  /// the card can distinguish "not enough reviews" from "enough reviews, but
  /// the recent window cannot test a curve" without parsing [reason].
  final CalibrationBlocker blocker;

  /// The adoption bar this attempt answered to. The optimizer passes its own
  /// [FsrsOptimizer.minRelativeImprovement] here, so a custom gate and the
  /// card's win threshold cannot disagree.
  final double requiredRelativeImprovement;

  /// Graded reviews with a usable grade and timestamp, including the
  /// same-day repeats and chain heads the curve cannot read. [informativeEvents]
  /// is the part that can speak to the curve; [coverage] is that fraction.
  ///
  /// Zero means the caller did not say (a hand-built calibration in a test, a
  /// stored row from before this field existed), and [coverage] then reads 0.
  final int gradedEvents;

  /// The informative-review floor this attempt answered to. The card uses it
  /// to say how far a thin history is from earning a fit, without hard-coding
  /// the product floor in the widget.
  final int requiredInformativeEvents;

  /// The reliability curve of the model that actually runs, on exactly the
  /// held-out reviews the two penalties above score: [CalibrationBin.curve]'s
  /// bins, empty when there was no window to measure.
  final List<CalibrationBin> reliability;

  /// The fraction of the graded history the curve can read. A chain head has
  /// no wait behind it, and a same-day repeat has R == 1 under every
  /// parameter set, so neither can train or test the fit.
  double get coverage {
    if (gradedEvents <= 0) return 0;
    return (informativeEvents / gradedEvents).clamp(0, 1);
  }

  /// How far the running model's predicted recall sat from the observed
  /// recall rate across the held-out window. See
  /// [CalibrationBin.expectedError]; zero when nothing was measured.
  double get expectedCalibrationError =>
      CalibrationBin.expectedError(reliability);

  /// The product's adoption bar: a holdout difference below this relative
  /// improvement is noise, not a calibration. This is the same 2% the
  /// optimizer's default gate applies
  /// ([FsrsOptimizer.defaultMinRelativeImprovement]). A custom optimizer may
  /// pass a different bar through [requiredRelativeImprovement]; the card
  /// always renders the attempt's own value.
  static const double significanceThreshold =
      FsrsOptimizer.defaultMinRelativeImprovement;

  /// Fractional reduction in held-out log-loss (0 when nothing was gained).
  double get logLossImprovement =>
      relativeImprovement(defaultHoldoutLogLoss, calibratedHoldoutLogLoss);

  /// The same comparison under Brier, so a win must hold on surprise *and*
  /// on raw distance, not just one of them.
  double get brierImprovement =>
      relativeImprovement(defaultHoldoutBrier, calibratedHoldoutBrier);

  /// The two holdout gains exactly as they are displayed, rounded once by
  /// the owner of the numbers so the card merely prints them.
  int get displayedLogLossGain => (logLossImprovement * 100).round();
  int get displayedBrierGain => (brierImprovement * 100).round();

  /// The one judgment the card renders: which of the honest outcomes these
  /// held-out numbers support. This getter is the single owner of the whole
  /// state decision - nothing else decides between the states.
  ///
  /// A blocker state always wins over the stored numbers: an attempt that
  /// never reached a held-out comparison is [CalibrationVerdict.notEnoughData]
  /// (no evidence, no verdict), and a scored-but-refused attempt is
  /// [CalibrationVerdict.defaultsConfirmed] (the fallback that actually runs
  /// was not beaten). A winner is claimed only when *both* penalties clear
  /// this attempt's own [requiredRelativeImprovement]. An accepted fit under
  /// a looser custom gate can still read [CalibrationVerdict.notMeasurable];
  /// the default 2% gate cannot produce that state.
  CalibrationVerdict get verdict {
    if (blocker != CalibrationBlocker.none) {
      return blocker == CalibrationBlocker.notImproved
          ? CalibrationVerdict.defaultsConfirmed
          : CalibrationVerdict.notEnoughData;
    }
    if (holdoutEvents == 0) {
      return CalibrationVerdict.notEnoughData;
    }
    if (!personalized) {
      return CalibrationVerdict.defaultsConfirmed;
    }
    final measurable = logLossImprovement >= requiredRelativeImprovement &&
        brierImprovement >= requiredRelativeImprovement;
    return measurable
        ? CalibrationVerdict.personalizedWin
        : CalibrationVerdict.notMeasurable;
  }

  @override
  String toString() => 'FsrsCalibration(personalized=$personalized, '
      'blocker=${blocker.name}, '
      'events=$informativeEvents, train=$trainEvents, holdout=$holdoutEvents, '
      'params=$fittedParameters, '
      'logLoss=${defaultHoldoutLogLoss.toStringAsFixed(4)} -> '
      '${calibratedHoldoutLogLoss.toStringAsFixed(4)}, reason="$reason")';
}

/// The card's read of a calibration attempt, including the attempts that
/// never produced one. Lives beside the fitted evidence because nothing
/// else may decide what the evidence card shows.
extension FsrsCalibrationCard on FsrsCalibration? {
  CalibrationVerdict get cardVerdict {
    final fit = this;
    if (fit == null) {
      return CalibrationVerdict.notAttempted;
    }
    return fit.verdict;
  }
}

/// The lesson-wise outcome of one calibration pass.
///
/// One aggregate fit decides the fallback level, and the lessons whose own
/// graded history passed the same acceptance gates run curves fitted only
/// to themselves. There is no third source of parameters: a lesson without
/// a verified own fit runs exactly what it ran before lesson-fitting
/// existed, so a thin lesson can never schedule a curve no window could
/// verify.
class FsrsLessonModels {
  const FsrsLessonModels({
    required this.global,
    required this.ownedByLesson,
  });

  /// The aggregate fit: the fallback for every lesson, and the model the
  /// analytics and retention passes run when a lesson has no verified own
  /// fit. Lesson-fitting replaces it only where a lesson's own replay passed
  /// the same gates.
  final FsrsCalibration global;

  /// Lesson ids whose own graded history passed the optimizer's acceptance
  /// gates; each entry is the parameters fitted to that lesson only.
  final Map<int, FSRSParameters> ownedByLesson;

  /// The model a lesson runs on: its own fit when it owns one, else the
  /// aggregate outcome - the fitted vector when the global fit is
  /// personalized, the published defaults when it was refused. NULL means
  /// an unknown lesson, which by definition owns nothing.
  FSRSParameters parametersFor(int? lessonId) =>
      (lessonId == null ? null : ownedByLesson[lessonId]) ?? global.parameters;
}

/// One review in a lesson's graded chain, ready for a FSRS replay.
class _Step {
  const _Step({
    required this.start,
    required this.elapsedDays,
    required this.grade,
  });

  final DateTime start;

  /// Whole days since the previous graded review of the same lesson, clamped
  /// to the range FSRS itself accepts.
  final int elapsedDays;
  final FSRSGrade grade;
}

/// A lesson's graded reviews, oldest first.
class _Chain {
  _Chain(this.steps);

  final List<_Step> steps;
}

/// One scored review: the model predicts recall here, the user answered here.
class _Event {
  const _Event({required this.chain, required this.step});

  final int chain;
  final int step;
}

/// Mean log-loss and Brier score over a set of events.
class _Score {
  const _Score(this.logLoss, this.brier);

  static const _Score zero = _Score(0, 0);

  final double logLoss;
  final double brier;
}

/// Fits [FSRSParameters] to one user's own graded review history.
///
/// Deterministic and dependency-free. Search is a bounded coordinate descent
/// (coarse scan, then golden-section refinement) over the parameters the
/// history can identify, with a held-out gate on acceptance - see the file
/// header for why each of those is there.
class FsrsOptimizer {
  const FsrsOptimizer({
    this.minInformativeEvents = defaultMinInformativeEvents,
    this.minHoldoutEvents = defaultMinHoldoutEvents,
    this.minHoldoutLapses = defaultMinHoldoutLapses,
    this.minHoldoutRecalls = defaultMinHoldoutRecalls,
    this.minRelativeImprovement = defaultMinRelativeImprovement,
    this.holdoutShare = 0.33,
    this.maxHoldoutShare = 0.6,
    this.sweeps = 3,
    this.coarseSteps = 9,
    this.refineSteps = 18,
    this.maxGradedSessions = 600,
  }) : assert(coarseSteps >= 2, 'a coarse scan needs two endpoints');

  /// The product activation floor: a fit is attempted only after 48
  /// informative graded reviews. Below this the "personalised" curve would
  /// rest on too little of the user's own behaviour to be worth the switch -
  /// and, more importantly, too little to verify on a held-out tail.
  static const int defaultMinInformativeEvents = 48;

  /// Reviews the acceptance gate reads. Eight is the smallest window that
  /// can hold the required 2 lapses and 6 recalls; at the 48-review floor
  /// the 33% tail is 16 reviews.
  static const int defaultMinHoldoutEvents = 8;

  /// Forgotten reviews the held-out window must contain. Below this the
  /// window is a run of easy recalls and cannot test the forgetting curve.
  static const int defaultMinHoldoutLapses = 2;

  /// Remembered reviews the held-out window must contain, so the gate cannot
  /// be passed by a model that predicts forgetting for everything.
  static const int defaultMinHoldoutRecalls = 6;

  /// How much better than the model it replaces the fit must be on the
  /// held-out reviews before it is adopted, on *both* log-loss and Brier.
  /// Two percent is the same bar [FsrsCalibration.significanceThreshold]
  /// applies to the card's verdict, so the scheduler and the evidence card
  /// cannot disagree about what counts as a win. Exactly 2% clears the bar;
  /// [meetsAdoptionBar] is the one predicate both sides can use.
  static const double defaultMinRelativeImprovement = 0.02;

  /// Whether an attempted fit is at least [minRelativeImprovement] better
  /// than its baseline on both penalties. The boundary is inclusive: a gain
  /// of exactly the bar is adopted, matching
  /// [FsrsCalibration]'s `>=` verdict.
  static bool meetsAdoptionBar({
    required double baselineLogLoss,
    required double attemptedLogLoss,
    required double baselineBrier,
    required double attemptedBrier,
    required double minRelativeImprovement,
  }) {
    return relativeImprovement(baselineLogLoss, attemptedLogLoss) >=
            minRelativeImprovement &&
        relativeImprovement(baselineBrier, attemptedBrier) >=
            minRelativeImprovement;
  }

  /// This attempt's activation floor; defaults to
  /// [defaultMinInformativeEvents]. A custom value exists only so tests can
  /// exercise the plumbing below the product floor.
  final int minInformativeEvents;

  /// This attempt's minimum held-out window. See [defaultMinHoldoutEvents].
  final int minHoldoutEvents;

  /// This attempt's required held-out forgets. See [defaultMinHoldoutLapses].
  final int minHoldoutLapses;

  /// This attempt's required held-out recalls. See [defaultMinHoldoutRecalls].
  final int minHoldoutRecalls;

  /// This attempt's acceptance margin. See
  /// [defaultMinRelativeImprovement].
  final double minRelativeImprovement;

  /// Fraction of the most recent informative reviews held out.
  final double holdoutShare;

  /// How far the held-out window may grow backwards while it still contains
  /// neither a forget nor a recall. A thin history rarely has both in a fixed
  /// tail; widening the *evidence* is honest, weakening the test is not.
  final double maxHoldoutShare;

  /// Coordinate-descent passes over the fitted parameters.
  final int sweeps;

  /// Points evaluated per parameter in the coarse pass of each sweep.
  final int coarseSteps;

  /// Golden-section iterations applied inside the best coarse bracket.
  final int refineSteps;

  /// Most recent graded reviews the fit may use. A heavy history keeps its
  /// recent shape (which is what the model is asked to predict forward), and
  /// the search stays bounded: the measured cost is ~2 ms per review at the
  /// default settings (~0.3 s for 144 reviews), paid only when the graded
  /// history actually changes. A chain's trimmed head is re-treated as the
  /// first review of that lesson, so a years-long history is fitted slightly
  /// optimistically - acceptable for a model whose job is the next interval,
  /// not a reconstruction of the past.
  final int maxGradedSessions;

  /// Parameters the fit may search, most supportable first, by index into the
  /// 21-value list. The list is a *priority* order, not a fixed set: how many
  /// of these the search actually touches follows from the size of the
  /// training set (see [_fittedFor]), so a thin history fits two numbers
  /// instead of seventeen.
  ///
  /// `w1` (the Hard stability seed) and `w15` (the hard penalty) sit outside
  /// this list and join only through [_hardTier] - the quality dialog only
  /// started recording "hard" grades with the fourth rating option, so a
  /// history must show enough of them before a search dimension keyed to
  /// hard events can move anything but noise. `w17`/`w18` are absent for the
  /// structural reason - they only fire on the zero-day gaps the fit
  /// excludes.
  static const List<int> _bySupport = [
    2, 8, 9, // initial stability for "good", then how a success grows it
    0, 3, 10, // the "again" and "easy" seeds, then growth damping
    4, 5, 11, // initial difficulty, then stability after a lapse
    6, 7, 12, 13, 14, // difficulty update, remaining lapse terms
    16, // easy bonus
    20, // the forgetting curve's own decay (FSRS-6)
    19, // same-day exponent: only a chain with same-day steps speaks for it
  ];

  /// The hard parameters, appended to the tier only when the training
  /// history actually speaks for them (see [_hardEventsNeeded]). They come
  /// last: a hard event is the rarest kind, so they are the first to lose
  /// their slot when the history thins.
  static const List<int> _hardParams = [1, 15];

  /// Hard-grade events the training window needs before w1/w15 may move.
  /// Below this the fit would be extrapolating a grade the history barely
  /// demonstrates - the same reasoning as the forget/recall mix the
  /// held-out gate requires.
  static const int _hardEventsNeeded = 8;

  /// Graded reviews the search wants behind each parameter it fits. A
  /// 40-review training window supports ten numbers; a 68-review one,
  /// seventeen.
  static const int _reviewsPerParameter = 4;

  /// Reviews at which the model has earned the full trust region: the fifteen
  /// FSRS-5 lines ([_reviewsPerParameter] x 15). The two FSRS-6 slots and the
  /// hard pair ride the same leash instead of raising the bar every existing
  /// history already had to clear.
  static const int _richHistoryEvents = _reviewsPerParameter * 15;

  List<int> _fittedFor(int trainEvents) => _bySupport
      .take(math.min(_bySupport.length, trainEvents ~/ _reviewsPerParameter))
      .toList(growable: false);

  /// The tier the search actually runs: the support-ordered list, plus the
  /// hard pair only when the training window holds enough hard grades to
  /// make moving w1/w15 evidence rather than noise. Counts as two extra
  /// parameters, so a history fitting fifteen numbers now needs the same
  /// richness again in hard events before the pair joins.
  List<int> _tierFor(int trainEvents, int hardEvents) {
    final base = _fittedFor(trainEvents);
    if (hardEvents < _hardEventsNeeded) return base;
    return [...base, ..._hardParams];
  }

  /// How far the search may move a parameter, as a fraction of its trust
  /// region. Shrinkage toward the published values: full width once the
  /// history is rich, a third of it while the fit rests on a handful of
  /// reviews, so a thin history can nudge the curve rather than redraw it.
  double _leashFor(int trainEvents) =>
      (trainEvents / _richHistoryEvents).clamp(0.35, 1.0);

  /// Trust region around each published value, as a fraction of it. Initial
  /// stabilities differ most between people (a lesson that takes one learner
  /// days to encode takes hours for another), so they get the wider region;
  /// the shape parameters move less.
  static const double _wideLow = 0.1;
  static const double _wideHigh = 4.0;
  static const double _narrowLow = 0.5;
  static const double _narrowHigh = 2.0;

  /// Parameters whose range is the model's own, not a multiple of the
  /// published default. FSRS-6's decay (w20) is the reason: its default sits
  /// near the floor of a 0.1-0.8 range, so a multiplicative region could
  /// never reach the decays real learners show. w19's meaningful floor is
  /// 0.01 - the reference optimizer's own bound when short-term scheduling
  /// is on.
  static const Map<int, ({double low, double high})> _absoluteBounds = {
    19: (low: 0.01, high: 0.5),
    20: (low: 0.1, high: 0.8),
  };

  FsrsCalibration calibrate({
    required List<ReviewSession> gradedSessions,
    FSRSParameters defaults = const FSRSParameters(),
    FSRSParameters? baseline,
  }) {
    final chains = _buildChains(gradedSessions);
    final events = _buildEvents(chains);
    final all = _indexRange(events.length);
    // The model this attempt would replace. For the aggregate fit that is
    // the published list; for a lesson it is the aggregate model the lesson
    // would otherwise run. The search always seeds and leashes around
    // [defaults] - passing a fitted fallback into the search region would
    // both shrink the lesson's own chance to prove itself and couple two
    // independently verified curves.
    final fallback = baseline ?? defaults;

    if (events.length < minInformativeEvents) {
      return _rejected(
        fallback,
        chains,
        events,
        all,
        'only ${events.length} informative graded reviews '
        '(need $minInformativeEvents)',
        blocker: CalibrationBlocker.belowFloor,
      );
    }

    // Hold out the most recent reviews: the fit is judged on exactly the part
    // of the history it was not allowed to train on. A window the user
    // breezed through cannot judge anything - a model that predicts "recalled"
    // for everything scores a near-zero loss there, and any tweak that keeps
    // it near zero looks like a win - so the window widens backwards, never
    // into the training set, until it holds both a forget and a recall (or
    // reaches [maxHoldoutShare], where the honest answer is that this history
    // cannot verify a fit at all).
    var holdoutCount = math.max(
      minHoldoutEvents,
      (events.length * holdoutShare).round(),
    );
    final maxHoldout = math.max(
      minHoldoutEvents,
      (events.length * maxHoldoutShare).round(),
    );
    late List<int> holdoutIndices;
    late int holdoutLapses;
    late int holdoutRecalls;
    while (true) {
      if (holdoutCount >= events.length) {
        return _rejected(
          fallback,
          chains,
          events,
          all,
          'every informative review would be held out',
          blocker: CalibrationBlocker.holdoutMix,
        );
      }
      holdoutIndices = all.sublist(events.length - holdoutCount);
      holdoutLapses =
          holdoutIndices.where((i) => _forgot(events[i], chains)).length;
      holdoutRecalls = holdoutIndices.length - holdoutLapses;
      if (holdoutLapses >= minHoldoutLapses &&
          holdoutRecalls >= minHoldoutRecalls) {
        break;
      }
      if (holdoutCount >= maxHoldout) {
        return _rejected(
          fallback,
          chains,
          events,
          all,
          'no held-out window up to $maxHoldout reviews holds both a forget '
          'and a recall ($holdoutRecalls recalled, $holdoutLapses forgotten)',
          blocker: CalibrationBlocker.holdoutMix,
          holdoutEvents: holdoutIndices.length,
          holdoutLapses: holdoutLapses,
        );
      }
      holdoutCount = math.min(
        maxHoldout,
        math.max(holdoutCount + 1, (holdoutCount * 3) ~/ 2),
      );
    }

    final trainIndices = all.sublist(0, events.length - holdoutCount);
    final hardEvents = trainIndices
        .where(
          (i) =>
              chains[events[i].chain].steps[events[i].step].grade ==
              FSRSGrade.hard,
        )
        .length;
    final tier = _tierFor(trainIndices.length, hardEvents);
    if (tier.isEmpty) {
      return _rejected(
        fallback,
        chains,
        events,
        all,
        'only ${trainIndices.length} reviews left to fit on (need '
        '$_reviewsPerParameter per parameter)',
        blocker: CalibrationBlocker.tierTooThin,
      );
    }

    final fittedW = _fit(
      chains: chains,
      events: events,
      trainIndices: trainIndices,
      defaults: defaults.w,
      fitted: tier,
      leash: _leashFor(trainIndices.length),
    );

    final baselineScore = _score(fallback.w, chains, events, holdoutIndices);
    final fitted = _score(fittedW, chains, events, holdoutIndices);
    // Both scores must clear the same relative margin: log-loss punishes
    // confident mistakes, Brier punishes being wrong on the events the model
    // was unsure about. A fit that only games one of them is not a
    // calibration, and a fit that wins by less than the card's threshold is
    // one the card would call noise while the scheduler ran it. The same
    // predicate accepts exactly 2.0%, matching the card's `>=`.
    final improved = FsrsOptimizer.meetsAdoptionBar(
      baselineLogLoss: baselineScore.logLoss,
      attemptedLogLoss: fitted.logLoss,
      baselineBrier: baselineScore.brier,
      attemptedBrier: fitted.brier,
      minRelativeImprovement: minRelativeImprovement,
    );

    return FsrsCalibration(
      parameters:
          improved ? FSRSParameters(w: fittedW) : FSRSParameters(w: fallback.w),
      personalized: improved,
      reason: improved
          ? 'fitted on ${trainIndices.length} reviews; held-out log-loss '
              'improved by '
              '${_percent(baselineScore.logLoss, fitted.logLoss)}%, Brier by '
              '${_percent(baselineScore.brier, fitted.brier)}% '
              '($holdoutRecalls recalled, $holdoutLapses forgotten)'
          : 'fitted parameters did not beat the fallback on the '
              'held-out reviews ($holdoutRecalls recalled, '
              '$holdoutLapses forgotten)',
      informativeEvents: events.length,
      trainEvents: trainIndices.length,
      holdoutEvents: holdoutIndices.length,
      holdoutLapses: holdoutLapses,
      fittedParameters: tier.length,
      defaultHoldoutLogLoss: baselineScore.logLoss,
      calibratedHoldoutLogLoss:
          improved ? fitted.logLoss : baselineScore.logLoss,
      defaultHoldoutBrier: baselineScore.brier,
      calibratedHoldoutBrier: improved ? fitted.brier : baselineScore.brier,
      attemptedHoldoutLogLoss: fitted.logLoss,
      attemptedHoldoutBrier: fitted.brier,
      blocker:
          improved ? CalibrationBlocker.none : CalibrationBlocker.notImproved,
      requiredRelativeImprovement: minRelativeImprovement,
      gradedEvents: _gradedCount(chains),
      requiredInformativeEvents: minInformativeEvents,
      reliability: CalibrationBin.curve(
        _observations(
          improved ? fittedW : fallback.w,
          chains,
          events,
          holdoutIndices,
        ),
      ),
    );
  }

  /// Lesson-wise calibration over the same flagged graded history.
  ///
  /// Each lesson gets an independent attempt through [calibrate] - the exact
  /// gates the aggregate fit answers to ([minInformativeEvents], the held-out
  /// forget/recall mix, [minRelativeImprovement]) - but judged against the
  /// model it would otherwise run: [FsrsLessonModels.global]'s parameters.
  /// The search still seeds and leashes around the published list, so the
  /// lesson has the same room to prove itself; only the adoption comparison
  /// moves. A lesson that passes runs parameters fitted only to its own
  /// reviews; a lesson that fails runs the aggregate model, which itself
  /// degrades from a verified fit to the published defaults. That is the
  /// product rule: a lesson owns a curve only when that curve is measurably
  /// better than the fallback it replaces - not merely better than the
  /// population average the fallback may itself have beaten. At least 48
  /// informative reviews behind a whole-day gap plus a forget and a recall
  /// in the held-out tail are what a lesson needs before it can own
  /// anything - with the user's real current history (a handful of graded
  /// reviews per lesson, and a recent tail that recalls everything) no
  /// lesson owns a fit, by the same gates the aggregate fit refuses.
  /// Every attempt is pure and bounded by the same 600-review cap, so a
  /// lesson-wise pass costs no more asymptotically than the aggregate one.
  FsrsLessonModels calibrateByLesson({
    required List<ReviewSession> gradedSessions,
  }) {
    final global = calibrate(gradedSessions: gradedSessions);
    final byLesson = <int, List<ReviewSession>>{};
    for (final session in gradedSessions) {
      byLesson.putIfAbsent(session.lessonId, () => []).add(session);
    }
    final owned = <int, FSRSParameters>{};
    for (final entry in byLesson.entries) {
      final attempt = calibrate(
        gradedSessions: entry.value,
        baseline: global.parameters,
      );
      if (attempt.personalized) {
        owned[entry.key] = attempt.parameters;
      }
    }
    return FsrsLessonModels(global: global, ownedByLesson: owned);
  }

  static String _percent(double before, double after) =>
      (relativeImprovement(before, after) * 100).toStringAsFixed(1);

  bool _forgot(_Event event, List<_Chain> chains) =>
      chains[event.chain].steps[event.step].grade == FSRSGrade.again;

  FsrsCalibration _rejected(
    FSRSParameters fallback,
    List<_Chain> chains,
    List<_Event> events,
    List<int> indices,
    String reason, {
    required CalibrationBlocker blocker,
    int holdoutEvents = 0,
    int holdoutLapses = 0,
  }) {
    final score = _score(fallback.w, chains, events, indices);
    return FsrsCalibration(
      parameters: FSRSParameters(w: fallback.w),
      personalized: false,
      reason: reason,
      informativeEvents: events.length,
      trainEvents: 0,
      // The window only carries counts for the holdout-mix state; the card
      // reads them to say what the recent tail actually held. The scores
      // above are not held-out evidence in that case, so no attempted fit
      // scores exist.
      holdoutEvents: holdoutEvents,
      holdoutLapses: holdoutLapses,
      fittedParameters: 0,
      defaultHoldoutLogLoss: score.logLoss,
      calibratedHoldoutLogLoss: score.logLoss,
      defaultHoldoutBrier: score.brier,
      calibratedHoldoutBrier: score.brier,
      blocker: blocker,
      requiredRelativeImprovement: minRelativeImprovement,
      gradedEvents: _gradedCount(chains),
      requiredInformativeEvents: minInformativeEvents,
    );
  }

  /// Every graded review the history holds, including the chain heads and
  /// same-day repeats the events leave out.
  static int _gradedCount(List<_Chain> chains) =>
      chains.fold<int>(0, (sum, chain) => sum + chain.steps.length);

  // --- History shaping ---------------------------------------------------

  /// Groups graded reviews into per-lesson chains, oldest first. Sessions
  /// without a usable grade or timestamp cannot train the model and are
  /// dropped - the same rows [AdaptiveMemoryService] and [AnalyticsService]
  /// leave out of their replays.
  ///
  /// Each step's elapsed time is [fsrsGapDays] - the previous review's
  /// completion to this one's - so the fit is trained on the same wait the
  /// queue's due dates advance by and the other replays measure.
  ///
  /// Events are indexed in chain-then-time order and the held-out tail is the
  /// tail of that order: chains are walked oldest first, so the last events
  /// are the lesson's most recent reviews. See [_orderedEvents].
  List<_Chain> _buildChains(List<ReviewSession> sessions) {
    final byLesson =
        <int, List<({DateTime start, DateTime end, FSRSGrade grade})>>{};
    for (final session in sessions) {
      final grade = FSRSGrade.fromQuality(session.quality);
      if (grade == null) continue;
      final start = DateTime.tryParse(session.startTime);
      final end = DateTime.tryParse(session.endTime);
      if (start == null || end == null) continue;
      byLesson
          .putIfAbsent(session.lessonId, () => [])
          .add((start: start, end: end, grade: grade));
    }

    // Keep the most recent graded reviews when the history is very long.
    var total = 0;
    for (final list in byLesson.values) {
      total += list.length;
    }
    if (total > maxGradedSessions) {
      final flat =
          <({int lessonId, DateTime start, DateTime end, FSRSGrade grade})>[];
      for (final entry in byLesson.entries) {
        for (final item in entry.value) {
          flat.add(
            (
              lessonId: entry.key,
              start: item.start,
              end: item.end,
              grade: item.grade,
            ),
          );
        }
      }
      flat.sort((a, b) => a.start.compareTo(b.start));
      final kept = flat.sublist(flat.length - maxGradedSessions);
      byLesson.clear();
      for (final item in kept) {
        byLesson
            .putIfAbsent(item.lessonId, () => [])
            .add((start: item.start, end: item.end, grade: item.grade));
      }
    }

    final chains = <_Chain>[];
    for (final entries in byLesson.values) {
      entries.sort((a, b) => a.start.compareTo(b.start));
      final steps = <_Step>[];
      DateTime? previousEnd;
      for (final entry in entries) {
        final last = previousEnd;
        steps.add(
          _Step(
            start: entry.start,
            elapsedDays: last == null
                ? 0
                : fsrsGapDays(previousEnd: last, nextEnd: entry.end),
            grade: entry.grade,
          ),
        );
        previousEnd = entry.end;
      }
      chains.add(_Chain(steps));
    }
    return chains;
  }

  /// Every review that can score the curve: a whole day or more after the
  /// previous review of the same lesson. Ordered by time across lessons, so
  /// the held-out tail really is the most recent work.
  List<_Event> _buildEvents(List<_Chain> chains) {
    final events = <_Event>[];
    for (var c = 0; c < chains.length; c++) {
      final steps = chains[c].steps;
      for (var k = 1; k < steps.length; k++) {
        if (steps[k].elapsedDays < 1) continue;
        events.add(_Event(chain: c, step: k));
      }
    }
    events.sort((a, b) {
      final at = chains[a.chain].steps[a.step].start;
      final bt = chains[b.chain].steps[b.step].start;
      return at.compareTo(bt);
    });
    return events;
  }

  List<int> _indexRange(int length) =>
      List<int>.generate(length, (i) => i, growable: false);

  // --- Scoring ----------------------------------------------------------

  /// Replays every chain once under [w] and returns the mean log-loss and
  /// Brier score of the recall each event actually recorded.
  ///
  /// The replay is the app's own: seed from the first grade, advance by the
  /// real whole-day gap, read retrievability before the next review. That is
  /// what `AnalyticsService._fsrsRetention` does for warnings, so a fitted
  /// vector improves the model the app actually consults.
  _Score _score(
    List<double> w,
    List<_Chain> chains,
    List<_Event> events,
    List<int> indices,
  ) {
    if (indices.isEmpty) return _Score.zero;
    final fsrs = FSRS(FSRSParameters(w: w));
    final wanted = indices.toSet();
    final eventsByChain = <int, List<int>>{};
    for (var i = 0; i < events.length; i++) {
      if (!wanted.contains(i)) continue;
      eventsByChain.putIfAbsent(events[i].chain, () => []).add(i);
    }

    var logLoss = 0.0;
    var brier = 0.0;
    var count = 0;
    for (final entry in eventsByChain.entries) {
      final steps = chains[entry.key].steps;
      final atStep = <int, List<int>>{};
      for (final i in entry.value) {
        atStep.putIfAbsent(events[i].step, () => []).add(i);
      }
      var state = fsrs.initState();
      for (var k = 0; k < steps.length; k++) {
        if (k > 0) {
          state = state.copyWith(elapsedDays: steps[k].elapsedDays);
        }
        final here = atStep[k];
        if (here != null) {
          final p = _probability(fsrs, state);
          final recalled = steps[k].grade == FSRSGrade.again ? 0.0 : 1.0;
          logLoss +=
              -(recalled * math.log(p) + (1 - recalled) * math.log(1 - p));
          brier += (p - recalled) * (p - recalled);
          count += 1;
        }
        state = fsrs.repeat(state, steps[k].grade).state;
      }
    }
    if (count == 0) return _Score.zero;
    return _Score(logLoss / count, brier / count);
  }

  /// The same replay as [_score], but keeping each held-out prediction and
  /// its outcome so the reliability curve can bin them. Called once per
  /// attempt, for the model that actually deploys - never inside the search.
  List<({double predicted, bool recalled})> _observations(
    List<double> w,
    List<_Chain> chains,
    List<_Event> events,
    List<int> indices,
  ) {
    if (indices.isEmpty) return const [];
    final fsrs = FSRS(FSRSParameters(w: w));
    final wanted = indices.toSet();
    final eventsByChain = <int, List<int>>{};
    for (var i = 0; i < events.length; i++) {
      if (!wanted.contains(i)) continue;
      eventsByChain.putIfAbsent(events[i].chain, () => []).add(i);
    }

    final observations = <({double predicted, bool recalled})>[];
    for (final entry in eventsByChain.entries) {
      final steps = chains[entry.key].steps;
      final atStep = <int, List<int>>{};
      for (final i in entry.value) {
        atStep.putIfAbsent(events[i].step, () => []).add(i);
      }
      var state = fsrs.initState();
      for (var k = 0; k < steps.length; k++) {
        if (k > 0) {
          state = state.copyWith(elapsedDays: steps[k].elapsedDays);
        }
        if (atStep.containsKey(k)) {
          observations.add(
            (
              predicted: _probability(fsrs, state),
              recalled: steps[k].grade != FSRSGrade.again,
            ),
          );
        }
        state = fsrs.repeat(state, steps[k].grade).state;
      }
    }
    return observations;
  }

  /// Probability that a review due now is recalled, clamped away from 0 and 1
  /// so an event the model is sure about cannot produce an infinite loss.
  double _probability(FSRS fsrs, FSRSState state) {
    final r = fsrs.getRetrievability(state, state.elapsedDays);
    return r.clamp(1e-4, 1 - 1e-4).toDouble();
  }

  // --- Search -----------------------------------------------------------

  /// Bounded coordinate descent on the training log-loss.
  ///
  /// Deterministic: fixed sweep order, fixed grid, golden-section refinement
  /// inside the best bracket, no randomness anywhere. The same history always
  /// yields the same parameters, so a refit cannot flip a user's schedule on
  /// its own.
  ///
  /// [fitted] is the tier the training set paid for and [leash] shrinks every
  /// region toward the published values, so a thin history searches few
  /// numbers and moves them little.
  List<double> _fit({
    required List<_Chain> chains,
    required List<_Event> events,
    required List<int> trainIndices,
    required List<double> defaults,
    required List<int> fitted,
    required double leash,
  }) {
    final current = List<double>.from(defaults);
    var best = _score(current, chains, events, trainIndices).logLoss;

    double lossWith(int index, double value) {
      final probe = List<double>.from(current);
      probe[index] = value;
      return _score(probe, chains, events, trainIndices).logLoss;
    }

    for (var sweep = 0; sweep < sweeps; sweep++) {
      for (final index in fitted) {
        final region = _region(index, current, defaults, leash: leash);
        if (region.high - region.low < 1e-9) continue;
        final candidate = _minimise(
          (value) => lossWith(index, value),
          region.low,
          region.high,
        );
        final loss = lossWith(index, candidate);
        if (loss < best) {
          best = loss;
          current[index] = candidate;
        }
      }
    }
    return current;
  }

  /// Trust region for one parameter, narrowed by [leash] and intersected with
  /// the monotonicity constraint on the initial stabilities (S0 must not
  /// *decrease* with a better grade, or the model would call an
  /// easily-recalled lesson more fragile than a hard one).
  ({double low, double high}) _region(
    int index,
    List<double> current,
    List<double> defaults, {
    required double leash,
  }) {
    final base = defaults[index];
    final absolute = _absoluteBounds[index];
    if (absolute != null) {
      final low = math.max(
        absolute.low,
        base - (base - absolute.low) * leash,
      );
      final high = math.min(
        absolute.high,
        base + (absolute.high - base) * leash,
      );
      return (low: low, high: math.max(low * 1.0001, high));
    }
    final wide = index <= 3;
    final lowest = base * (wide ? _wideLow : _narrowLow);
    final highest = base * (wide ? _wideHigh : _narrowHigh);
    var low = math.max(1e-4, base - (base - lowest) * leash);
    var high = math.max(low * 1.0001, base + (highest - base) * leash);
    if (index >= 1 && index <= 3) {
      low = math.max(low, current[index - 1]);
    }
    if (index <= 2) {
      high = math.min(high, current[index + 1]);
    }
    if (high <= low) high = low;
    return (low: low, high: high);
  }

  /// Coarse scan of `[low, high]`, then a golden-section refinement of the
  /// best bracket. A few dozen evaluations per parameter, which is all a
  /// history this size can support.
  double _minimise(double Function(double) f, double low, double high) {
    var bestValue = low;
    var bestScore = f(low);
    final step = (high - low) / (coarseSteps - 1);
    for (var i = 1; i < coarseSteps; i++) {
      final value = low + step * i;
      final score = f(value);
      if (score < bestScore) {
        bestScore = score;
        bestValue = value;
      }
    }
    final bracketLow = math.max(low, bestValue - step);
    final bracketHigh = math.min(high, bestValue + step);
    return _goldenSection(f, bracketLow, bracketHigh, refineSteps);
  }

  /// Golden-section search on the (assumed unimodal) bracket around the best
  /// coarse sample. Returns the midpoint of the final interval so the result
  /// is a stable value rather than whichever endpoint happened to be probed
  /// last.
  double _goldenSection(
    double Function(double) f,
    double a,
    double b,
    int iterations,
  ) {
    const phi = 0.6180339887498949;
    var lower = a;
    var upper = b;
    var c = upper - (upper - lower) * phi;
    var d = lower + (upper - lower) * phi;
    var fc = f(c);
    var fd = f(d);
    for (var i = 0; i < iterations; i++) {
      if (fc < fd) {
        upper = d;
        d = c;
        fd = fc;
        c = upper - (upper - lower) * phi;
        fc = f(c);
      } else {
        lower = c;
        c = d;
        fc = fd;
        d = lower + (upper - lower) * phi;
        fd = f(d);
      }
    }
    return (lower + upper) / 2;
  }
}
