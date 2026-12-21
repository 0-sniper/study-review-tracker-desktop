import 'dart:math' as math;

import '../../../shared/models/lesson.dart';
import '../../../shared/models/session_digest.dart';
import '../../../shared/models/statistics.dart';
import '../../../core/formatting/fa_format.dart';
import '../../../core/formatting/jalali.dart';
import '../../../shared/utils/time_utils.dart';

/// Which window the statistics dashboard is showing.
enum StatsRange {
  week(7, '۷ روز اخیر', '۷ روز'),
  month(28, '۲۸ روز اخیر', '۲۸ روز'),
  quarter(90, '۹۰ روز اخیر', '۹۰ روز'),
  all(null, 'کل دوره', 'کل');

  const StatsRange(this.days, this.label, this.shortLabel);

  /// Calendar days back from today, or null for "everything".
  final int? days;

  /// Persian label for prose: a sentence about this window reads «۲۸ روز
  /// اخیر» rather than a bare «۲۸ روز».
  final String label;

  /// The selector chip's label. The full form does not fit four chips plus
  /// the facts in one sticky row, and «۷ روز» in a chip is unambiguous
  /// because the chip *is* the window control.
  final String shortLabel;

  /// Default window: four weeks reads as "the recent past" and keeps the
  /// weekly comparison meaningful.
  static const StatsRange defaultRange = StatsRange.month;

  static StatsRange fromName(String? name) {
    return StatsRange.values.firstWhere(
      (range) => range.name == name,
      orElse: () => defaultRange,
    );
  }
}

/// One lesson inside the selected window.
class LessonRangeStats {
  const LessonRangeStats({
    required this.lessonId,
    required this.name,
    required this.totalSeconds,
    required this.reviewCount,
    required this.lastReviewed,
  });

  final int lessonId;
  final String name;
  final int totalSeconds;
  final int reviewCount;
  final DateTime? lastReviewed;

  int get averageSeconds =>
      reviewCount == 0 ? 0 : (totalSeconds / reviewCount).round();
}

/// A period and the one before it, with the change between them.
class PeriodComparison {
  const PeriodComparison({
    required this.label,
    required this.currentSeconds,
    required this.previousSeconds,
    required this.currentReviews,
    required this.previousReviews,
    required this.dailyMinutes,
  });

  final String label;
  final int currentSeconds;
  final int previousSeconds;
  final int currentReviews;
  final int previousReviews;

  /// Oldest-first minutes per day inside the current period - the mini bars
  /// a period card draws.
  final List<double> dailyMinutes;

  /// How many calendar days this period has actually covered so far, e.g.
  /// «۵ روز از ۷». A month-to-date total beside a 28-day window total looks
  /// like a contradiction without it.
  String get windowLabel =>
      dailyMinutes.isEmpty ? '—' : '${faNum(dailyMinutes.length)} روز';

  /// Percent change in time, or null when the previous period was empty (a
  /// percent change from zero is not a number worth showing).
  int? get timeDeltaPercent {
    if (previousSeconds <= 0) return null;
    return ((currentSeconds - previousSeconds) / previousSeconds * 100).round();
  }

  int? get reviewDeltaPercent {
    if (previousReviews <= 0) return null;
    return ((currentReviews - previousReviews) / previousReviews * 100).round();
  }

  /// One line naming the baseline and both changes, or null when neither
  /// side can be expressed - a change from zero is not a number, and the
  /// caller must then say nothing rather than print an infinity.
  ///
  /// [against] is the caller's own name for the baseline: the week and month
  /// charts compare calendar periods and say «دورهٔ قبل», while the weekly
  /// report names the week it is talking about.
  String? deltaSummary({String against = 'دورهٔ قبل'}) {
    final time = timeDeltaPercent;
    final reviews = reviewDeltaPercent;
    if (time == null && reviews == null) return null;
    return faInlineJoin([
      'نسبت به $against',
      if (time != null) 'زمان ${faChangePercent(time)}',
      if (reviews != null) 'مرور ${faChangePercent(reviews)}',
    ]);
  }
}

/// Everything the statistics dashboard shows, for ONE window.
///
/// The old page handed each widget a differently-scoped list - the fan got a
/// trailing 7-day slice, the heatmap 28 days, the tiles "this month", the
/// table an all-time aggregate - which is why its numbers could not be
/// compared with one another. This is the single range-scoped source they
/// all read from instead.
///
/// Built in memory from [SessionDigest]s, so switching ranges costs no query.
class RangeStats {
  RangeStats._({
    required this.range,
    required this.dailySeries,
    required this.perLesson,
    required this.lessonDailyMinutes,
    required this.lessonPeakHour,
    required this.hourlyToday,
    required this.hourlyYesterday,
    required this.hourlyAverage,
    required this.thisWeek,
    required this.thisMonth,
    required this.totalSeconds,
    required this.totalReviews,
    required this.activeDays,
    required this.longestStreak,
    required this.currentStreak,
    required this.peakHour,
    required this.averageSessionSeconds,
  });

  /// Digests older than the window, kept so the streak and the "all time"
  /// context stay honest. A window only scopes what it names.
  factory RangeStats.forRange({
    required StatsRange range,
    required List<SessionDigest> digests,
    required List<Lesson> lessons,
    DateTime? now,
  }) {
    final reference = now ?? DateTime.now();
    final today = localMidnight(reference);
    final start =
        range.days == null ? null : addLocalDays(today, -(range.days! - 1));

    // Daily series over the window (or the whole history when unlimited).
    final byDay = <DateTime, _DayBucket>{};
    for (final digest in digests) {
      final day = localMidnight(digest.startedAt);
      if (start != null && day.isBefore(start)) continue;
      if (day.isAfter(today)) continue;
      byDay.putIfAbsent(day, _DayBucket.new).add(digest);
    }

    final firstDay = start ?? (byDay.keys.isEmpty ? today : _earliest(byDay));
    final dayCount =
        start != null ? range.days! : today.difference(firstDay).inDays + 1;
    final dailySeries = <DailyActivity>[];
    for (var i = 0; i < dayCount; i++) {
      final day = addLocalDays(firstDay, i);
      if (day.isAfter(today)) break;
      final bucket = byDay[day];
      dailySeries.add(
        DailyActivity(
          date: day,
          reviewCount: bucket?.count ?? 0,
          totalSeconds: bucket?.seconds ?? 0,
        ),
      );
    }

    // Per lesson inside the window, lessons with no time dropped: a radar
    // spoke for a lesson that has never been studied says nothing.
    final nameById = <int, String>{
      for (final lesson in lessons)
        if (lesson.lessonId != null) lesson.lessonId!: lesson.name,
    };
    final inWindow = start == null
        ? digests
        : digests
            .where(
              (digest) => !localMidnight(digest.startedAt).isBefore(start),
            )
            .toList();
    final perLessonBucket = <int, _LessonBucket>{};
    for (final digest in inWindow) {
      final name = nameById[digest.lessonId];
      if (name == null) continue; // archived/soft-deleted since the digest
      final bucket = perLessonBucket.putIfAbsent(
        digest.lessonId,
        () => _LessonBucket(name),
      );
      bucket.add(digest);
    }
    // Per lesson, per day: the detail sheet's own sparkline, and its
    // busiest hour. Collected in the same pass so the drill-down costs no
    // second walk over the digests.
    final lessonDaily = <int, List<double>>{
      for (final entry in perLessonBucket.entries)
        entry.key: List<double>.filled(dailySeries.length, 0),
    };
    final lessonHours = <int, Map<int, int>>{};
    for (final digest in inWindow) {
      if (!lessonDaily.containsKey(digest.lessonId)) continue;
      final index = localMidnight(digest.startedAt).difference(firstDay).inDays;
      if (index >= 0 && index < dailySeries.length) {
        lessonDaily[digest.lessonId]![index] += digest.durationSeconds / 60.0;
      }
      final hours = lessonHours.putIfAbsent(digest.lessonId, () => {});
      hours.update(digest.startedAt.hour, (n) => n + 1, ifAbsent: () => 1);
    }
    final perLesson = [
      for (final entry in perLessonBucket.entries)
        LessonRangeStats(
          lessonId: entry.key,
          name: entry.value.name,
          totalSeconds: entry.value.seconds,
          reviewCount: entry.value.count,
          lastReviewed: entry.value.lastReviewed,
        ),
    ]..sort((a, b) => b.totalSeconds.compareTo(a.totalSeconds));

    // Hourly pages: today, yesterday, and the mean over active days.
    final activeDays = <DateTime>{};
    for (final digest in digests) {
      final day = localMidnight(digest.startedAt);
      if (start != null && day.isBefore(start)) continue;
      if (day.isAfter(today)) continue;
      activeDays.add(day);
    }
    final meanHours = List<double>.filled(24, 0);
    for (final day in activeDays) {
      final hours = _hoursForDay(digests, day);
      for (var h = 0; h < 24; h++) {
        meanHours[h] += hours[h];
      }
    }
    for (var h = 0; h < 24; h++) {
      meanHours[h] /= math.max(1, activeDays.length);
    }

    var totalSeconds = 0;
    var totalReviews = 0;
    for (final day in dailySeries) {
      totalSeconds += day.totalSeconds;
      totalReviews += day.reviewCount;
    }

    return RangeStats._(
      range: range,
      dailySeries: dailySeries,
      perLesson: perLesson,
      lessonDailyMinutes: lessonDaily,
      lessonPeakHour: {
        for (final entry in lessonHours.entries)
          entry.key: entry.value.entries
              .reduce(
                (a, b) => a.value >= b.value ? a : b,
              )
              .key,
      },
      hourlyToday: _hoursForDay(digests, today),
      hourlyYesterday: _hoursForDay(digests, addLocalDays(today, -1)),
      hourlyAverage: meanHours,
      thisWeek: _period(digests, today, week: true),
      thisMonth: _period(digests, today, week: false),
      totalSeconds: totalSeconds,
      totalReviews: totalReviews,
      activeDays: activeDays.length,
      longestStreak: _longestStreak(dailySeries),
      currentStreak: _currentStreak(dailySeries, today),
      peakHour: _peakHour(inWindow),
      averageSessionSeconds:
          totalReviews == 0 ? 0 : (totalSeconds / totalReviews).toDouble(),
    );
  }

  final StatsRange range;

  /// Oldest-first, one entry per calendar day in the window, with no gaps:
  /// the heatmap and every sparkline walk this list.
  final List<DailyActivity> dailySeries;

  /// Busiest first; lessons with no time inside the window are omitted.
  final List<LessonRangeStats> perLesson;

  /// Minutes per day for one lesson, aligned to [dailySeries]. Feeds the
  /// detail sheet's own sparkline so a drill-down never re-reads the table.
  final Map<int, List<double>> lessonDailyMinutes;

  /// Busiest local hour per lesson, or absent when unknown.
  final Map<int, int> lessonPeakHour;

  final List<double> hourlyToday;
  final List<double> hourlyYesterday;
  final List<double> hourlyAverage;
  final PeriodComparison thisWeek;
  final PeriodComparison thisMonth;

  /// The three hourly pages in the order the chart shows them.
  List<List<double>> get hourlyPages =>
      [hourlyToday, hourlyYesterday, hourlyAverage];

  final int totalSeconds;
  final int totalReviews;
  final int activeDays;
  final int longestStreak;
  final int currentStreak;
  final int? peakHour;
  final double averageSessionSeconds;

  int get averageDailySeconds =>
      activeDays == 0 ? 0 : (totalSeconds / activeDays).round();

  /// The daily series for one lesson, in this window.
  List<double> dailyMinutesFor(int lessonId) =>
      lessonDailyMinutes[lessonId] ?? const [];

  /// One-line summary of the window, in the app's own voice.
  String get headline {
    if (activeDays == 0) return 'در این بازه هنوز جلسه‌ای ثبت نشده است';
    return '${range.label}: ${faNum(activeDays)} روز فعال، '
        '${faNum(totalReviews)} مرور';
  }

  static DateTime _earliest(Map<DateTime, _DayBucket> byDay) {
    var earliest = DateTime(2100);
    for (final day in byDay.keys) {
      if (day.isBefore(earliest)) earliest = day;
    }
    return earliest;
  }

  static List<double> _hoursForDay(
    List<SessionDigest> digests,
    DateTime day,
  ) {
    final start = localMidnight(day);
    final end = addLocalDays(start, 1);
    final hours = List<double>.filled(24, 0);
    for (final digest in digests) {
      if (digest.startedAt.isBefore(start) || !digest.startedAt.isBefore(end)) {
        continue;
      }
      _spread(hours, digest.startedAt, digest.durationSeconds);
    }
    return hours;
  }

  /// A session crossing an hour boundary fills each hour it covers
  /// proportionally instead of dumping its whole length on the start hour.
  static void _spread(
    List<double> hours,
    DateTime startedAt,
    int durationSeconds,
  ) {
    if (durationSeconds <= 0) return;
    var cursor = startedAt;
    var remaining = durationSeconds;
    while (remaining > 0) {
      final hourEnd = DateTime(
        cursor.year,
        cursor.month,
        cursor.day,
        cursor.hour + 1,
      );
      final chunk = cursor.add(Duration(seconds: remaining)).isBefore(hourEnd)
          ? remaining
          : hourEnd.difference(cursor).inSeconds;
      if (chunk <= 0) break; // a zero-length hour guard (DST shift)
      hours[cursor.hour] += chunk / 60.0;
      remaining -= chunk;
      cursor = hourEnd;
    }
  }

  /// The period running from its start up to today, against the equally long
  /// window immediately before it.
  ///
  /// The week starts Saturday (see [startOfIranianWeek]); the month starts on
  /// the Jalali 1st. Both end at today - a month-to-date total, not a full
  /// month compared against a full month. The Gregorian 1st is the wrong
  /// anchor in this app: on Oct 4 (12 Mehr) it would report 4 days and drop
  /// the Sep 23-30 sessions that belong to Mehr.
  static PeriodComparison _period(
    List<SessionDigest> digests,
    DateTime today, {
    required bool week,
  }) {
    final currentStart = week
        ? startOfIranianWeek(today)
        : Jalali.fromDateTime(today).firstOfMonth.toDateTime();
    // Inclusive day count of the period so far, at least 1.
    final length = math.max(
      1,
      today.difference(currentStart).inDays + 1,
    );
    final previousStart = addLocalDays(currentStart, -length);

    var currentSeconds = 0;
    var currentReviews = 0;
    var previousSeconds = 0;
    var previousReviews = 0;
    final dailyMinutes = List<double>.filled(length, 0);
    for (final digest in digests) {
      final day = localMidnight(digest.startedAt);
      if (!day.isBefore(currentStart) && !day.isAfter(today)) {
        currentSeconds += digest.durationSeconds;
        currentReviews++;
        final index = day.difference(currentStart).inDays;
        if (index >= 0 && index < dailyMinutes.length) {
          dailyMinutes[index] += digest.durationSeconds / 60.0;
        }
      } else if (!day.isBefore(previousStart) && day.isBefore(currentStart)) {
        previousSeconds += digest.durationSeconds;
        previousReviews++;
      }
    }

    return PeriodComparison(
      label: week ? 'این هفته' : 'این ماه',
      currentSeconds: currentSeconds,
      previousSeconds: previousSeconds,
      currentReviews: currentReviews,
      previousReviews: previousReviews,
      dailyMinutes: dailyMinutes,
    );
  }

  static int _longestStreak(List<DailyActivity> series) {
    var best = 0;
    var run = 0;
    for (final day in series) {
      if (day.totalSeconds > 0) {
        run++;
        if (run > best) best = run;
      } else {
        run = 0;
      }
    }
    return best;
  }

  /// Consecutive active days ending today (or yesterday - a day still in
  /// progress should not read as a broken streak at 8am).
  static int _currentStreak(List<DailyActivity> series, DateTime today) {
    var index = series.length - 1;
    if (index >= 0 &&
        series[index].totalSeconds == 0 &&
        series[index].date.isAtSameMomentAs(today)) {
      index--;
    }
    var streak = 0;
    for (var i = index; i >= 0; i--) {
      if (series[i].totalSeconds == 0) break;
      streak++;
    }
    return streak;
  }

  static int? _peakHour(List<SessionDigest> digests) {
    if (digests.isEmpty) return null;
    final counts = <int, int>{};
    for (final digest in digests) {
      counts.update(digest.startedAt.hour, (n) => n + 1, ifAbsent: () => 1);
    }
    if (counts.isEmpty) return null;
    return counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  }
}

class _DayBucket {
  int count = 0;
  int seconds = 0;

  void add(SessionDigest digest) {
    count++;
    seconds += digest.durationSeconds;
  }
}

class _LessonBucket {
  _LessonBucket(this.name);

  final String name;
  int count = 0;
  int seconds = 0;
  DateTime? lastReviewed;

  void add(SessionDigest digest) {
    count++;
    seconds += digest.durationSeconds;
    if (lastReviewed == null || digest.startedAt.isAfter(lastReviewed!)) {
      lastReviewed = digest.startedAt;
    }
  }
}
