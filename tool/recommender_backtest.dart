// Recommender backtest, run through the PRODUCTION path.
//
// Both arms call the same entry point the stats tab uses -
// AnalyticsService.calculateInsights - and differ only in whether the graded
// sessions are handed over, which is what the app did and did not have across
// this work. No private method and no injected clock: the primary arms pass no
// `now:` at all, so the pass runs on its own wall clock, exactly as the app's
// own call does (`AppViewModel` passes `now: _now()`, which is the same
// instant).
//
//   dart run tool/recommender_backtest.dart <history.json>
//
// Read-only: reads a history export and prints what the card would render.
import 'dart:convert';
import 'dart:io';

import 'package:study_review_tracker/models/lesson.dart';
import 'package:study_review_tracker/models/review_session.dart';
import 'package:study_review_tracker/models/session_digest.dart';
import 'package:study_review_tracker/models/statistics.dart';
import 'package:study_review_tracker/services/analytics_service.dart';
import 'package:study_review_tracker/services/fsrs.dart';
import 'package:study_review_tracker/services/smart_recommender.dart';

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
  final sessions =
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
  final graded = sessions.where(_graded).toList(growable: false);

  stdout.writeln('history: $path');
  stdout.writeln(
    'lessons: ${lessons.length}  flagged: ${sessions.length}  '
    'graded: ${graded.length}',
  );
  stdout.writeln('');

  // The app's own call: no injected clock. `clock()` in AppViewModel is
  // DateTime.now, and the pass defaults to the same instant.
  final blind = _pass(lessons, sessions, null);
  final now = _pass(lessons, sessions, graded);
  _report(
    'PRODUCTION PATH, app clock (what the card renders today)',
    lessons,
    sessions,
    graded,
    blind,
    now,
  );

  // Same production call, time-travelled far enough for the whole-day elapsed
  // counter to tip: the moment the grades can outrank the streak.
  final later = DateTime.now().add(const Duration(days: 2));
  final blindLater = _pass(lessons, sessions, null, now: later);
  final nowLater = _pass(lessons, sessions, graded, now: later);
  _report(
    'SAME PATH, reference moved +2 days (clearly time-travelled)',
    lessons,
    sessions,
    graded,
    blindLater,
    nowLater,
  );
}

void _report(
  String title,
  List<Lesson> lessons,
  List<ReviewSession> sessions,
  List<ReviewSession> graded,
  AnalyticsInsights blind,
  AnalyticsInsights now,
) {
  stdout.writeln('== $title ==');
  stdout.writeln(
    'lesson | flagged | graded | days since last graded | '
    'dueSoon OLD -> NOW | score OLD -> NOW | reason OLD -> NOW',
  );
  final blindBy = {
    for (final r in blind.smartRecommendations) r.lesson.lessonId: r,
  };
  final nowBy = {
    for (final r in now.smartRecommendations) r.lesson.lessonId: r,
  };
  for (final lesson in lessons) {
    final mine = sessions
        .where((s) => s.lessonId == lesson.lessonId)
        .toList(growable: false);
    final g = mine.where(_graded).toList(growable: false);
    final lastGraded = g.isEmpty
        ? null
        : DateTime.parse(g.last.startTime).toLocal();
    final idle = lastGraded == null
        ? 'n/a'
        : '${DateTime.now().difference(lastGraded).inDays}';
    final b = blindBy[lesson.lessonId];
    final n = nowBy[lesson.lessonId];
    stdout.writeln(
      '${lesson.name} | ${mine.length} | ${g.length} | $idle | '
      '${_due(b)} -> ${_due(n)} | ${_score(b)} -> ${_score(n)} | '
      '${b?.primaryReason ?? '-'} -> ${n?.primaryReason ?? '-'}',
    );
  }
  stdout.writeln('');
  stdout.writeln(
    'the sentence the stats card renders (_NextRead shows the '
    'first entry verbatim):',
  );
  for (final lesson in lessons) {
    final b = blindBy[lesson.lessonId];
    final n = nowBy[lesson.lessonId];
    stdout.writeln('  ${lesson.name}:');
    stdout.writeln('    OLD  "${b?.explanation ?? '(not recommended)'}"');
    stdout.writeln('    NOW  "${n?.explanation ?? '(not recommended)'}"');
  }
  final top = now.smartRecommendations.isEmpty
      ? null
      : now.smartRecommendations.first;
  stdout.writeln('');
  stdout.writeln(
    'top card NOW: ${top?.lesson.name ?? '(none)'} -> '
    '"${top?.explanation ?? ''}"',
  );
  stdout.writeln('');
}

AnalyticsInsights _pass(
  List<Lesson> lessons,
  List<ReviewSession> sessions,
  List<ReviewSession>? graded, {
  DateTime? now,
}) {
  final reference = now ?? DateTime.now();
  return AnalyticsService().calculateInsights(
    sessions: [
      for (final s in sessions)
        SessionDigest(
          lessonId: s.lessonId,
          startedAt: DateTime.parse(s.startTime).toLocal(),
          durationSeconds: s.durationSeconds,
        ),
    ],
    dailyActivity: _daily(sessions, reference),
    overallStats: _overall(sessions, lessons.length),
    lessons: lessons,
    now: now,
    baseIntervalsDays: const [1, 3, 7, 14, 30],
    fsrs: const FSRS(),
    ratedSessions: graded,
    dailyGoalMinutes: 60,
  );
}

String _due(SmartRecommendation? r) =>
    r == null ? '-' : (r.signals['dueSoon'] ?? -1).toStringAsFixed(3);

String _score(SmartRecommendation? r) =>
    r == null ? '-' : r.score.toStringAsFixed(3);

bool _graded(ReviewSession s) =>
    s.quality != null && s.quality! >= 0 && s.quality! <= 2;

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

OverallStats _overall(List<ReviewSession> sessions, int lessons) {
  const empty = PeriodSummary(label: '', reviewCount: 0, totalSeconds: 0);
  var seconds = 0;
  for (final s in sessions) {
    seconds += s.durationSeconds;
  }
  return OverallStats(
    totalLessons: lessons,
    totalReviews: sessions.length,
    totalSeconds: seconds,
    mostReviewed: null,
    perLesson: const [],
    today: empty,
    thisWeek: empty,
    thisMonth: empty,
  );
}
