// Retention backtest for the "lessons at risk of being forgotten" signal.
//
// The evaluation harness the AI layer was missing: it replays the app's own
// recorded review history through the REAL AnalyticsService (no re-implemented
// formulas) and scores what each retention model would have said at the moment
// of every graded review against what the user actually reported.
//
// Read-only: it reads a history export and writes nothing. Run it with:
//
//   dart run tool/retention_backtest.dart <history.json>
//
// The export is one entry per flagged session - lessonId, start/end, duration
// and the recorded quality - see the header of the export script. Ground truth
// is that grade: quality 0 ("forgot") is the event the flag exists to catch,
// 1 ("normal") and 2 ("easy") are not.
import 'dart:convert';
import 'dart:io';

import 'package:study_review_tracker/models/lesson.dart';
import 'package:study_review_tracker/models/review_session.dart';
import 'package:study_review_tracker/models/session_digest.dart';
import 'package:study_review_tracker/models/statistics.dart';
import 'package:study_review_tracker/services/analytics_service.dart';
import 'package:study_review_tracker/services/fsrs.dart';

/// Mirrors AnalyticsService/AdaptiveMemoryService: below this many graded
/// reviews the replay has nothing to say and the fallback heuristic runs.
const int minGradedForFsrs = 2;

class Event {
  Event(
    this.lesson,
    this.moment,
    this.actualQuality,
    this.known,
    this.knownGraded,
    this.gapDays,
  );

  final Lesson lesson;
  final DateTime moment;
  final int actualQuality;
  final List<ReviewSession> known;
  final int knownGraded;
  final int gapDays;

  double? oldRetention;
  double? newRetention;
  int? oldHorizon;
  int? newHorizon;

  bool get oldAlarm => oldRetention != null && oldRetention! < 0.35;
  bool get newAlarm => newRetention != null;
  bool get forgot => actualQuality == 0;
}

void main(List<String> args) {
  final path = args.isNotEmpty ? args.first : 'history.json';
  final file = File(path);
  if (!file.existsSync()) {
    stderr.writeln('history JSON not found: $path');
    exit(2);
  }
  final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  final lessons = <Lesson>[
    for (final l in data['lessons'] as List)
      Lesson(
        lessonId: (l as Map)['lessonId'] as int,
        name: l['name'] as String,
        createdAt: '2026-01-01T00:00:00.000Z',
      ),
  ];
  final all =
      <ReviewSession>[
        for (final s in data['sessions'] as List)
          ReviewSession(
            lessonId: (s as Map)['lessonId'] as int,
            startTime: s['start'] as String,
            endTime: s['end'] as String,
            durationSeconds: s['durationSeconds'] as int,
            countsAsReview: true,
            quality: s['quality'] as int?,
            createdAt: s['start'] as String,
          ),
      ]..sort(
        (a, b) =>
            DateTime.parse(a.startTime).compareTo(DateTime.parse(b.startTime)),
      );

  final events = <Event>[];
  for (final lesson in lessons) {
    final mine = all
        .where((s) => s.lessonId == lesson.lessonId)
        .toList(growable: false);
    final graded = mine.where(_graded).toList(growable: false);
    for (var i = 1; i < graded.length; i++) {
      final moment = DateTime.parse(graded[i].startTime);
      // Only what the app knew at that instant. A grade is recorded when its
      // review ends, so the event under test cannot leak into its own input.
      final known = mine
          .where((s) => DateTime.parse(s.startTime).isBefore(moment))
          .toList(growable: false);
      events.add(
        Event(
          lesson,
          moment,
          graded[i].quality!,
          known,
          known.where(_graded).length,
          moment.difference(DateTime.parse(graded[i - 1].startTime)).inDays,
        ),
      );
    }
  }

  for (final e in events) {
    e.oldRetention = _retention(
      _run(e, e.moment, useFsrs: false),
      e.lesson.lessonId!,
    );
    e.newRetention = _retention(
      _run(e, e.moment, useFsrs: true),
      e.lesson.lessonId!,
    );
    e.oldHorizon = _warningHorizon(e, useFsrs: false);
    e.newHorizon = _warningHorizon(e, useFsrs: true);
  }
  stdout.writeln('history: $path');
  stdout.writeln('graded review events scored: ${events.length}');
  stdout.writeln('');
  stdout.writeln(
    'Each row: what the app would have said at that review. '
    '"horizon" is the first idle day',
  );
  stdout.writeln(
    'count at which it warns (bisected through the public API), '
    'or - if it never warns',
  );
  stdout.writeln('within ten years.');
  stdout.writeln('');
  stdout.writeln(
    'lesson | gap(d) | reviews known | graded known | actual | '
    'old at that moment | old horizon | new at that moment | new horizon',
  );
  for (final e in events) {
    stdout.writeln(
      '${e.lesson.name} | ${e.gapDays} | ${e.known.length} | '
      '${e.knownGraded} | ${_label(e.actualQuality)} | '
      '${_cell(e.oldRetention, e.oldAlarm)} | '
      '${_days(e.oldHorizon)} | ${_cell(e.newRetention, e.newAlarm)} | '
      '${_days(e.newHorizon)}'
      '${e.knownGraded >= minGradedForFsrs ? '' : ' (fallback)'}',
    );
  }

  final forgot = events.where((e) => e.forgot).toList();
  final fine = events.where((e) => !e.forgot).toList();
  stdout.writeln('');
  stdout.writeln(
    'events=${events.length} forgot=${forgot.length} '
    'normal_or_easy=${fine.length}',
  );
  for (final useNew in [false, true]) {
    final hit = forgot.where((e) => useNew ? e.newAlarm : e.oldAlarm).length;
    final falseAlarm = fine
        .where((e) => useNew ? e.newAlarm : e.oldAlarm)
        .length;
    stdout.writeln(
      '${useNew ? 'fsrs' : 'old '} model: alarms=${hit + falseAlarm} '
      'caught_forgets=$hit/${forgot.length} '
      'false_alarms=$falseAlarm/${fine.length}',
    );
  }

  // The uncensored comparison: how long a lesson may sit idle before the app
  // raises its at-risk flag. The service only reports a number for lessons
  // already under the moderate threshold, so the idle horizon is the sharpest
  // difference the public output exposes.
  final oldHorizons = [for (final e in events) _days(e.oldHorizon)];
  final newHorizons = [for (final e in events) _days(e.newHorizon)];
  stdout.writeln('');
  stdout.writeln('warning horizon (idle days until the app flags the lesson):');
  stdout.writeln('  old model  -> ${oldHorizons.toSet().toList()..sort()}');
  stdout.writeln('  fsrs model -> ${newHorizons.toSet().toList()..sort()}');
  final moved = [
    for (var i = 0; i < events.length; i++)
      if (oldHorizons[i] != newHorizons[i]) i,
  ].length;
  stdout.writeln('  events where the horizon moved: $moved/${events.length}');
}

bool _graded(ReviewSession s) =>
    s.quality != null && s.quality! >= 0 && s.quality! <= 2;

/// One analytics pass as the app would have run it at [now], scoped to a
/// single lesson so the three-item recommendation cap cannot hide the verdict
/// for the lesson under test.
AnalyticsInsights _run(Event event, DateTime now, {required bool useFsrs}) {
  return AnalyticsService().calculateInsights(
    sessions: [
      for (final s in event.known)
        SessionDigest(
          lessonId: s.lessonId,
          startedAt: DateTime.parse(s.startTime).toLocal(),
          durationSeconds: s.durationSeconds,
        ),
    ],
    dailyActivity: _daily(event, now),
    overallStats: _overall(event),
    lessons: [event.lesson],
    now: now,
    baseIntervalsDays: const [1, 3, 7, 14, 30],
    fsrs: useFsrs ? const FSRS() : null,
    ratedSessions: useFsrs ? event.known.where(_graded).toList() : null,
    dailyGoalMinutes: 60,
  );
}

/// The first idle-day count at which the app warns about this lesson, found by
/// bisecting the reference time through the public API (the service reports a
/// number only once a lesson is under the moderate threshold, so the horizon
/// is the sharpest uncensored difference the output exposes). Null when the
/// lesson would not be flagged even after [maxDays] of silence.
int? _warningHorizon(Event event, {required bool useFsrs, int maxDays = 3650}) {
  bool alarmedAt(int days) =>
      _run(
        event,
        event.moment.add(Duration(days: days)),
        useFsrs: useFsrs,
      ).forgettingRiskLessons >
      0;

  if (alarmedAt(0)) return 0;
  if (!alarmedAt(maxDays)) return null;
  var lo = 0;
  var hi = maxDays;
  while (hi - lo > 1) {
    final mid = lo + (hi - lo) ~/ 2;
    if (alarmedAt(mid)) {
      hi = mid;
    } else {
      lo = mid;
    }
  }
  return hi;
}

/// The lesson's estimated retention, read off the app's own output. The
/// service reports a number only once a lesson is under the moderate
/// threshold, so null means "healthy - not worth a mention".
double? _retention(AnalyticsInsights insights, int lessonId) {
  for (final r in insights.recommendations) {
    if (r.lessonId == lessonId) return r.retentionEstimate;
  }
  return null;
}

OverallStats _overall(Event event) {
  const empty = PeriodSummary(label: '', reviewCount: 0, totalSeconds: 0);
  var seconds = 0;
  for (final s in event.known) {
    seconds += s.durationSeconds;
  }
  return OverallStats(
    totalLessons: 1,
    totalReviews: event.known.length,
    totalSeconds: seconds,
    mostReviewed: null,
    perLesson: const [],
    today: empty,
    thisWeek: empty,
    thisMonth: empty,
  );
}

List<DailyActivity> _daily(Event event, DateTime now) {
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
    for (final s in event.known) {
      final local = DateTime.parse(s.startTime).toLocal();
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

String _cell(double? retention, bool alarm) {
  if (retention == null) return 'healthy';
  return '${retention.toStringAsFixed(3)}${alarm ? ' ALARM' : ''}';
}

String _days(int? horizon) => horizon == null ? 'never' : '$horizon d';

String _label(int quality) => switch (quality) {
  0 => 'forgot',
  1 => 'normal',
  _ => 'easy',
};
