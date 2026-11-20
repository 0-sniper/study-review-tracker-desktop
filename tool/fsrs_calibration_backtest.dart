// Per-user FSRS calibration backtest - run through the PRODUCTION path.
//
//   dart run tool/fsrs_calibration_backtest.dart                 # three learners
//   dart run tool/fsrs_calibration_backtest.dart <history.json>  # one real export
//   dart run tool/fsrs_calibration_backtest.dart sweep [seeds]    # volume sweep
//   dart run tool/fsrs_calibration_backtest.dart cv <history.json>  # low-data CV
//   dart run tool/fsrs_calibration_backtest.dart bench [sessions]  # refit cost
//
// `bench` times the refit at the worst shape the app allows (the
// `maxGradedSessions` cap, all informative): on the calling isolate, the way
// the old wiring ran it, and on a background isolate, the way the app runs it
// now. That is the evidence behind moving the fit off the UI thread.
//
// `sweep` is the evidence behind the activation floor: the same expanding
// window protocol at every history size, over several seeds per learner
// profile, so the question "at how many graded reviews does a fit start to
// help rather than guess?" is answered by measurements instead of by taste.
//
// `cv` runs that protocol on a real export and prints a paired bootstrap
// interval for the difference, which is the honest verdict on a history too
// small for a holdout: at twelve events the interval straddles zero, and the
// app keeps the published parameters.
//
// Without an argument it runs three deterministic simulated learners (the
// published-parameter learner, a fast-forgetting one, a durable one) through
// the REAL services: `FsrsOptimizer` fits the memory model to the learner's
// recorded grades, then `AnalyticsService.calculateInsights` (the stats page's
// pass, which owns the HUD risk count, the retention estimates and the
// "next read" card) and `ReviewScheduleService.buildSchedule` (the review
// tab's due dates) run twice - once on the published parameters, once on the
// fitted ones.
//
// The before/after numbers are not the optimizer's own training loss. Each
// learner's future is simulated from the true process behind their grades and
// both models are scored on it: a prospective test neither model has seen.
//
// With an argument it runs a history export instead - same JSON shape as
// tool/retention_backtest.dart (lessons + sessions with quality). Read-only:
// it reads a history and prints, and writes nothing.

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:study_review_tracker/models/lesson.dart';
import 'package:study_review_tracker/models/review_session.dart';
import 'package:study_review_tracker/models/session_digest.dart';
import 'package:study_review_tracker/models/statistics.dart';
import 'package:study_review_tracker/services/adaptive_memory_service.dart';
import 'package:study_review_tracker/services/analytics_service.dart';
import 'package:study_review_tracker/services/fsrs.dart';
import 'package:study_review_tracker/services/fsrs_optimizer.dart';
import 'package:study_review_tracker/services/review_schedule_service.dart';

Future<void> main(List<String> args) async {
  if (args.isNotEmpty && args.first == 'bench') {
    await _runBench(
      sessions: args.length > 1 ? int.tryParse(args[1]) ?? 600 : 600,
    );
    return;
  }
  if (args.isNotEmpty && args.first == 'sweep') {
    _runSweep(seeds: args.length > 1 ? int.tryParse(args[1]) ?? 5 : 5);
    return;
  }
  if (args.isNotEmpty && args.first == 'cv') {
    if (args.length < 2) {
      stderr.writeln('cv needs a history export: cv <history.json>');
      exit(2);
    }
    _runCv(args[1]);
    return;
  }
  if (args.isNotEmpty) {
    _runExport(args.first);
    return;
  }
  for (final learner in _learners) {
    _runLearner(learner);
  }
  stdout.writeln('=' * 78);
  stdout.writeln(
    'Reminder: a simulated learner is how an optimizer is '
    'validated in the absence of',
  );
  stdout.writeln(
    'a real review log - the true process behind the grades is '
    'known, which the app',
  );
  stdout.writeln(
    'never knows. Real-world calibration quality needs a real '
    'history export.',
  );
}

// --- The learners ---------------------------------------------------------

class _Learner {
  const _Learner({
    required this.name,
    required this.truth,
    required this.note,
    this.lessons = 6,
    this.reviewsPerLesson = 14,
    this.gapLowDays = 4,
    this.gapHighDays = 29,
    this.seed = 7,
  });

  final String name;

  /// The parameters the simulated learner's memory actually runs on. The
  /// optimizer is never told them.
  final List<double> truth;
  final String note;
  final int lessons;
  final int reviewsPerLesson;

  /// How long this learner lets a lesson sit between reviews, whatever the
  /// schedule says - the "review discipline" half of the data. A range, not
  /// a constant: reviews land at varying distances, so the recorded grades
  /// carry real information about where the forgetting curve runs.
  final int gapLowDays;
  final int gapHighDays;
  final int seed;

  int gapFor(double unit) =>
      gapLowDays + (unit * (gapHighDays - gapLowDays + 1)).floor();

  /// The same learner with a different history size, for the volume sweep.
  /// Four lessons: [targetEvents] informative reviews per lesson come out as
  /// `reviewsPerLesson - 1` scored events, so the sweep's x-axis is the
  /// number of graded reviews a fit could actually use.
  _Learner withVolume({required int targetEvents, required int seed}) =>
      _Learner(
        name: name,
        truth: truth,
        note: note,
        lessons: 4,
        reviewsPerLesson: (targetEvents / 4).ceil() + 1,
        gapLowDays: gapLowDays,
        gapHighDays: gapHighDays,
        seed: seed,
      );

  /// Slightly generous recall: an unremembered review is recorded "forgot",
  /// a remembered one is usually "normal" and sometimes "easy".
  FSRSParameters get parameters => FSRSParameters(w: truth);
}

List<double> _variant({
  double? s0Again,
  double? s0Good,
  double? s0Easy,
  double? growth,
  double? decay,
  double? lapse,
}) {
  final w = List<double>.from(const FSRSParameters().w);
  if (s0Again != null) w[0] = s0Again;
  if (s0Good != null) w[2] = s0Good;
  if (s0Easy != null) w[3] = s0Easy;
  if (growth != null) w[8] = growth;
  if (decay != null) w[9] = decay;
  if (lapse != null) w[11] = lapse;
  return w;
}

final List<_Learner> _learners = [
  _Learner(
    name: 'average (published parameters)',
    truth: List<double>.from(const FSRSParameters().w),
    note:
        'a learner the published fit already describes - the gate should '
        'not invent personalization',
    seed: 11,
  ),
  _Learner(
    name: 'fast forgetter',
    truth: _variant(
      s0Again: 0.12,
      s0Good: 1.1,
      s0Easy: 5.0,
      growth: 0.32,
      decay: 0.16,
      lapse: 0.9,
    ),
    note:
        'short initial stability and slow growth: the published curve '
        'expects today\'s lesson to survive far longer than it does',
    lessons: 8,
    reviewsPerLesson: 18,
    gapLowDays: 8,
    gapHighDays: 45,
    seed: 23,
  ),
  _Learner(
    name: 'durable learner',
    truth: _variant(
      s0Again: 0.9,
      s0Good: 6.5,
      s0Easy: 28.0,
      growth: 0.75,
      decay: 0.08,
      lapse: 3.4,
    ),
    note:
        'long initial stability and fast growth: the published curve warns '
        'long after this learner has forgotten anything',
    gapLowDays: 3,
    gapHighDays: 16,
    seed: 41,
  ),
];

// --- Simulation -----------------------------------------------------------

/// Deterministic pseudo-random source, so a run is reproducible.
class _Lcg {
  _Lcg(this._state);

  int _state;

  double next() {
    _state = (_state * 1103515245 + 12345) & 0x7fffffff;
    return _state / 0x7fffffff;
  }
}

/// Future reviews simulated per lesson on top of the recorded ones - the
/// prospective test set. Nothing in the fit has seen them.
const int _futureReviews = 6;

/// The learner's history and the reviews that follow it, from ONE continuous
/// walk through the true memory process: the learner studies each lesson on
/// their own rhythm, records what actually happened, and the future is what
/// happens next. The first review of a lesson is a fresh study, recorded
/// "normal" (or sometimes "easy").
({List<ReviewSession> recorded, List<ReviewSession> future}) _simulate(
  _Learner learner,
) {
  final fsrs = FSRS(learner.parameters);
  final rng = _Lcg(learner.seed);
  final recorded = <ReviewSession>[];
  final future = <ReviewSession>[];
  final start = DateTime(2026, 1, 1);
  var sessionId = 1;

  for (var lesson = 1; lesson <= learner.lessons; lesson++) {
    var state = fsrs.initState();
    var moment = start.add(Duration(days: lesson * 2));
    for (var r = 0; r < learner.reviewsPerLesson + _futureReviews; r++) {
      int quality;
      if (r == 0) {
        quality = rng.next() < 0.3 ? 2 : 1;
      } else {
        final gap = learner.gapFor(rng.next());
        moment = moment.add(Duration(days: gap));
        state = state.copyWith(elapsedDays: gap);
        final probability = fsrs.getRetrievability(state, state.elapsedDays);
        quality = rng.next() < probability ? (rng.next() < 0.3 ? 2 : 1) : 0;
      }
      final session = _session(lesson, moment, quality, sessionId++);
      (r < learner.reviewsPerLesson ? recorded : future).add(session);
      state = fsrs.repeat(state, FSRSGrade.fromQuality(quality)!).state;
    }
  }
  recorded.sort((a, b) => a.startTime.compareTo(b.startTime));
  future.sort((a, b) => a.startTime.compareTo(b.startTime));
  return (recorded: recorded, future: future);
}

ReviewSession _session(
  int lessonId,
  DateTime moment,
  int quality,
  int sessionId,
) => ReviewSession(
  sessionId: sessionId,
  lessonId: lessonId,
  startTime: moment.toIso8601String(),
  endTime: moment.add(const Duration(minutes: 25)).toIso8601String(),
  durationSeconds: 1500,
  countsAsReview: true,
  quality: quality,
  reviewRound: 1,
  createdAt: moment.toIso8601String(),
); // --- Scoring --------------------------------------------------------------

/// The model's probability that the review of [lessonId] at [moment] is
/// recalled, replayed from every *graded* review of that lesson before it -
/// including any earlier graded reviews in the pool from after [past], since
/// a learner's later review builds on their earlier one. Null when there is
/// no earlier review to seed the state.
///
/// Deliberately independent of the optimizer's own scorer: scoring a fit with
/// the code that produced it proves nothing. Ungraded reviews stay out of the
/// replay, exactly as they do in the app.
double? _probabilityAt({
  required List<ReviewSession> pool,
  required int lessonId,
  required DateTime moment,
  required FSRSParameters parameters,
}) {
  final mine = <ReviewSession>[
    for (final session in pool)
      if (session.lessonId == lessonId &&
          session.quality != null &&
          DateTime.parse(session.startTime).isBefore(moment))
        session,
  ]..sort((a, b) => a.startTime.compareTo(b.startTime));
  if (mine.isEmpty) return null;

  final fsrs = FSRS(parameters);
  var state = fsrs.initState();
  DateTime? previous;
  for (final session in mine) {
    final start = DateTime.parse(session.startTime);
    if (previous != null) {
      state = state.copyWith(
        elapsedDays: _clamp(start.difference(previous).inDays),
      );
    }
    state = fsrs.repeat(state, FSRSGrade.fromQuality(session.quality)!).state;
    previous = start;
  }
  state = state.copyWith(
    elapsedDays: _clamp(moment.difference(previous!).inDays),
  );
  return _clamped(fsrs.getRetrievability(state, state.elapsedDays));
}

double _clamped(double probability) =>
    probability.clamp(1e-4, 1 - 1e-4).toDouble();

double _logLoss(double probability, bool recalled) =>
    recalled ? -math.log(probability) : -math.log(1 - probability);

double _brier(double probability, bool recalled) =>
    (probability - (recalled ? 1.0 : 0.0)) *
    (probability - (recalled ? 1.0 : 0.0));

/// Mean log-loss and Brier of [parameters] predicting the recall grades the
/// learner actually recorded in [future], given everything in [past].
({double logLoss, double brier, int events}) _prospective(
  List<ReviewSession> past,
  List<ReviewSession> future,
  FSRSParameters parameters,
) {
  final pool = [...past, ...future];
  var logLoss = 0.0;
  var brier = 0.0;
  var events = 0;
  for (final session in future) {
    final probability = _probabilityAt(
      pool: pool,
      lessonId: session.lessonId,
      moment: DateTime.parse(session.startTime),
      parameters: parameters,
    );
    if (probability == null) continue;
    final recalled = session.quality != 0;
    logLoss += _logLoss(probability, recalled);
    brier += _brier(probability, recalled);
    events += 1;
  }
  if (events == 0) return (logLoss: 0, brier: 0, events: 0);
  return (logLoss: logLoss / events, brier: brier / events, events: events);
}

int _clamp(int days) => days < 0 ? 0 : (days > 36500 ? 36500 : days);

// --- The low-data protocol ------------------------------------------------

/// One review a model can be judged on: not the first of its lesson (nothing
/// to predict from) and at least a whole day after the previous one.
class _TestPoint {
  const _TestPoint({
    required this.lessonId,
    required this.moment,
    required this.recalled,
  });

  final int lessonId;
  final DateTime moment;
  final bool recalled;
}

List<_TestPoint> _testPoints(List<ReviewSession> graded) {
  final byLesson = <int, List<ReviewSession>>{};
  for (final session in graded) {
    if (session.quality == null) continue;
    byLesson.putIfAbsent(session.lessonId, () => []).add(session);
  }
  final points = <_TestPoint>[];
  for (final entry in byLesson.values) {
    entry.sort((a, b) => a.startTime.compareTo(b.startTime));
    for (var i = 1; i < entry.length; i++) {
      final moment = DateTime.parse(entry[i].startTime);
      final previous = DateTime.parse(entry[i - 1].startTime);
      if (moment.difference(previous).inDays < 1) continue;
      points.add(
        _TestPoint(
          lessonId: entry[i].lessonId,
          moment: moment,
          recalled: entry[i].quality != 0,
        ),
      );
    }
  }
  points.sort((a, b) => a.moment.compareTo(b.moment));
  return points;
}

/// What the shipped app predicted, review by review, as the history grew.
///
/// The "app" arm is the real behaviour: a calibration trained on everything
/// before the review, used when its gate accepted it and the published
/// parameters when it did not. Every prediction is out of sample - the model
/// is always asked about a review it was not trained on.
class _Window {
  const _Window({
    required this.published,
    required this.app,
    required this.publishedBrier,
    required this.appBrier,
    required this.accepted,
    required this.fits,
  });

  final List<double> published;
  final List<double> app;
  final List<double> publishedBrier;
  final List<double> appBrier;
  final int accepted;
  final int fits;

  int get scored => published.length;

  double get publishedLogLoss => _mean(published);
  double get appLogLoss => _mean(app);
  double get publishedBrierMean => _mean(publishedBrier);
  double get appBrierMean => _mean(appBrier);

  /// Positive means the app's own behaviour was *worse* than the published
  /// parameters on that review.
  List<double> get losses => [
    for (var i = 0; i < published.length; i++) app[i] - published[i],
  ];
}

_Window _expandingWindow(List<ReviewSession> graded, {int maxPoints = 8}) {
  final points = _testPoints(graded);
  final start = math.max(0, points.length - maxPoints);
  final published = <double>[];
  final app = <double>[];
  final publishedBrier = <double>[];
  final appBrier = <double>[];
  var accepted = 0;
  var fits = 0;

  for (var i = start; i < points.length; i++) {
    final point = points[i];
    final train = <ReviewSession>[
      for (final session in graded)
        if (DateTime.parse(session.startTime).isBefore(point.moment)) session,
    ];
    fits += 1;
    final calibration = const FsrsOptimizer().calibrate(gradedSessions: train);
    if (calibration.personalized) accepted += 1;

    final baseline = _probabilityAt(
      pool: graded,
      lessonId: point.lessonId,
      moment: point.moment,
      parameters: const FSRSParameters(),
    );
    // calibration.parameters is the published set whenever the gate refused,
    // so this arm is exactly what the app would have done.
    final shipped = _probabilityAt(
      pool: graded,
      lessonId: point.lessonId,
      moment: point.moment,
      parameters: calibration.parameters,
    );
    if (baseline == null || shipped == null) continue;
    published.add(_logLoss(baseline, point.recalled));
    app.add(_logLoss(shipped, point.recalled));
    publishedBrier.add(_brier(baseline, point.recalled));
    appBrier.add(_brier(shipped, point.recalled));
  }

  return _Window(
    published: published,
    app: app,
    publishedBrier: publishedBrier,
    appBrier: appBrier,
    accepted: accepted,
    fits: fits,
  );
}

double _mean(List<double> values) =>
    values.isEmpty ? 0 : values.reduce((a, b) => a + b) / values.length;

/// Paired bootstrap interval for the mean of [deltas].
({double low, double high}) _bootstrap(
  List<double> deltas, {
  int iterations = 2000,
  int seed = 7,
}) {
  if (deltas.isEmpty) return (low: 0, high: 0);
  final rng = _Lcg(seed);
  final means = <double>[];
  for (var i = 0; i < iterations; i++) {
    var sum = 0.0;
    for (var j = 0; j < deltas.length; j++) {
      final pick = (rng.next() * deltas.length).floor();
      sum += deltas[pick.clamp(0, deltas.length - 1)];
    }
    means.add(sum / deltas.length);
  }
  means.sort();
  return (
    low: means[(means.length * 0.025).floor()],
    high: means[(means.length * 0.975).ceil() - 1],
  );
}

// --- The refit's cost -----------------------------------------------------

/// Times the refit at the heaviest history the app allows: [sessions] graded
/// reviews, every one whole days after the previous review of its lesson, so
/// all of them are informative and the fit runs on the fullest tier. Printed
/// twice - on the calling isolate (how the wiring used to run it, i.e. on the
/// UI thread) and on a background isolate (how it runs now).
Future<void> _runBench({required int sessions}) async {
  const lessons = 10;
  final graded = <ReviewSession>[];
  var sessionId = 1;
  final perLesson = (sessions / lessons).ceil();
  for (var lesson = 1; lesson <= lessons; lesson++) {
    var moment = DateTime(2026, 1, 1).add(Duration(days: lesson));
    for (var r = 0; r < perLesson; r++) {
      if (r > 0) moment = moment.add(Duration(days: 2 + (r % 11)));
      // A few lapses and a few easy recalls, so the held-out gate has both
      // sides to judge and the fit actually searches.
      final quality = r % 6 == 0 ? 0 : (r % 5 == 0 ? 2 : 1);
      graded.add(_session(lesson, moment, quality, sessionId++));
    }
  }

  const optimizer = FsrsOptimizer();
  final cap = optimizer.maxGradedSessions;
  stdout.writeln(
    'bench: ${graded.length} graded reviews over $lessons lessons '
    '(all informative, whole-day gaps)',
  );
  stdout.writeln(
    'cap: maxGradedSessions = $cap '
    '(a longer history is trimmed to this), '
    '${(graded.length / 600 * 100).toStringAsFixed(0)}% of the cap',
  );

  final onThread = Stopwatch()..start();
  final sync = optimizer.calibrate(gradedSessions: graded);
  onThread.stop();
  final syncMs = onThread.elapsedMilliseconds;
  _benchRow(
    'calling isolate (the old UI-thread path)',
    sync,
    syncMs,
    graded.length,
  );

  // The app's path: the same pure fit on a background isolate. Measured as
  // the round trip, because that is what the UI isolate waits for.
  final offThread = Stopwatch()..start();
  final isolated = await Isolate.run(
    () => const FsrsOptimizer().calibrate(gradedSessions: graded),
  );
  offThread.stop();
  _benchRow(
    'background isolate (the app path)',
    isolated,
    offThread.elapsedMilliseconds,
    graded.length,
  );

  stdout.writeln(
    '  same parameters on both paths: '
    '${_sameParameters(sync, isolated)}',
  );
  stdout.writeln(
    '  60 fps frame budget: 16.7 ms; '
    'the old path blocked '
    '${(syncMs / 16.7).toStringAsFixed(0)} frames, the app path blocks 0.',
  );

  if (graded.length > cap) {
    final untrimmed = Stopwatch()..start();
    FsrsOptimizer(maxGradedSessions: graded.length)
        .calibrate(gradedSessions: graded);
    untrimmed.stop();
    stdout.writeln(
      '  cap effect: ${untrimmed.elapsedMilliseconds} ms without '
      'the cap vs $syncMs ms at it',
    );
  }
  stdout.writeln('');
}

void _benchRow(
  String label,
  FsrsCalibration calibration,
  int milliseconds,
  int sessions,
) {
  stdout.writeln(
    '  $label: $milliseconds ms '
    '(${(milliseconds / sessions).toStringAsFixed(2)} ms per review, '
    '${calibration.informativeEvents} informative, '
    'train ${calibration.trainEvents} / held out '
    '${calibration.holdoutEvents}, '
    '${calibration.fittedParameters} parameters, '
    '${calibration.personalized ? 'PERSONALIZED' : 'defaults'})',
  );
}

bool _sameParameters(FsrsCalibration a, FsrsCalibration b) {
  if (a.parameters.w.length != b.parameters.w.length) return false;
  for (var i = 0; i < a.parameters.w.length; i++) {
    if (a.parameters.w[i] != b.parameters.w[i]) return false;
  }
  return a.personalized == b.personalized &&
      a.informativeEvents == b.informativeEvents &&
      a.trainEvents == b.trainEvents &&
      a.holdoutEvents == b.holdoutEvents;
}

// --- The volume sweep -----------------------------------------------------

/// The evidence behind the activation floor: for every history size, run the
/// low-data protocol over several seeds per learner profile and report what
/// the shipped app would have predicted versus the published parameters.
void _runSweep({required int seeds}) {
  const volumes = [12, 16, 24, 40, 64, 96];
  stdout.writeln(
    'sweep: ${_learners.length} profiles x ${volumes.length} '
    'volumes x $seeds seeds, $_maxPointsForSweep scored reviews each',
  );
  stdout.writeln(
    'protocol: expanding window - train on every graded review '
    'before a review, predict it, score the real grade',
  );
  stdout.writeln(
    'scoring: log-loss, lower is better; Δ is app minus '
    'published (negative = the app did better)',
  );
  stdout.writeln('');
  stdout.writeln(
    'volume | profile | tests | accepted | published LL | app LL '
    '| Δ abs | Δ%',
  );

  final perVolume = <int, List<_Window>>{};
  final perFastest = <int, List<_Window>>{};
  for (final volume in volumes) {
    for (final profile in _learners) {
      final windows = <_Window>[];
      for (var seed = 1; seed <= seeds; seed++) {
        final learner = profile.withVolume(
          targetEvents: volume,
          seed: profile.seed + seed * 101,
        );
        final recorded = _simulate(learner).recorded;
        windows.add(_expandingWindow(recorded, maxPoints: _maxPointsForSweep));
      }
      perVolume.putIfAbsent(volume, () => []).addAll(windows);
      if (profile.name == 'fast forgetter') {
        perFastest.putIfAbsent(volume, () => []).addAll(windows);
      }
      _sweepRow(volume, profile.name, windows);
    }
    stdout.writeln('');
  }

  stdout.writeln('=' * 78);
  stdout.writeln(
    'verdict per volume: paired log-loss difference (app minus '
    'published), bootstrap 95% CI',
  );
  stdout.writeln(
    '  negative = the app predicted better than the published '
    'parameters on reviews it had not trained on',
  );
  for (final volume in volumes) {
    final all = perVolume[volume] ?? const <_Window>[];
    final fastest = perFastest[volume] ?? const <_Window>[];
    final published = _pooled(all, (w) => w.published);
    final app = _pooled(all, (w) => w.app);
    final fastestPublished = _pooled(fastest, (w) => w.published);
    final fastestApp = _pooled(fastest, (w) => w.app);
    final accepted = all.fold<int>(0, (sum, w) => sum + w.accepted);
    final fits = all.fold<int>(0, (sum, w) => sum + w.fits);
    stdout.writeln(
      '  $volume events (${published.length} predictions, gate '
      'accepted $accepted/$fits fits)',
    );
    stdout.writeln('    pooled      ${_paired(published, app)}');
    stdout.writeln('    fast        ${_paired(fastestPublished, fastestApp)}');
  }
}

const int _maxPointsForSweep = 12;

void _sweepRow(int volume, String profile, List<_Window> windows) {
  final published = _pooled(windows, (w) => w.published);
  final app = _pooled(windows, (w) => w.app);
  final accepted = windows.fold<int>(0, (sum, w) => sum + w.accepted);
  final fits = windows.fold<int>(0, (sum, w) => sum + w.fits);
  final absolute = _mean(app) - _mean(published);
  stdout.writeln(
    '$volume | $profile | ${published.length} | $accepted/$fits | '
    '${_mean(published).toStringAsFixed(4)} | '
    '${_mean(app).toStringAsFixed(4)} | '
    '${absolute >= 0 ? '+' : ''}${absolute.toStringAsFixed(4)} | '
    '${_delta(published, app)}',
  );
}

List<double> _pooled(
  List<_Window> windows,
  List<double> Function(_Window) pick,
) => [for (final window in windows) ...pick(window)];

String _delta(List<double> published, List<double> app) {
  if (published.isEmpty) return 'n/a';
  final before = _mean(published);
  final after = _mean(app);
  if (before <= 0) return 'n/a';
  final percent = (after - before) / before * 100;
  return '${percent >= 0 ? '+' : ''}${percent.toStringAsFixed(1)}%';
}

/// Paired absolute difference and its bootstrap interval, pooled over the
/// windows: the number that decides whether an activation is justified.
String _paired(List<double> published, List<double> app) {
  if (published.isEmpty) return 'n/a';
  final deltas = [
    for (var i = 0; i < published.length; i++) app[i] - published[i],
  ];
  final ci = _bootstrap(deltas);
  final mean = _mean(deltas);
  return '${mean >= 0 ? '+' : ''}${mean.toStringAsFixed(4)} '
      '[${ci.low.toStringAsFixed(4)}, ${ci.high.toStringAsFixed(4)}]';
}

// --- One learner, end to end ---------------------------------------------

void _runLearner(_Learner learner) {
  final simulation = _simulate(learner);
  final recorded = simulation.recorded;
  final future = simulation.future;

  final stopwatch = Stopwatch()..start();
  final calibration = const FsrsOptimizer().calibrate(gradedSessions: recorded);
  stopwatch.stop();
  final defaults = const FSRSParameters();
  final published = _prospective(recorded, future, defaults);
  final fitted = _prospective(recorded, future, calibration.parameters);

  stdout.writeln('=' * 78);
  stdout.writeln('learner: ${learner.name}');
  stdout.writeln('  ${learner.note}');
  stdout.writeln(
    '  recorded: ${recorded.length} graded reviews over ${learner.lessons} '
    'lessons; prospective test: ${published.events} more reviews',
  );
  stdout.writeln('');
  final decision = calibration.personalized
      ? 'PERSONALIZED'
      : 'kept published defaults';
  stdout.writeln(
    '  calibration: $decision '
    '(refit took ${stopwatch.elapsedMilliseconds} ms)',
  );
  stdout.writeln('    ${calibration.reason}');
  stdout.writeln(
    '    informative events: ${calibration.informativeEvents} '
    '(train ${calibration.trainEvents} / held out '
    '${calibration.holdoutEvents}, '
    '${calibration.holdoutLapses} of them forgotten)',
  );
  stdout.writeln(
    '    parameters the gate allowed: '
    '${calibration.fittedParameters}',
  );
  stdout.writeln(
    '    held-out log-loss: ${calibration.defaultHoldoutLogLoss.toStringAsFixed(4)} -> '
    '${calibration.calibratedHoldoutLogLoss.toStringAsFixed(4)}',
  );
  stdout.writeln('');
  stdout.writeln('  PROSPECTIVE (reviews the fit never saw):');
  stdout.writeln(
    '    log-loss  ${published.logLoss.toStringAsFixed(4)} -> '
    '${fitted.logLoss.toStringAsFixed(4)}   '
    '(${_pct(published.logLoss, fitted.logLoss)})',
  );
  stdout.writeln(
    '    Brier     ${published.brier.toStringAsFixed(4)} -> '
    '${fitted.brier.toStringAsFixed(4)}   '
    '(${_pct(published.brier, fitted.brier)})',
  );
  _moved(calibration, defaults);
  stdout.writeln('');
  _appPath(learner.lessons, recorded, calibration.parameters, defaults);
  stdout.writeln('');
}

String _pct(double before, double after) {
  if (before <= 0) return 'n/a';
  final change = (before - after) / before * 100;
  final sign = change >= 0 ? 'better' : 'worse';
  return '${change.abs().toStringAsFixed(1)}% $sign';
}

void _moved(FsrsCalibration calibration, FSRSParameters defaults) {
  final fitted = calibration.parameters.w;
  final moved = <String>[];
  for (var i = 0; i < fitted.length; i++) {
    if ((fitted[i] - defaults.w[i]).abs() < 1e-9) continue;
    moved.add(
      'w$i ${defaults.w[i].toStringAsFixed(3)} -> '
      '${fitted[i].toStringAsFixed(3)}',
    );
  }
  if (moved.isEmpty) {
    stdout.writeln('    parameters moved: none (published values kept)');
    return;
  }
  stdout.writeln('    parameters moved: ${moved.join(', ')}');
}

/// The two surfaces a user actually sees: the stats page's pass (risk count,
/// retention estimate, "next read") and the review queue's due dates.
///
/// [showNames] is false when the history is a real export: the aggregate
/// numbers are the evidence, and the lesson names are the user's business.
void _appPath(
  int lessonCount,
  List<ReviewSession> recorded,
  FSRSParameters fitted,
  FSRSParameters defaults, {
  bool showNames = true,
}) {
  final lessons = [
    for (var i = 1; i <= lessonCount; i++)
      Lesson(
        lessonId: i,
        name: 'درس $i',
        createdAt: '2026-01-01T00:00:00.000Z',
      ),
  ];
  final lastReview = recorded
      .map((s) => DateTime.parse(s.startTime))
      .reduce((a, b) => a.isAfter(b) ? a : b);
  final now = lastReview.add(const Duration(days: 30));

  AnalyticsInsights pass(FSRSParameters parameters) =>
      AnalyticsService().calculateInsights(
        sessions: _digests(recorded),
        dailyActivity: _daily(recorded, now),
        overallStats: _overall(recorded, lessons.length),
        lessons: lessons,
        now: now,
        baseIntervalsDays: const [7, 14, 45],
        fsrs: FSRS(parameters),
        ratedSessions: recorded,
        dailyGoalMinutes: 60,
      );

  final before = pass(defaults);
  final after = pass(fitted);

  stdout.writeln(
    '  APP PATH - stats page, as of '
    '${_date(now)} (30 idle days):',
  );
  stdout.writeln(
    '    at-risk lessons: ${before.forgettingRiskLessons} -> '
    '${after.forgettingRiskLessons}',
  );
  final beforeBy = {for (final r in before.recommendations) r.lessonId: r};
  final afterBy = {for (final r in after.recommendations) r.lessonId: r};
  for (final lesson in lessons) {
    final b = beforeBy[lesson.lessonId];
    final a = afterBy[lesson.lessonId];
    if (!showNames && b == null && a == null) continue;
    stdout.writeln(
      '    lesson ${lesson.lessonId}: '
      '${_ret(b)} -> ${_ret(a)}',
    );
  }
  final topBefore = before.smartRecommendations.isEmpty
      ? null
      : before.smartRecommendations.first;
  final topAfter = after.smartRecommendations.isEmpty
      ? null
      : after.smartRecommendations.first;
  stdout.writeln(
    '    "next read": ${topBefore?.lesson.name ?? "(none)"} '
    '(${topBefore?.primaryReason ?? "-"}) -> '
    '${topAfter?.lesson.name ?? "(none)"} '
    '(${topAfter?.primaryReason ?? "-"})',
  );
  if (topAfter != null && showNames) {
    stdout.writeln('      "${topAfter.explanation}"');
  }

  final schedule =
      ReviewScheduleService(
        adaptiveMemoryService: AdaptiveMemoryService(fsrs: FSRS(fitted)),
      ).buildSchedule(
        lessons: lessons,
        sessions: recorded,
        intervalsDays: const [7, 14, 45],
      );
  final baseline =
      ReviewScheduleService(
        adaptiveMemoryService: AdaptiveMemoryService(fsrs: FSRS(defaults)),
      ).buildSchedule(
        lessons: lessons,
        sessions: recorded,
        intervalsDays: const [7, 14, 45],
      );
  final byLesson = {
    for (final item in baseline)
      if (item.sessionId != null) item.sessionId!: item,
  };
  var shorter = 0;
  var longer = 0;
  for (final item in schedule) {
    final other = byLesson[item.sessionId];
    final after = item.intervalDays;
    final before = other?.intervalDays;
    if (after == null || before == null) continue;
    if (after < before) shorter++;
    if (after > before) longer++;
  }
  stdout.writeln(
    '  APP PATH - review queue '
    '(${schedule.length} scheduled items):',
  );
  stdout.writeln(
    '    intervals shortened: $shorter, lengthened: $longer '
    '(published -> personalized)',
  );
  final sample = schedule.last;
  final sampleBefore = byLesson[sample.sessionId];
  final beforeDays = sampleBefore?.intervalDays ?? -1;
  final afterDays = sample.intervalDays ?? -1;
  stdout.writeln(
    '    last item (lesson ${sample.lesson.lessonId}): due '
    '${_date(sampleBefore?.dueAt)} in ${beforeDays}d -> '
    'due ${_date(sample.dueAt)} in ${afterDays}d',
  );
}

String _ret(LessonRecommendation? rec) => rec == null
    ? 'healthy'
    : '${rec.retentionEstimate.toStringAsFixed(3)} (${rec.urgency.name})';

String _date(DateTime? moment) =>
    moment == null ? '-' : moment.toIso8601String().split('T').first;

List<SessionDigest> _digests(List<ReviewSession> sessions) => [
  for (final s in sessions)
    SessionDigest(
      lessonId: s.lessonId,
      startedAt: DateTime.parse(s.startTime),
      durationSeconds: s.durationSeconds,
    ),
];

List<DailyActivity> _daily(List<ReviewSession> sessions, DateTime now) {
  final base = DateTime(
    now.year,
    now.month,
    now.day,
  ).subtract(const Duration(days: 89));
  final out = <DailyActivity>[];
  for (var i = 0; i < 90; i++) {
    final day = base.add(Duration(days: i));
    var count = 0;
    var seconds = 0;
    for (final s in sessions) {
      final local = DateTime.parse(s.startTime);
      if (local.year == day.year &&
          local.month == day.month &&
          local.day == day.day) {
        count++;
        seconds += s.durationSeconds;
      }
    }
    out.add(
      DailyActivity(date: day, reviewCount: count, totalSeconds: seconds),
    );
  }
  return out;
}

OverallStats _overall(List<ReviewSession> sessions, int lessonCount) {
  const empty = PeriodSummary(label: '', reviewCount: 0, totalSeconds: 0);
  var seconds = 0;
  for (final s in sessions) {
    seconds += s.durationSeconds;
  }
  return OverallStats(
    totalLessons: lessonCount,
    totalReviews: sessions.length,
    totalSeconds: seconds,
    mostReviewed: null,
    perLesson: const [],
    today: empty,
    thisWeek: empty,
    thisMonth: empty,
  );
}

// --- Optional: a real history export --------------------------------------

({int lessons, List<ReviewSession> sessions}) _loadExport(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    stderr.writeln('history JSON not found: $path');
    exit(2);
  }
  final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  final lessonIds = <int>{
    for (final l in data['lessons'] as List) (l as Map)['lessonId'] as int,
  };
  final sessions = <ReviewSession>[
    for (final s in data['sessions'] as List)
      ReviewSession(
        sessionId: (s as Map)['sessionId'] as int?,
        lessonId: s['lessonId'] as int,
        startTime: s['start'] as String,
        endTime: s['end'] as String,
        durationSeconds: s['durationSeconds'] as int,
        countsAsReview: true,
        quality: s['quality'] as int?,
        createdAt: s['start'] as String,
      ),
  ]..sort((a, b) => a.startTime.compareTo(b.startTime));
  return (lessons: lessonIds.length, sessions: sessions);
}

/// The low-data verdict on a real export: an expanding window over the
/// user's own graded reviews, with a paired bootstrap interval for the
/// difference between what the app would have predicted and what the
/// published parameters would have predicted.
void _runCv(String path) {
  final export = _loadExport(path);
  final graded = [
    for (final session in export.sessions)
      if (session.quality != null) session,
  ];
  final stopwatch = Stopwatch()..start();
  final window = _expandingWindow(graded, maxPoints: 1000);
  stopwatch.stop();

  stdout.writeln('history: $path');
  stdout.writeln(
    'lessons: ${export.lessons}  flagged reviews: '
    '${export.sessions.length}  graded: ${graded.length}',
  );
  stdout.writeln(
    'scored reviews (whole-day gaps, not a lesson\'s first): '
    '${window.scored}',
  );
  stdout.writeln('expanding window took ${stopwatch.elapsedMilliseconds} ms');
  stdout.writeln('');
  stdout.writeln(
    'window protocol: train on every graded review before each '
    'scored review, predict it, score the real grade',
  );
  stdout.writeln(
    '  published parameters: log-loss '
    '${window.publishedLogLoss.toStringAsFixed(4)}, Brier '
    '${window.publishedBrierMean.toStringAsFixed(4)}',
  );
  stdout.writeln(
    '  what the app would do (fitted when accepted): log-loss '
    '${window.appLogLoss.toStringAsFixed(4)}, Brier '
    '${window.appBrierMean.toStringAsFixed(4)}',
  );
  stdout.writeln('  gate accepted ${window.accepted}/${window.fits} fits');
  final deltas = window.losses;
  if (deltas.isEmpty) {
    stdout.writeln('  no scored reviews: nothing to compare');
    return;
  }
  final ci = _bootstrap(deltas);
  stdout.writeln(
    '  paired log-loss difference (app - published): mean '
    '${_mean(deltas).toStringAsFixed(4)} '
    '[95% CI ${ci.low.toStringAsFixed(4)}, '
    '${ci.high.toStringAsFixed(4)}]',
  );
  final verdict = ci.high < 0
      ? 'the fit helped on this history'
      : ci.low > 0
      ? 'the fit hurt on this history'
      : 'no evidence of a difference at this history size - the gate '
            'keeps the published parameters';
  stdout.writeln('  verdict: $verdict');
  stdout.writeln('');
  _appPath(
    export.lessons,
    graded,
    const FsrsOptimizer().calibrate(gradedSessions: graded).parameters,
    const FSRSParameters(),
    showNames: false,
  );
}

void _runExport(String path) {
  final export = _loadExport(path);
  final sessions = export.sessions;
  final graded = sessions.where((s) => s.quality != null).length;

  stdout.writeln('history: $path');
  stdout.writeln(
    'lessons: ${export.lessons}  flagged reviews: '
    '${sessions.length}  graded: $graded',
  );

  final stopwatch = Stopwatch()..start();
  final calibration = const FsrsOptimizer().calibrate(gradedSessions: sessions);
  stopwatch.stop();
  final decision = calibration.personalized
      ? 'PERSONALIZED'
      : 'kept published defaults';
  stdout.writeln(
    "  calibration: $decision "
    '(refit took ${stopwatch.elapsedMilliseconds} ms)',
  );
  stdout.writeln('    ${calibration.reason}');
  stdout.writeln(
    '    informative events: ${calibration.informativeEvents} '
    '(train ${calibration.trainEvents} / held out '
    '${calibration.holdoutEvents}, '
    '${calibration.holdoutLapses} of them forgotten)',
  );
  stdout.writeln(
    '    held-out log-loss: '
    '${calibration.defaultHoldoutLogLoss.toStringAsFixed(4)} -> '
    '${calibration.calibratedHoldoutLogLoss.toStringAsFixed(4)}',
  );
  stdout.writeln(
    '    parameters the gate allowed: '
    '${calibration.fittedParameters}',
  );
  _moved(calibration, const FSRSParameters());
  stdout.writeln('');
  if (sessions.isEmpty) return;
  _appPath(
    export.lessons,
    sessions,
    calibration.parameters,
    const FSRSParameters(),
    showNames: false,
  );
}
