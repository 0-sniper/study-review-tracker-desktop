import 'dart:math' as math;

import '../../../core/formatting/fa_format.dart';
import '../../../shared/models/session_digest.dart';
import '../../../shared/models/statistics.dart';

/// The recurring pattern the user's last window of activity falls into.
/// Named after AI.md §3.2; deliberately NOT the user-chosen `StudyPersona`
/// from `smart_recommender.dart`, which is a setting, not a measurement.
enum ArchetypeKind { sprinter, marathoner, weekendWarrior, habitual }

/// One classification result: the kind, how confident the vote was, and the
/// Persian title/description the UI can show as-is.
class StudyArchetype {
  const StudyArchetype({
    required this.kind,
    required this.confidence,
    required this.title,
    required this.description,
    required this.memberDays,
    required this.windowDays,
    required this.activeDays,
  });

  final ArchetypeKind kind;

  /// Share of clustered active days that voted for [kind], 0..1.
  final double confidence;

  final String title;
  final String description;

  /// Active days inside the winning vote.
  final int memberDays;

  /// The lookback the classification always reads - `StudyArchetypeService`'s
  /// fixed window, not the member count. Stated beside the pattern so the
  /// vote share cannot imply the service only saw the winning cluster's days.
  final int windowDays;

  /// How many of those days were active at all: the other half of the basis,
  /// and the number [memberDays] is a share of the window's activity.
  final int activeDays;

  @override
  String toString() {
    return 'StudyArchetype('
        '$kind, confidence=${confidence.toStringAsFixed(3)}, '
        'memberDays=$memberDays)';
  }
}

/// Clusters the user's active days (k-means) and labels the winning cluster
/// with the pattern it matches: a sprinter keeps short bursts between wide
/// gaps, a marathoner holds long daily sessions, a weekend warrior stacks
/// Thursday and Friday, and the habitual pattern is steady daily study.
///
/// Guards: the observed span must cover at least [minSpanDays] with at least
/// [minActiveDays] active days and a positive total. Each active day becomes
/// one vector [minutes, gapToPrevActive, hourSpread, weekendFlag]; features
/// are z-standardized, so one heavy-scale feature cannot dominate. The first
/// active day is excluded, because a "gap to before the window" is noise.
///
/// Determinism: the k-means pass is seeded, and each day votes with its own
/// raw features through the label rules, so a window that lives inside one
/// pattern votes one way regardless of where the seeded centers landed; vote
/// ties break by member count, then enum order.
class StudyArchetypeService {
  const StudyArchetypeService({
    this.seed = 11,
    this.clusterCount = 4,
    this.maxIterations = 50,
    this.windowDays = 90,
    this.minSpanDays = 14,
    this.minActiveDays = 4,
  });

  final int seed;
  final int clusterCount;
  final int maxIterations;
  final int windowDays;

  /// Smallest span of observed days worth clustering.
  final int minSpanDays;

  /// Fewer distinct active days than this and the clusters mean nothing.
  final int minActiveDays;

  static const _marathonerMinutes = 90.0;
  static const _shortGapDays = 2.0;
  static const _wideGapDays = 4.0;
  static const _weekendShare = 0.5;

  StudyArchetype? classify({
    required List<DailyActivity> dailyActivity,
    required List<SessionDigest> sessions,
    required DateTime now,
  }) {
    final anchor = _anchor(dailyActivity, now);
    final activeDays = _activeDays(dailyActivity, sessions, anchor);
    if (activeDays.length < minActiveDays) return null;
    final span =
        activeDays.last.date.difference(activeDays.first.date).inDays + 1;
    if (span < minSpanDays) return null;
    if (activeDays.fold<double>(0, (sum, day) => sum + day.totalSeconds / 60) <=
        0) {
      return null;
    }

    final standardizer = _Standardizer(_featureVectors(activeDays, sessions));
    final k = math.min(clusterCount, standardizer.rows);
    final assignment = _KMeans(
      k: k,
      seed: seed,
      maxIterations: maxIterations,
    ).fit(standardizer.zRows);

    // Vote: each cluster's member mean (in raw, human-scale units) decides
    // the cluster's label, and every member then votes for that label. The
    // rules reading centroids instead of lone days keeps a rare odd day
    // inside a large steady cluster from carrying its own vote.
    final clusterRows = List<List<int>>.generate(k, (_) => []);
    for (var i = 0; i < standardizer.rows; i++) {
      clusterRows[assignment[i]].add(i);
    }
    final grouped = <ArchetypeKind, _KindSummary>{};
    for (final rows in clusterRows) {
      if (rows.isEmpty) continue;
      final summary = _summarize(standardizer, rows);
      final group = grouped.putIfAbsent(
        _labelOf(summary.mean),
        () => _KindSummary(),
      );
      group.memberDays += summary.members;
      group.sumMinutes += summary.sumMinutes;
      group.sumGap += summary.sumGap;
      group.sumWeekend += summary.sumWeekend;
    }
    if (grouped.isEmpty) return null;

    final ranked = grouped.keys.toList()
      ..sort((a, b) {
        final byDays = grouped[b]!.memberDays.compareTo(grouped[a]!.memberDays);
        if (byDays != 0) return byDays;
        return a.index.compareTo(b.index);
      });
    final winningKind = ranked.first;
    final winning = grouped[winningKind]!;
    final winningCount = winning.memberDays;

    return StudyArchetype(
      kind: winningKind,
      confidence: winningCount / standardizer.rows,
      title: switch (winningKind) {
        ArchetypeKind.sprinter => 'شتابان',
        ArchetypeKind.marathoner => 'استوار',
        ArchetypeKind.weekendWarrior => 'جنگاور آخر هفته',
        ArchetypeKind.habitual => 'عادتی',
      },
      description: switch (winningKind) {
        ArchetypeKind.sprinter =>
          'الگوی شتابان: جلسه‌های حدود ${faNum(winning.minutesRound)} دقیقه با میانگین وقفهٔ ${faNum(winning.gapRound)} روز',
        ArchetypeKind.marathoner =>
          'الگوی استوار: روزهای حدود ${faNum(winning.minutesRound)} دقیقه با وقفه‌های کوتاه',
        ArchetypeKind.weekendWarrior =>
          'الگوی آخر هفته: ${faNum(winning.weekendPercent)}٪ مطالعه در پنجشنبه و جمعه',
        ArchetypeKind.habitual =>
          'الگوی عادتی: مطالعهٔ تقریباً روزانه حدود ${faNum(winning.minutesRound)} دقیقه',
      },
      memberDays: winningCount,
      windowDays: windowDays,
      activeDays: activeDays.length,
    );
  }

  /// Ties resolve by member count, then enum declaration order, so the same
  /// input always produces the same archetype.
  _ClusterSummary _summarize(_Standardizer standardizer, List<int> rows) {
    var minutes = 0.0;
    var gap = 0.0;
    var spread = 0.0;
    var weekend = 0.0;
    for (final row in rows) {
      final raw = standardizer.rawAt(row);
      minutes += raw[0];
      gap += raw[1];
      spread += raw[2];
      weekend += raw[3];
    }
    final count = rows.length;
    return _ClusterSummary(
      mean: [minutes / count, gap / count, spread / count, weekend / count],
      members: count,
      sumMinutes: minutes,
      sumGap: gap,
      sumWeekend: weekend,
    );
  }

  /// The last observed date inside the data, but never before `now`.
  DateTime _anchor(List<DailyActivity> dailyActivity, DateTime now) {
    var latest = now;
    for (final day in dailyActivity) {
      if (day.date.isAfter(latest)) latest = day.date;
    }
    return latest;
  }

  /// Every local day inside the window that owned activity, sorted.
  List<DailyActivity> _activeDays(
    List<DailyActivity> dailyActivity,
    List<SessionDigest> sessions,
    DateTime anchor,
  ) {
    final first = anchor.subtract(Duration(days: windowDays - 1));
    final byDate = <DateTime, DailyActivity>{};
    for (final day in dailyActivity) {
      final local = DateTime(day.date.year, day.date.month, day.date.day);
      if (!local.isBefore(first) && !local.isAfter(anchor)) {
        byDate[local] = day;
      }
    }
    // A session can own a day the ledger lacks; count it, minuteless.
    for (final session in sessions) {
      final local = DateTime(
        session.startedAt.year,
        session.startedAt.month,
        session.startedAt.day,
      );
      if (!local.isBefore(first) && !local.isAfter(anchor)) {
        byDate.putIfAbsent(
          local,
          () => DailyActivity(
            date: local,
            reviewCount: 1,
            totalSeconds: session.durationSeconds,
          ),
        );
      }
    }
    return byDate.values.where((d) => d.totalSeconds > 0).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
  }

  /// One raw vector per active day, skipping the first (no gap before it).
  List<List<double>> _featureVectors(
    List<DailyActivity> activeDays,
    List<SessionDigest> sessions,
  ) {
    final hoursByDay = <DateTime, List<int>>{};
    for (final session in sessions) {
      final local = DateTime(
        session.startedAt.year,
        session.startedAt.month,
        session.startedAt.day,
      );
      hoursByDay.putIfAbsent(local, () => []).add(session.startedAt.hour);
    }

    final vectors = <List<double>>[];
    for (var i = 1; i < activeDays.length; i++) {
      final day = activeDays[i];
      final prev = activeDays[i - 1];
      final local = DateTime(day.date.year, day.date.month, day.date.day);
      final minutes = day.totalSeconds / 60.0;
      final gap = day.date.difference(prev.date).inDays.clamp(0, 60).toDouble();
      final hours = hoursByDay[local];
      final spread = (hours == null || hours.length < 2)
          ? 0.0
          : (hours.reduce(math.max) - hours.reduce(math.min)).toDouble();
      final weekend = _isWeekend(day.date) ? 1.0 : 0.0;
      vectors.add([minutes, gap, spread, weekend]);
    }
    return vectors;
  }

  /// Iranian weekend: Thursday and Friday (the week starts Saturday here).
  bool _isWeekend(DateTime date) {
    return date.weekday == DateTime.thursday || date.weekday == DateTime.friday;
  }

  /// Label rules on human-scale raw values. The weekend rule beats minutes,
  /// so a heavy Friday cannot masquerade as a marathoner; wide gaps beat
  /// minutes.
  ArchetypeKind _labelOf(List<double> raw) {
    final minutes = raw[0];
    final gap = raw[1];
    final weekend = raw[3];
    if (weekend >= _weekendShare) return ArchetypeKind.weekendWarrior;
    if (minutes >= _marathonerMinutes && gap <= _shortGapDays) {
      return ArchetypeKind.marathoner;
    }
    if (gap >= _wideGapDays) return ArchetypeKind.sprinter;
    return ArchetypeKind.habitual;
  }
}

/// Clusters with the same label merge into one summary; the Persian copy
/// reads its aggregate raw stats.
class _KindSummary {
  int memberDays = 0;
  double sumMinutes = 0;
  double sumGap = 0;
  double sumWeekend = 0;

  int get minutesRound {
    return memberDays == 0 ? 0 : (sumMinutes / memberDays).round();
  }

  int get gapRound {
    return memberDays == 0 ? 0 : (sumGap / memberDays).round();
  }

  int get weekendPercent {
    return memberDays == 0 ? 0 : (sumWeekend / memberDays * 100).round();
  }
}

/// One cluster's member mean in raw units (drives the label) and its sums
/// (feed the winning label's Persian copy).
class _ClusterSummary {
  _ClusterSummary({
    required this.mean,
    required this.members,
    required this.sumMinutes,
    required this.sumGap,
    required this.sumWeekend,
  });

  final List<double> mean;
  final int members;
  final double sumMinutes;
  final double sumGap;
  final double sumWeekend;
}

/// Keeps the z-standardized rows together with the per-feature mean/std, so
/// any row can be mapped back to human scale for the label rules.
class _Standardizer {
  _Standardizer(List<List<double>> raw) {
    rows = raw.length;
    final dimensions = raw.first.length;
    final averages = List<double>.filled(dimensions, 0);
    for (final vector in raw) {
      for (var d = 0; d < dimensions; d++) {
        averages[d] += vector[d];
      }
    }
    for (var d = 0; d < dimensions; d++) {
      averages[d] /= rows;
    }
    final deviations = List<double>.filled(dimensions, 0);
    for (final vector in raw) {
      for (var d = 0; d < dimensions; d++) {
        final diff = vector[d] - averages[d];
        deviations[d] += diff * diff;
      }
    }
    // A constant feature carries no signal; keep the unit scale so it turns
    // into zeros instead of blowing up one dimension.
    mean = averages;
    std = [
      for (var d = 0; d < dimensions; d++)
        math.max(math.sqrt(deviations[d] / rows), 1e-9),
    ];
    zRows = [
      for (final vector in raw)
        [
          for (var d = 0; d < dimensions; d++) (vector[d] - mean[d]) / std[d],
        ],
    ];
  }

  late final int rows;
  late final List<double> mean;
  late final List<double> std;
  late final List<List<double>> zRows;

  /// The row in raw units again (the z-mapping is affine, so this is exact).
  List<double> rawAt(int row) {
    return [
      for (var d = 0; d < zRows[row].length; d++)
        zRows[row][d] * std[d] + mean[d],
    ];
  }
}

/// Deterministic k-means: k-means++ seeding plus Lloyd iterations. Empty
/// clusters keep their center and go silent, so the vote stays valid.
class _KMeans {
  _KMeans({required this.k, required this.seed, required this.maxIterations});

  final int k;
  final int seed;
  final int maxIterations;

  List<int> fit(List<List<double>> vectors) {
    final random = math.Random(seed);
    final centers = _seedCenters(vectors, random);
    final assignment = List.filled(vectors.length, 0);
    for (var iteration = 0; iteration < maxIterations; iteration++) {
      var changed = false;
      for (var i = 0; i < vectors.length; i++) {
        final best = _nearest(vectors[i], centers);
        if (best != assignment[i]) {
          assignment[i] = best;
          changed = true;
        }
      }
      _updateCenters(assignment, vectors, centers);
      if (!changed) break;
    }
    for (var i = 0; i < vectors.length; i++) {
      assignment[i] = _nearest(vectors[i], centers);
    }
    return assignment;
  }

  List<List<double>> _seedCenters(
    List<List<double>> vectors,
    math.Random random,
  ) {
    final centers = <List<double>>[
      List.of(vectors[random.nextInt(vectors.length)]),
    ];
    for (var c = 1; c < k; c++) {
      final distances = List<double>.generate(vectors.length, (i) {
        var best = double.infinity;
        for (final center in centers) {
          best = math.min(best, _squaredDistance(vectors[i], center));
        }
        return best;
      });
      final total = distances.fold(0.0, (a, b) => a + b);
      var target = random.nextDouble() * total;
      var picked = 0;
      for (var i = 0; i < vectors.length; i++) {
        target -= distances[i];
        if (target <= 0) {
          picked = i;
          break;
        }
      }
      centers.add(List.of(vectors[picked]));
    }
    return centers;
  }

  double _squaredDistance(List<double> a, List<double> b) {
    var sum = 0.0;
    for (var d = 0; d < a.length; d++) {
      final diff = a[d] - b[d];
      sum += diff * diff;
    }
    return sum;
  }

  int _nearest(List<double> vector, List<List<double>> centers) {
    var best = 0;
    var bestDistance = double.infinity;
    for (var c = 0; c < centers.length; c++) {
      final distance = _squaredDistance(vector, centers[c]);
      if (distance < bestDistance) {
        bestDistance = distance;
        best = c;
      }
    }
    return best;
  }

  void _updateCenters(
    List<int> assignment,
    List<List<double>> vectors,
    List<List<double>> centers,
  ) {
    for (var c = 0; c < centers.length; c++) {
      final members = <List<double>>[];
      for (var i = 0; i < vectors.length; i++) {
        if (assignment[i] == c) members.add(vectors[i]);
      }
      if (members.isEmpty) continue;
      for (var d = 0; d < centers[c].length; d++) {
        centers[c][d] =
            members.map((v) => v[d]).reduce((a, b) => a + b) / members.length;
      }
    }
  }
}
