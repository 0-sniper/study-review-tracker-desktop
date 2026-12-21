// Isolation-forest anomaly detection over the daily study pattern.
//
// Pure Dart, seeded and deterministic. One isolation forest scores every
// observed day on the plan's feature vector (minutes, review count, session
// count, average session length, hour-of-day entropy); the three explainable
// flag rules decide which days are actually reported, and every reported day
// carries the forest score so the list can be ordered best-first. A forest
// flag with no matching rule is deliberately not reported: the architecture
// principle is that every AI output ships a reason, and a score alone is not
// one.

import 'dart:math' as math;

import '../../../core/formatting/fa_format.dart';
import '../../../shared/models/session_digest.dart';
import '../../../shared/models/statistics.dart';

/// What kind of break from routine a flagged day is.
enum StudyAnomalyKind { unusuallyLong, oddHour, suddenDrop }

/// One day whose pattern broke from the user's own baseline.
class StudyAnomaly {
  const StudyAnomaly({
    required this.date,
    required this.kind,
    required this.score,
    required this.message,
  });

  /// The local calendar day that was flagged.
  final DateTime date;

  /// The strongest explanation for the flag. Volume anomalies outrank
  /// schedule ones: [StudyAnomalyKind.unusuallyLong], then
  /// [StudyAnomalyKind.suddenDrop], then [StudyAnomalyKind.oddHour].
  final StudyAnomalyKind kind;

  /// Isolation-forest score in (0, 1], higher = more isolated. Deterministic
  /// for a fixed seed, so a re-run reports the same day the same way.
  final double score;

  /// Ready-to-show Persian sentence with the actual numbers.
  final String message;

  /// The next step that fits this kind of day, ready to print under
  /// [message]. Constant per kind and free of numbers on purpose: the
  /// diagnosis already carries the day's figures, and a second sentence
  /// restating them would read as a second explanation instead of advice.
  String get suggestion => switch (kind) {
        StudyAnomalyKind.unusuallyLong =>
          'دفعهٔ بعد حجم مطالعه را پله‌ای بالا ببر و بین جلسه‌ها استراحت بگذار.',
        StudyAnomalyKind.oddHour =>
          'جلسه‌های بامداد را به ساعت همیشگی مطالعه منتقل کن.',
        StudyAnomalyKind.suddenDrop =>
          'یک جلسهٔ کوتاه امروز کافی است تا رشتهٔ مطالعه دوباره راه بیفتد.',
      };

  @override
  String toString() => 'StudyAnomaly($kind, ${date.toIso8601String()}, '
      'score=${score.toStringAsFixed(3)})';
}

/// One internal or terminal node of an isolation tree.
sealed class _Node {
  const _Node();
}

class _Leaf extends _Node {
  const _Leaf(this.size);

  final int size;
}

class _Split extends _Node {
  const _Split({
    required this.feature,
    required this.value,
    required this.left,
    required this.right,
  });

  final int feature;
  final double value;
  final _Node left;
  final _Node right;
}

/// The classic isolation forest (Liu et al., 2008): an ensemble of random
/// axis-aligned trees, where anomalous points isolate in fewer splits. The
/// path-length adjustment uses the harmonic number of the terminal node's
/// sample size, exactly as in the paper.
class _IsolationForest {
  const _IsolationForest({
    required this.seed,
    required this.treeCount,
    required this.subsampleSize,
  });

  final int seed;
  final int treeCount;
  final int subsampleSize;

  /// Scores every point; the returned list is parallel to [points].
  List<double> score(List<List<double>> points) {
    final n = points.length;
    if (n == 0) return const [];
    final width = points.first.length;
    final rng = math.Random(seed);
    final psi = math.min(subsampleSize, n);
    final heightLimit =
        psi <= 1 ? 1 : (math.log(psi) / math.ln2).ceil().clamp(1, 64);
    final paths = List<double>.filled(n, 0);
    for (var t = 0; t < treeCount; t++) {
      final indices = List<int>.generate(n, (i) => i)..shuffle(rng);
      final sample = indices.sublist(0, psi);
      final root = _build(sample, points, width, 0, heightLimit, rng);
      for (var i = 0; i < n; i++) {
        paths[i] += _pathLength(root, points[i], 0);
      }
    }
    final norm = _harmonic(psi);
    if (norm <= 0) return List<double>.filled(n, 0.5);
    return [
      for (final path in paths)
        math.pow(2, -(path / treeCount) / norm).toDouble(),
    ];
  }

  _Node _build(
    List<int> sample,
    List<List<double>> points,
    int width,
    int depth,
    int heightLimit,
    math.Random rng,
  ) {
    if (sample.length <= 1 || depth >= heightLimit) {
      return _Leaf(sample.length);
    }
    final feature = rng.nextInt(width);
    var min = points[sample.first][feature];
    var max = min;
    for (final i in sample.skip(1)) {
      final value = points[i][feature];
      if (value < min) min = value;
      if (value > max) max = value;
    }
    if (min >= max) return _Leaf(sample.length);
    final split = min + rng.nextDouble() * (max - min);
    final left = <int>[];
    final right = <int>[];
    for (final i in sample) {
      (points[i][feature] < split ? left : right).add(i);
    }
    if (left.isEmpty || right.isEmpty) return _Leaf(sample.length);
    return _Split(
      feature: feature,
      value: split,
      left: _build(left, points, width, depth + 1, heightLimit, rng),
      right: _build(right, points, width, depth + 1, heightLimit, rng),
    );
  }

  double _pathLength(_Node node, List<double> point, int depth) {
    final current = node;
    if (current is _Leaf) return depth + _harmonic(current.size);
    final split = current as _Split;
    final next = point[split.feature] < split.value ? split.left : split.right;
    return _pathLength(next, point, depth + 1);
  }

  /// The paper's c(n): twice the harmonic number of n-1 minus twice (n-1)/n.
  double _harmonic(int n) {
    if (n <= 1) return 0;
    return 2 * (math.log(n - 1) + _eulerGamma) - 2.0 * (n - 1) / n;
  }

  static const _eulerGamma = 0.5772156649;
}

/// Per-day features for one observed calendar day, plus the schedule facts
/// the flag rules need.
class _DayFeatures {
  const _DayFeatures({
    required this.date,
    required this.minutes,
    required this.reviewCount,
    required this.sessionCount,
    required this.avgSessionMinutes,
    required this.hourEntropy,
    required this.nightSessionHour,
  });

  final DateTime date;
  final double minutes;
  final int reviewCount;
  final int sessionCount;
  final double avgSessionMinutes;
  final double hourEntropy;

  /// Hour of the day's earliest session between 00:00 and 06:00, if any.
  final int? nightSessionHour;

  List<double> get vector => [
        minutes,
        reviewCount.toDouble(),
        sessionCount.toDouble(),
        avgSessionMinutes,
        hourEntropy,
      ];
}

/// Flags days whose study pattern broke from the user's own baseline.
class StudyAnomalyDetector {
  const StudyAnomalyDetector({
    this.seed = 7,
    this.treeCount = 100,
    this.subsampleSize = 64,
  });

  /// Forest randomness source. The default is fixed so the same history
  /// always produces the same scores - a report that changes between runs
  /// is a report nobody trusts.
  final int seed;
  final int treeCount;
  final int subsampleSize;

  /// Observed days the detector needs before it says anything at all. The
  /// burnout factor uses the same floor: under two weeks there is no
  /// baseline to break from, only noise.
  static const int minObservedDays = 14;

  /// How many days back the per-day baseline looks.
  static const int baselineWindowDays = 7;

  /// Active days the baseline needs to judge a long day.
  static const int baselineMinActiveDays = 3;

  /// All seven preceding days must be active for a drop to read as "after a
  /// consistent streak" - otherwise it is just a quiet week.
  static const int streakWindowDays = 7;

  /// A day at least this multiple of its baseline is unusually long.
  static const double longMultiplier = 2.5;

  /// A day at or below this fraction of its baseline is a sudden drop.
  static const double dropFactor = 0.35;

  /// Sessions starting before 06:00 are "at an odd hour".
  static const int nightEndHour = 6;

  /// Reported anomalies, best first - enough to act on, not a second log.
  static const int maxAnomalies = 5;

  /// Detects the flagged days, best (most isolated) first.
  ///
  /// [sessions] - session digests (local times); [dailyActivity] - the
  /// zero-filled daily series, oldest first. Days before the first active
  /// day are unobserved, not inactive, and never scored.
  List<StudyAnomaly> detect({
    required List<SessionDigest> sessions,
    required List<DailyActivity> dailyActivity,
  }) {
    final days = _observe(dailyActivity);
    if (days.length < minObservedDays) return const [];
    final byDate = _sessionsByDate(sessions);
    final features = [
      for (final day in days) _featuresFor(day, byDate[day.date] ?? const []),
    ];
    final scores = _IsolationForest(
      seed: seed,
      treeCount: treeCount,
      subsampleSize: subsampleSize,
    ).score([for (final f in features) f.vector]);

    final anomalies = <StudyAnomaly>[];
    for (var i = 0; i < features.length; i++) {
      final anomaly = _classify(features, i, scores[i]);
      if (anomaly != null) anomalies.add(anomaly);
    }
    anomalies.sort(_bestFirst);
    if (anomalies.length > maxAnomalies) {
      anomalies.removeRange(maxAnomalies, anomalies.length);
    }
    return List.unmodifiable(anomalies);
  }

  /// The forest score of every observed day, oldest first - exposed for
  /// callers (and tests) that want the ranking itself, not the flags.
  List<double> isolationScores({
    required List<SessionDigest> sessions,
    required List<DailyActivity> dailyActivity,
  }) {
    final days = _observe(dailyActivity);
    if (days.isEmpty) return const [];
    final byDate = _sessionsByDate(sessions);
    final features = [
      for (final day in days) _featuresFor(day, byDate[day.date] ?? const []),
    ];
    return _IsolationForest(
      seed: seed,
      treeCount: treeCount,
      subsampleSize: subsampleSize,
    ).score([for (final f in features) f.vector]);
  }

  /// The observed slice of the zero-filled series: from the first active day
  /// on. Same rule as the analytics pass, so "silence before the learner
  /// arrived" cannot masquerade as history.
  List<DailyActivity> _observe(List<DailyActivity> dailyActivity) {
    final firstActive = dailyActivity.indexWhere((d) => d.totalSeconds > 0);
    if (firstActive < 0) return const [];
    return dailyActivity.sublist(firstActive);
  }

  Map<DateTime, List<SessionDigest>> _sessionsByDate(
    List<SessionDigest> sessions,
  ) {
    final byDate = <DateTime, List<SessionDigest>>{};
    for (final session in sessions) {
      final date = DateTime(
        session.startedAt.year,
        session.startedAt.month,
        session.startedAt.day,
      );
      byDate.putIfAbsent(date, () => []).add(session);
    }
    return byDate;
  }

  _DayFeatures _featuresFor(
    DailyActivity day,
    List<SessionDigest> daySessions,
  ) {
    final minutes = day.totalSeconds / 60.0;
    final sessionCount = daySessions.length;
    final hours = [for (final s in daySessions) s.startedAt.hour];
    int? nightHour;
    for (final hour in hours) {
      if (hour < nightEndHour && (nightHour == null || hour < nightHour)) {
        nightHour = hour;
      }
    }
    var entropy = 0.0;
    if (hours.length > 1) {
      final counts = <int, int>{};
      for (final hour in hours) {
        counts.update(hour, (c) => c + 1, ifAbsent: () => 1);
      }
      for (final count in counts.values) {
        final p = count / hours.length;
        entropy -= p * math.log(p);
      }
    }
    return _DayFeatures(
      date: day.date,
      minutes: minutes,
      reviewCount: day.reviewCount,
      sessionCount: sessionCount,
      avgSessionMinutes: sessionCount > 0 ? minutes / sessionCount : 0.0,
      hourEntropy: entropy,
      nightSessionHour: nightHour,
    );
  }

  /// Decides whether day [i] is flagged, and by which rule. The baseline is
  /// the mean over the active days inside the preceding
  /// [baselineWindowDays]; a long day needs [baselineMinActiveDays] of them,
  /// a drop needs a full week of activity behind it.
  StudyAnomaly? _classify(
    List<_DayFeatures> features,
    int i,
    double score,
  ) {
    final day = features[i];
    final from = math.max(0, i - baselineWindowDays);
    final previous = features.sublist(from, i);
    final active = previous.where((f) => f.minutes > 0).toList();
    final baselineMean = active.isEmpty
        ? 0.0
        : active.fold(0.0, (sum, f) => sum + f.minutes) / active.length;

    if (active.length >= baselineMinActiveDays &&
        baselineMean > 0 &&
        day.minutes >= longMultiplier * baselineMean) {
      return StudyAnomaly(
        date: day.date,
        kind: StudyAnomalyKind.unusuallyLong,
        score: score,
        message: 'مطالعهٔ غیرمعمول طولانی: ${faNum(day.minutes.round())} دقیقه '
            'در برابر میانگین ${faNum(baselineMean.round())} دقیقه در '
            '${faNum(active.length)} روز پیشین',
      );
    }

    if (previous.length >= streakWindowDays &&
        active.length == streakWindowDays &&
        baselineMean > 0 &&
        day.minutes <= dropFactor * baselineMean) {
      return StudyAnomaly(
        date: day.date,
        kind: StudyAnomalyKind.suddenDrop,
        score: score,
        message:
            'افت ناگهانی پس از یک رشتهٔ پیوسته: ${faNum(day.minutes.round())} '
            'دقیقه در برابر میانگین ${faNum(baselineMean.round())} دقیقه در '
            '${faNum(streakWindowDays)} روز پیشین',
      );
    }

    final nightHour = day.nightSessionHour;
    if (nightHour != null) {
      return StudyAnomaly(
        date: day.date,
        kind: StudyAnomalyKind.oddHour,
        score: score,
        message: 'مطالعه در ساعت نامتعارف: ساعت ${faNum(nightHour)} بامداد',
      );
    }
    return null;
  }

  int _bestFirst(StudyAnomaly a, StudyAnomaly b) {
    final byScore = b.score.compareTo(a.score);
    if (byScore != 0) return byScore;
    return a.date.compareTo(b.date);
  }
}
