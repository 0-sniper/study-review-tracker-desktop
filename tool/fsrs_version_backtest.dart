// FSRS-5 vs FSRS-6 on one history - the evidence behind the engine upgrade.
//
//   dart run tool/fsrs_version_backtest.dart                 # simulated history
//   dart run tool/fsrs_version_backtest.dart <history.json>  # a real export
//
// Both engines are the REAL `FSRS` class. FSRS-6 is its published parameter
// set; FSRS-5 is `FSRSParameters.legacyFsrs5()` - the nineteen published
// FSRS-5 weights with w19 = 0 and w20 = 0.5, which reproduces the old curve
// exactly (0.9^(-1/0.5) - 1 == 19/81).
//
// The same graded history is replayed through both with the app's own wait
// contract (`fsrsGapDays`, completion to completion), and only reviews a whole
// day behind the previous one are scored: a same-day repeat is at R == 1 under
// every parameter set and cannot tell two curves apart. Scores are the mean
// log-loss and Brier of the recall the user actually recorded, so lower is
// better on both.
//
// The tool calls a version a win only when it clears 2% on BOTH penalties -
// `FsrsOptimizer.defaultMinRelativeImprovement`, the same bar the calibration
// gate applies - and otherwise says so instead of claiming an improvement.
//
// History JSON shape (read-only):
//   {"sessions": [{"lessonId": 1, "startTime": "...", "endTime": "...",
//                  "quality": 1}, ...]}
// Quality follows the app's scale: 0 forgot, 1 normal, 2 easy, 3 hard.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:study_review_tracker/features/review/services/fsrs.dart';
import 'package:study_review_tracker/features/review/services/fsrs_replay.dart';

/// One graded review: when it ran and what the user answered.
typedef _Review = ({DateTime start, DateTime end, FSRSGrade grade});

typedef _Score = ({int count, double logLoss, double brier});

/// The adoption bar this report judges the engine by.
const double _minRelativeImprovement = 0.02;

void main(List<String> args) {
  final chains = args.isEmpty ? _simulated(seed: 7) : _load(args.first);
  if (chains.isEmpty) {
    stderr.writeln('No graded reviews with both timestamps; nothing to score.');
    exit(2);
  }

  final legacy = _score(FSRS(FSRSParameters.legacyFsrs5()), chains);
  final current = _score(const FSRS(), chains);
  if (legacy.count == 0) {
    stderr.writeln(
      'Only same-day or first reviews; the curves cannot be told apart.',
    );
    exit(2);
  }

  stdout.writeln('Scored ${legacy.count} informative graded reviews '
      'across ${chains.length} lessons.');
  _printModel('FSRS-5', legacy);
  _printModel('FSRS-6', current);

  final logLossGain = (legacy.logLoss - current.logLoss) / legacy.logLoss;
  final brierGain = (legacy.brier - current.brier) / legacy.brier;
  stdout.writeln('');
  stdout.writeln('FSRS-6 minus FSRS-5: '
      '${_signed(logLossGain)} log-loss, ${_signed(brierGain)} Brier.');
  final wins = logLossGain >= _minRelativeImprovement &&
      brierGain >= _minRelativeImprovement;
  if (wins) {
    stdout.writeln('The new engine clears both penalties by at least 2%.');
  } else if (logLossGain <= 0 && brierGain <= 0) {
    stdout.writeln('The new engine is not better on this history. It still '
        'ships because FSRS-6 is the published model; the calibration gate '
        'keeps whichever parameters win on the held-out tail.');
  } else {
    stdout.writeln('The difference is below the 2% bar on at least one '
        'penalty - not a measurable win on this history.');
  }
}

void _printModel(String name, _Score score) {
  stdout.writeln('$name: log-loss ${score.logLoss.toStringAsFixed(4)}, '
      'Brier ${score.brier.toStringAsFixed(4)}');
}

String _signed(double share) =>
    '${share >= 0 ? '+' : ''}${(share * 100).toStringAsFixed(1)}%';

/// Replays every lesson through [fsrs] and scores the recall at each review
/// that has a whole day behind it.
_Score _score(FSRS fsrs, Map<int, List<_Review>> chains) {
  var count = 0;
  var logLoss = 0.0;
  var brier = 0.0;
  for (final chain in chains.values) {
    var state = fsrs.initState();
    DateTime? prevEnd;
    for (final review in chain) {
      final last = prevEnd;
      if (last != null) {
        state = state.copyWith(
          elapsedDays: fsrsGapDays(previousEnd: last, nextEnd: review.end),
        );
        final p = fsrs
            .getRetrievability(state, state.elapsedDays)
            .clamp(1e-4, 1 - 1e-4)
            .toDouble();
        final recalled = review.grade != FSRSGrade.again;
        logLoss += recalled ? -math.log(p) : -math.log(1 - p);
        brier += math.pow(p - (recalled ? 1.0 : 0.0), 2).toDouble();
        count += 1;
      }
      state = fsrs.repeat(state, review.grade).state;
      prevEnd = review.end;
    }
  }
  return (
    count: count,
    logLoss: count == 0 ? 0 : logLoss / count,
    brier: count == 0 ? 0 : brier / count,
  );
}

/// A deterministic learner whose grades follow the published FSRS-6 curve, so
/// the comparison has a known truth behind it instead of an assumption.
Map<int, List<_Review>> _simulated({required int seed}) {
  final random = math.Random(seed);
  const truth = FSRS();
  final chains = <int, List<_Review>>{};
  for (var lesson = 1; lesson <= 6; lesson++) {
    final reviews = <_Review>[];
    var state = truth.initState();
    var time = DateTime(2026, 1, 1, 9);
    for (var i = 0; i < 14; i++) {
      if (i > 0) {
        final gap = 4 + random.nextInt(26);
        time = time.add(Duration(days: gap));
        state = state.copyWith(elapsedDays: gap);
      }
      final r = state.stability <= 0
          ? 0.9
          : truth.getRetrievability(state, state.elapsedDays);
      final roll = random.nextDouble();
      final FSRSGrade grade;
      if (roll > r) {
        grade = FSRSGrade.again;
      } else if (roll < r * 0.15) {
        grade = FSRSGrade.hard;
      } else {
        grade = FSRSGrade.good;
      }
      final end = time.add(const Duration(minutes: 30));
      reviews.add((start: time, end: end, grade: grade));
      state = truth.repeat(state, grade).state;
      time = end;
    }
    chains[lesson] = reviews;
  }
  return chains;
}

Map<int, List<_Review>> _load(String path) {
  final raw = jsonDecode(File(path).readAsStringSync());
  final rows =
      raw is Map<String, dynamic> ? raw['sessions'] as List : raw as List;
  final chains = <int, List<_Review>>{};
  for (final row in rows.whereType<Map<String, dynamic>>()) {
    final grade = FSRSGrade.fromQuality(row['quality'] as int?);
    final start = DateTime.tryParse('${row['startTime']}');
    final end = DateTime.tryParse('${row['endTime']}');
    final lessonId = row['lessonId'];
    if (grade == null || start == null || end == null || lessonId is! int) {
      continue;
    }
    chains
        .putIfAbsent(lessonId, () => <_Review>[])
        .add((start: start, end: end, grade: grade));
  }
  for (final list in chains.values) {
    list.sort((a, b) => a.start.compareTo(b.start));
  }
  return chains;
}
