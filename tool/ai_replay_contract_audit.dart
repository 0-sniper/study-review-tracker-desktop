// Audit of the ONE elapsed-time contract every FSRS replay in this app uses.
//
// The app replays the user's graded reviews with FSRS in four places - the
// review queue's scheduler (AdaptiveMemoryService), the stats pass
// (AnalyticsService._fsrsRetention), the recommender (SmartRecommender) and
// the calibration fit (FsrsOptimizer) - and each one has to measure "how long
// the learner actually had to forget" the same way, or the due dates, the
// retention estimates and the fitted parameters describe three different
// learners.
//
// This tool is the evidence, not the fix: it reads the recorded history, shows
// what the schedule the app PRESENTS promised (one due date per chain link,
// `session.end + interval`), what the learner actually did between reviews
// under each candidate measurement, and whether the recorded grades are
// predicted better by one of them. It never writes anything.
//
//   dart run tool/ai_replay_contract_audit.dart                       # profiles
//   dart run tool/ai_replay_contract_audit.dart <db-copy> [--now=ISO] # real history
//
// The database is opened READ-ONLY (sqflite_common_ffi, no Flutter), so the
// tool runs under plain `dart run`: pass a COPY of the app's database, never
// the live file. The rows are handed to the real services - only the four
// queries the analysis needs are run here.
import 'dart:io';
import 'dart:math' as math;

import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/features/review/models/due_review.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/shared/models/session_digest.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/features/review/services/adaptive_memory_service.dart';
import 'package:study_review_tracker/features/statistics/services/analytics_service.dart';
import 'package:study_review_tracker/features/review/services/fsrs.dart';
import 'package:study_review_tracker/features/review/services/fsrs_optimizer.dart';
import 'package:study_review_tracker/features/review/services/review_schedule_service.dart';
import 'package:study_review_tracker/features/statistics/services/smart_recommender.dart';

/// The intervals the user configured; the app's defaults, and an empty prefs
/// key on the audited device resolves to these.
const List<int> kBaseIntervalsDays = [7, 14, 45];

/// The user's daily goal, from the audited device's preferences.
const int kDailyGoalMinutes = 480;

/// When set, the calibration fit is skipped and the published FSRS
/// parameters are used everywhere - so a before/after comparison shows the
/// interval contract alone, with the model held fixed.
bool _publishedOnly = false;

Future<void> main(List<String> args) async {
  _publishedOnly = args.contains('--published');
  final path = args.firstWhere((a) => !a.startsWith('--'), orElse: () => '');
  if (path.isEmpty) {
    _runProfiles();
    return;
  }
  final nowArg = args.firstWhere(
    (a) => a.startsWith('--now='),
    orElse: () => '',
  );
  await _runReal(path, nowArg.isEmpty ? null : nowArg.substring(6));
}

/// The parameters the two presented surfaces run on: the fitted vector, or
/// the published defaults when [--published] holds the model fixed.
({FSRS fsrs, FsrsCalibration calibration}) _model(
  List<ReviewSession> graded,
) {
  final calibration = const FsrsOptimizer().calibrate(
    gradedSessions: graded,
  );
  return (
    fsrs: _publishedOnly ? const FSRS() : FSRS(calibration.parameters),
    calibration: calibration,
  );
}

// --- Real history ---------------------------------------------------------

/// Everything the two presented surfaces need, read from the database copy.
class _History {
  const _History({
    required this.lessons,
    required this.flagged,
    required this.digests,
    required this.activity,
    required this.overall,
  });

  final List<Lesson> lessons;
  final List<ReviewSession> flagged;
  final List<SessionDigest> digests;
  final List<DailyActivity> activity;
  final OverallStats overall;
}

Future<void> _runReal(String path, String? nowIso) async {
  final file = File(path);
  if (!file.existsSync()) {
    stderr.writeln('database copy not found: $path');
    exit(2);
  }
  sqfliteFfiInit();
  final now = nowIso == null ? DateTime.now() : DateTime.parse(nowIso);
  final db = await databaseFactoryFfi.openDatabase(
    path,
    options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
  );
  late final _History history;
  try {
    history = await _readHistory(db, now);
  } finally {
    await db.close();
  }

  final graded = history.flagged.where((s) => s.quality != null).toList();
  stdout.writeln('=== AI replay contract audit: real history ===');
  stdout.writeln('db (read-only): $path');
  stdout.writeln('now: ${now.toIso8601String()}');
  stdout.writeln('base intervals: $kBaseIntervalsDays  '
      'daily goal: ${kDailyGoalMinutes}m');
  stdout.writeln('lessons: ${history.lessons.length}  '
      'flagged: ${history.flagged.length}  graded: ${graded.length}');

  final model = _model(history.flagged);
  final calibration = model.calibration;
  final fsrs = model.fsrs;
  stdout.writeln(
    'model in use: '
    '${_publishedOnly ? 'published (forced)' : 'calibrated-per-app-wiring'}',
  );
  stdout.writeln('calibration: personalized=${calibration.personalized}  '
      'informative=${calibration.informativeEvents}  '
      'train=${calibration.trainEvents}  '
      'holdout=${calibration.holdoutEvents}  '
      'log-loss ${calibration.defaultHoldoutLogLoss.toStringAsFixed(4)}->'
      '${calibration.calibratedHoldoutLogLoss.toStringAsFixed(4)}  '
      'brier ${calibration.defaultHoldoutBrier.toStringAsFixed(4)}->'
      '${calibration.calibratedHoldoutBrier.toStringAsFixed(4)}');
  stdout.writeln('             reason: ${calibration.reason}');

  _contractEvidence(history.flagged, fsrs);

  final schedule = ReviewScheduleService(
    adaptiveMemoryService: AdaptiveMemoryService(fsrs: fsrs),
  ).buildSchedule(
    lessons: history.lessons,
    sessions: history.flagged,
    intervalsDays: kBaseIntervalsDays,
  );
  _presented(schedule, history.lessons);

  final insights = AnalyticsService().calculateInsights(
    sessions: history.digests,
    dailyActivity: history.activity,
    overallStats: history.overall,
    lessons: history.lessons,
    now: now,
    baseIntervalsDays: kBaseIntervalsDays,
    fsrs: fsrs,
    adaptiveMemory: AdaptiveMemoryService(fsrs: fsrs),
    ratedSessions: history.flagged,
    dailyGoalMinutes: kDailyGoalMinutes,
  );
  _analytics(insights, history.lessons);
}

/// The four queries the analysis needs, mirroring the repository's own
/// filters (active sessions, active lessons) but nothing more.
Future<_History> _readHistory(Database db, DateTime now) async {
  final lessonRows = await db.rawQuery('''
    SELECT lesson_id, name
    FROM lessons
    WHERE deleted_at IS NULL AND is_archived = 0
    ORDER BY name COLLATE NOCASE ASC
  ''');
  final lessons = [
    for (final row in lessonRows)
      Lesson(
        lessonId: row['lesson_id'] as int,
        name: row['name'] as String,
        createdAt: '2026-01-01T00:00:00.000Z',
      ),
  ];

  // Same join and filters as ReviewRepository.getFlaggedSessions.
  const active = '''
    FROM review_sessions r
    JOIN lessons l ON l.lesson_id = r.lesson_id
    WHERE r.deleted_at IS NULL AND l.deleted_at IS NULL
  ''';
  final flaggedRows = await db.rawQuery('''
    SELECT r.*, l.name AS lesson_name
    $active AND r.counts_as_review = 1
    ORDER BY r.end_time ASC
  ''');
  final flagged = flaggedRows.map(ReviewSession.fromMap).toList();

  final digestRows = await db.rawQuery('''
    SELECT r.lesson_id AS lesson_id, r.start_time AS start_time,
           r.duration_seconds AS duration_seconds
    $active
  ''');
  final digests = <SessionDigest>[];
  for (final row in digestRows) {
    final startedAt = DateTime.tryParse(row['start_time'] as String? ?? '');
    final lessonId = row['lesson_id'] as int?;
    if (startedAt == null || lessonId == null) continue;
    digests.add(
      SessionDigest(
        lessonId: lessonId,
        startedAt: startedAt.toLocal(),
        durationSeconds: row['duration_seconds'] as int? ?? 0,
      ),
    );
  }

  final totalsRows = await db.rawQuery('''
    SELECT r.lesson_id AS lesson_id, COUNT(*) AS cnt,
           COALESCE(SUM(r.duration_seconds), 0) AS secs
    $active
    GROUP BY r.lesson_id
  ''');
  final counts = <int, int>{};
  final seconds = <int, int>{};
  for (final row in totalsRows) {
    counts[row['lesson_id'] as int] = row['cnt'] as int;
    seconds[row['lesson_id'] as int] = row['secs'] as int;
  }

  return _History(
    lessons: lessons,
    flagged: flagged,
    digests: digests,
    activity: _daily(digests, now),
    overall: _overall(
      counts: counts,
      seconds: seconds,
      lessonCount: lessons.length,
    ),
  );
}

// --- The contract question, on the recorded history ------------------------

/// What the schedule promised versus what the learner did.
///
/// The app's schedule chains its due dates off the session's END
/// (`ReviewScheduleService`: `dueAt = endTime + intervalDays`), so the promise
/// is a whole number of days after a review was *finished*. Three candidate
/// ways to measure the elapsed time between two reviews are compared with that
/// promise, and with the grade the learner recorded at the end of the wait:
///
///   ee = next end   - prev end    (both completions)
///   ss = next start - prev start  (both starts: the digest "days since" axis)
///   es = next start - prev end    (finished reviewing -> sat down again)
void _contractEvidence(List<ReviewSession> flagged, FSRS fsrs) {
  stdout.writeln('');
  stdout.writeln('--- A. promise vs reality, per graded pair ---');
  final byLesson = <int, List<ReviewSession>>{};
  for (final session in flagged) {
    if (session.quality == null) continue;
    byLesson.putIfAbsent(session.lessonId, () => []).add(session);
  }
  for (final list in byLesson.values) {
    list.sort((a, b) => _end(a).compareTo(_end(b)));
  }

  var pairs = 0;
  var eeSum = 0.0;
  var ssSum = 0.0;
  var esSum = 0.0;
  var eeExact = 0;
  var ssExact = 0;
  var esExact = 0;
  var eeLoss = 0.0;
  var ssLoss = 0.0;
  var esLoss = 0.0;

  for (final entry in byLesson.entries) {
    final list = entry.value;
    for (var i = 1; i < list.length; i++) {
      final prev = list[i - 1];
      final next = list[i];
      final promised = _promisedInterval(prev, list.sublist(0, i), fsrs);
      if (promised == null) continue;
      pairs++;
      final ee = _days(_end(next).difference(_end(prev)));
      final ss = _days(_start(next).difference(_start(prev)));
      final es = _days(_start(next).difference(_end(prev)));
      eeSum += (ee - promised).abs();
      ssSum += (ss - promised).abs();
      esSum += (es - promised).abs();
      if (ee == promised) eeExact++;
      if (ss == promised) ssExact++;
      if (es == promised) esExact++;
      if (ee != ss || ss != es) {
        stdout.writeln(
          '  L${entry.key} ${_stamp(prev)} -> ${_stamp(next)}  '
          'ee=$ee ss=$ss es=$es  promised=${promised}d  '
          '|Δ| ee=${(ee - promised).abs()} ss=${(ss - promised).abs()} '
          'es=${(es - promised).abs()}',
        );
      }
      // Would the recorded grade have been predicted better under another
      // measurement? One event per pair, scored against the grade the learner
      // actually recorded at `next`.
      final lapsed = next.quality == 0;
      for (final candidate in [
        (label: 'ee', gap: ee),
        (label: 'ss', gap: ss),
        (label: 'es', gap: es),
      ]) {
        final p = _probabilityAtNextReview(
          history: list.sublist(0, i + 1),
          index: i,
          elapsedDays: candidate.gap,
          fsrs: fsrs,
        );
        if (p == null) continue;
        // Log-loss of the grade the learner recorded: what the calibration
        // fit is judged by, so a contract that cannot separate a recall from
        // a lapse is not the one the app is reading the history through.
        final probability = (lapsed ? (1 - p) : p).clamp(1e-9, 1.0);
        final loss = -math.log(probability);
        switch (candidate.label) {
          case 'ee':
            eeLoss += loss;
          case 'ss':
            ssLoss += loss;
          case 'es':
            esLoss += loss;
        }
      }
    }
  }

  final denom = pairs == 0 ? 1 : pairs;
  stdout.writeln('  pairs examined: $pairs');
  stdout.writeln(
      '  mean |gap - promised|:  ee=${(eeSum / denom).toStringAsFixed(3)}'
      '  ss=${(ssSum / denom).toStringAsFixed(3)}'
      '  es=${(esSum / denom).toStringAsFixed(3)}');
  stdout.writeln('  exact matches: ee=$eeExact/$pairs  ss=$ssExact/$pairs  '
      'es=$esExact/$pairs');
  stdout.writeln('  mean log-loss on the recorded grade: '
      'ee=${(eeLoss / denom).toStringAsFixed(4)}  '
      'ss=${(ssLoss / denom).toStringAsFixed(4)}  '
      'es=${(esLoss / denom).toStringAsFixed(4)}');
}

/// The interval the schedule announced for [session]'s chain link, replayed
/// exactly as ReviewScheduleService does: only the history up to and including
/// that session, and that session's own round.
int? _promisedInterval(
  ReviewSession session,
  List<ReviewSession> upTo,
  FSRS fsrs,
) {
  final interval = AdaptiveMemoryService(fsrs: fsrs).nextInterval(
    flaggedSessions: upTo,
    baseIntervalsDays: kBaseIntervalsDays,
    nextIndex: (session.reviewRound ?? 1) - 1,
  );
  return interval.source == AdaptiveIntervalSource.firstReview
      ? null
      : interval.intervalDays;
}

/// Retrievability of the lesson at the next review, replayed with
/// [elapsedDays] as the gap that closes the last step - the number under test.
///
/// Read *before* the review under test is graded, the way the optimizer scores
/// a fit: the question is what the model expected the learner to remember when
/// they sat down, not what it thought afterwards.
double? _probabilityAtNextReview({
  required List<ReviewSession> history,
  required int index,
  required int elapsedDays,
  required FSRS fsrs,
}) {
  var state = fsrs.initState();
  DateTime? previous;
  for (var i = 0; i <= index; i++) {
    final grade = FSRSGrade.fromQuality(history[i].quality);
    if (grade == null) continue;
    final start = _start(history[i]);
    final last = previous;
    if (last != null) {
      final gap = i == index ? elapsedDays : _days(start.difference(last));
      state = state.copyWith(elapsedDays: gap);
      if (i == index) return fsrs.getRetrievability(state, gap);
    }
    state = fsrs.repeat(state, grade).state;
    previous = start;
  }
  return null;
}

// --- The presented schedule and the analytics pass -------------------------

void _presented(List<DueReview> schedule, List<Lesson> lessons) {
  stdout.writeln('');
  stdout.writeln(
    '--- B. the schedule the app presents (newest link per lesson) ---',
  );
  final byLesson = <int, DueReview>{};
  for (final item in schedule) {
    final id = item.lesson.lessonId;
    if (id == null) continue;
    byLesson[id] = item;
  }
  var sum = 0;
  for (final lesson in lessons) {
    final item = byLesson[lesson.lessonId];
    if (item == null) continue;
    final days = item.intervalDays ?? 0;
    final lastReviewed = item.lastReviewed;
    sum += days;
    stdout.writeln('  L${lesson.lessonId}: next interval '
        '${days}d (source ${item.intervalSource?.name ?? '-'}) due '
        '${item.dueAt.toIso8601String().split('T').first}  '
        'dueAt-prevEnd=${lastReviewed == null ? '-' : '${item.dueAt.difference(lastReviewed).inDays}d'}');
  }
  stdout.writeln('  queue items: ${schedule.length}  '
      'sum of the newest interval per lesson: ${sum}d');
}

void _analytics(AnalyticsInsights insights, List<Lesson> lessons) {
  stdout.writeln('');
  stdout.writeln('--- C. analytics pass (the stats page) ---');
  stdout
      .writeln('  forgetting risk lessons: ${insights.forgettingRiskLessons}');
  stdout.writeln('  study streak: ${insights.studyStreakDays}d  '
      'observed days: ${insights.observedDays}');
  final byLesson = <int, SmartRecommendation>{};
  for (final rec in insights.smartRecommendations) {
    final id = rec.lesson.lessonId;
    if (id == null) continue;
    byLesson[id] = rec;
  }
  var sum = 0.0;
  var counted = 0;
  for (final lesson in lessons) {
    final rec = byLesson[lesson.lessonId];
    if (rec == null) continue;
    final retention = 1 - (rec.signals['dueSoon'] ?? 0);
    sum += retention;
    counted++;
    stdout.writeln('  L${lesson.lessonId}: retention '
        '${retention.toStringAsFixed(4)}  score '
        '${rec.score.toStringAsFixed(4)}  (${rec.primaryReason})');
  }
  stdout.writeln('  pooled retention: '
      '${counted == 0 ? '-' : (sum / counted).toStringAsFixed(4)}  '
      'over $counted lessons');
  stdout.writeln('  ranked: '
      '${insights.smartRecommendations.map((r) => 'L${r.lesson.lessonId}(${r.score.toStringAsFixed(3)})').join(' ')}');
}

// --- Synthetic learner profiles -------------------------------------------

class _Profile {
  const _Profile({
    required this.name,
    required this.truth,
    required this.note,
    this.reviewsPerLesson = 16,
    this.gapLowDays = 4,
    this.gapHighDays = 29,
    this.seed = 7,
  });

  final String name;

  /// The parameters the simulated learner's memory actually runs on. No
  /// replay is ever told them.
  final List<double> truth;
  final String note;
  final int reviewsPerLesson;
  final int gapLowDays;
  final int gapHighDays;
  final int seed;

  int gapFor(double unit) =>
      gapLowDays + (unit * (gapHighDays - gapLowDays + 1)).floor();
}

/// Four lessons, the shape of the audited device's own history: with one
/// lesson fewer than the recommender's five-slot list, the pooled retention
/// below covers every lesson instead of a top-5 slice.
const int _kProfileLessons = 4;

/// A late-evening study habit with varying session lengths, so some reviews
/// run past midnight - the case where the candidate measurements actually
/// differ. A fixed rhythm with one constant session length would produce
/// identical completion-to-completion and start-to-start gaps, and the
/// audit would prove nothing about the contract.
const int _kStartHour = 22;
const int _kStartMinute = 30;
const List<int> _kSessionMinutes = [30, 45, 60, 90, 120, 150];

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

final List<_Profile> _profiles = [
  _Profile(
    name: 'average (published parameters)',
    truth: List<double>.from(const FSRSParameters().w),
    note: 'a learner the published fit already describes',
    seed: 11,
  ),
  _Profile(
    name: 'slow (fast forgetter)',
    truth: _variant(
      s0Again: 0.12,
      s0Good: 1.1,
      s0Easy: 5.0,
      growth: 0.32,
      decay: 0.16,
      lapse: 0.9,
    ),
    note: 'forgets far sooner than the published curve expects',
    reviewsPerLesson: 22,
    gapLowDays: 8,
    gapHighDays: 45,
    seed: 23,
  ),
  _Profile(
    name: 'fast (durable learner)',
    truth: _variant(
      s0Again: 0.9,
      s0Good: 6.5,
      s0Easy: 28.0,
      growth: 0.75,
      decay: 0.08,
      lapse: 3.4,
    ),
    note: 'holds on far longer than the published curve expects',
    reviewsPerLesson: 14,
    gapLowDays: 3,
    gapHighDays: 16,
    seed: 41,
  ),
];

class _Lcg {
  _Lcg(this._state);

  int _state;

  double next() {
    _state = (_state * 1103515245 + 12345) & 0x7fffffff;
    return _state / 0x7fffffff;
  }
}

void _runProfiles() {
  stdout.writeln('=== AI replay contract audit: learner profiles ===');
  stdout.writeln('base intervals: $kBaseIntervalsDays  '
      'daily goal: ${kDailyGoalMinutes}m');
  for (final profile in _profiles) {
    stdout.writeln('');
    stdout.writeln('--- ${profile.name} ---');
    stdout.writeln('  ${profile.note}');
    final recorded = _simulate(profile);
    final lessons = [
      for (var i = 1; i <= _kProfileLessons; i++)
        Lesson(
          lessonId: i,
          name: 'درس $i',
          createdAt: '2026-01-01T00:00:00.000Z',
        ),
    ];
    final lastEnd = recorded.map(_end).reduce((a, b) => a.isAfter(b) ? a : b);
    final now = lastEnd.add(const Duration(days: 1));

    final model = _model(recorded);
    final fsrs = model.fsrs;
    stdout.writeln('  traced ${recorded.length} graded reviews  '
        'model=${_publishedOnly ? 'published (forced)' : 'calibrated'}  '
        'calibration personalized=${model.calibration.personalized} '
        '(${model.calibration.reason})');

    final digests = _digests(recorded);
    final insights = AnalyticsService().calculateInsights(
      sessions: digests,
      dailyActivity: _daily(digests, now),
      overallStats: _overallFrom(
        sessions: recorded,
        lessonCount: lessons.length,
      ),
      lessons: lessons,
      now: now,
      baseIntervalsDays: kBaseIntervalsDays,
      fsrs: fsrs,
      adaptiveMemory: AdaptiveMemoryService(fsrs: fsrs),
      ratedSessions: recorded,
      dailyGoalMinutes: kDailyGoalMinutes,
    );
    final schedule = ReviewScheduleService(
      adaptiveMemoryService: AdaptiveMemoryService(fsrs: fsrs),
    ).buildSchedule(
      lessons: lessons,
      sessions: recorded,
      intervalsDays: kBaseIntervalsDays,
    );
    _analytics(insights, lessons);
    _presented(schedule, lessons);
    _contractEvidence(recorded, fsrs);
  }
}

/// One continuous walk through the profile's true memory process: the learner
/// keeps their own rhythm, records what actually happened, and the recorded
/// grades are the only thing any replay is allowed to see.
List<ReviewSession> _simulate(_Profile profile) {
  final fsrs = FSRS(FSRSParameters(w: profile.truth));
  final rng = _Lcg(profile.seed);
  final recorded = <ReviewSession>[];
  var sessionId = 1;
  for (var lesson = 1; lesson <= _kProfileLessons; lesson++) {
    var state = fsrs.initState();
    var moment = DateTime(2026, 1, 1, _kStartHour, _kStartMinute)
        .add(Duration(days: lesson * 2));
    for (var r = 0; r < profile.reviewsPerLesson; r++) {
      int quality;
      if (r == 0) {
        quality = rng.next() < 0.3 ? 2 : 1;
      } else {
        final gap = profile.gapFor(rng.next());
        moment = moment.add(Duration(days: gap));
        state = state.copyWith(elapsedDays: gap);
        final probability = fsrs.getRetrievability(state, state.elapsedDays);
        quality = rng.next() < probability ? (rng.next() < 0.3 ? 2 : 1) : 0;
      }
      final minutes = _kSessionMinutes[r % _kSessionMinutes.length];
      recorded.add(
        ReviewSession(
          sessionId: sessionId++,
          lessonId: lesson,
          startTime: moment.toIso8601String(),
          endTime: moment.add(Duration(minutes: minutes)).toIso8601String(),
          durationSeconds: minutes * 60,
          countsAsReview: true,
          quality: quality,
          // The chain link the app records: each completed review advances
          // the lesson's round, which is what selects the base interval.
          reviewRound: r + 1,
          createdAt: moment.toIso8601String(),
        ),
      );
      state = fsrs.repeat(state, FSRSGrade.fromQuality(quality)!).state;
    }
  }
  recorded.sort((a, b) => _start(a).compareTo(_start(b)));
  return recorded;
}

List<SessionDigest> _digests(List<ReviewSession> sessions) => [
      for (final s in sessions)
        SessionDigest(
          lessonId: s.lessonId,
          startedAt: _start(s),
          durationSeconds: s.durationSeconds,
        ),
    ];

/// The 90-day activity series the analytics pass reads, bucketed by **local**
/// calendar day off the session digests (the repository buckets in Dart for
/// the same reason: timestamps are stored in UTC).
List<DailyActivity> _daily(List<SessionDigest> digests, DateTime now) {
  final base =
      DateTime(now.year, now.month, now.day).subtract(const Duration(days: 89));
  final out = <DailyActivity>[];
  for (var i = 0; i < 90; i++) {
    final day = base.add(Duration(days: i));
    var count = 0;
    var seconds = 0;
    for (final digest in digests) {
      final local = digest.startedAt;
      if (local.year == day.year &&
          local.month == day.month &&
          local.day == day.day) {
        count++;
        seconds += digest.durationSeconds;
      }
    }
    out.add(
      DailyActivity(date: day, reviewCount: count, totalSeconds: seconds),
    );
  }
  return out;
}

OverallStats _overall({
  required Map<int, int> counts,
  required Map<int, int> seconds,
  required int lessonCount,
}) {
  const empty = PeriodSummary(label: '', reviewCount: 0, totalSeconds: 0);
  var reviews = 0;
  var totalSeconds = 0;
  for (final entry in counts.entries) {
    reviews += entry.value;
    totalSeconds += seconds[entry.key] ?? 0;
  }
  return OverallStats(
    totalLessons: lessonCount,
    totalReviews: reviews,
    totalSeconds: totalSeconds,
    mostReviewed: null,
    perLesson: const [],
    today: empty,
    thisWeek: empty,
    thisMonth: empty,
  );
}

OverallStats _overallFrom({
  required List<ReviewSession> sessions,
  required int lessonCount,
}) {
  final counts = <int, int>{};
  final seconds = <int, int>{};
  for (final session in sessions) {
    counts[session.lessonId] = (counts[session.lessonId] ?? 0) + 1;
    seconds[session.lessonId] =
        (seconds[session.lessonId] ?? 0) + session.durationSeconds;
  }
  return _overall(
    counts: counts,
    seconds: seconds,
    lessonCount: lessonCount,
  );
}

// --- Small helpers --------------------------------------------------------

DateTime _start(ReviewSession s) => DateTime.parse(s.startTime);
DateTime _end(ReviewSession s) => DateTime.parse(s.endTime);

int _days(Duration gap) {
  final days = gap.inDays;
  if (days < 0) return 0;
  return days > 36500 ? 36500 : days;
}

String _stamp(ReviewSession s) => _end(s).toIso8601String().substring(5, 16);
