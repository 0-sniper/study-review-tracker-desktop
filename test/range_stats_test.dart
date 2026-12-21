import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/features/statistics/models/range_stats.dart';
import 'package:study_review_tracker/shared/models/session_digest.dart';

/// The range-scoped source every statistics widget reads from. The invariant
/// that matters most: the sum of the hourly buckets for today equals the
/// daily total for today - the two used to be computed from different
/// pipelines and could not be reconciled by eye.
void main() {
  // A fixed Wednesday 12:00 so "today" never drifts under a test.
  final now = DateTime(2026, 8, 26, 12);

  SessionDigest session({
    required int lessonId,
    required DateTime at,
    int minutes = 60,
  }) =>
      SessionDigest(
        lessonId: lessonId,
        startedAt: at,
        durationSeconds: minutes * 60,
      );

  const List<Lesson> lessons = [
    Lesson(lessonId: 1, name: 'ریاضی', createdAt: '2026-01-01T00:00:00Z'),
    Lesson(lessonId: 2, name: 'فیزیک', createdAt: '2026-01-01T00:00:00Z'),
    Lesson(lessonId: 3, name: 'شیمی', createdAt: '2026-01-01T00:00:00Z'),
  ];

  RangeStats build(
    List<SessionDigest> digests, {
    StatsRange range = StatsRange.month,
    List<Lesson>? lessonList,
  }) =>
      RangeStats.forRange(
        range: range,
        digests: digests,
        lessons: lessonList ?? lessons,
        now: now,
      );

  group('daily series', () {
    test('is gapless and ends on today', () {
      // Only one session three days back: the series still covers every day.
      final stats = build([
        session(lessonId: 1, at: DateTime(2026, 8, 23, 9)),
      ]);

      expect(stats.dailySeries.length, 28);
      expect(stats.dailySeries.first.date, DateTime(2026, 7, 30));
      expect(stats.dailySeries.last.date, DateTime(2026, 8, 26));
      expect(stats.totalSeconds, 3600);
      expect(stats.totalReviews, 1);
      expect(stats.activeDays, 1);
    });

    test('a shorter window drops older days', () {
      final digests = [
        session(lessonId: 1, at: DateTime(2026, 8, 1, 9)),
        session(lessonId: 1, at: DateTime(2026, 8, 25, 9)),
      ];
      expect(build(digests).totalSeconds, 7200);
      expect(
        build(digests, range: StatsRange.week).totalSeconds,
        3600,
        reason: 'the week window must not see Aug 1',
      );
    });

    test('all-time starts at the first session, not at a fixed offset', () {
      final stats = build(
        [session(lessonId: 1, at: DateTime(2026, 6, 10, 9))],
        range: StatsRange.all,
      );
      expect(stats.dailySeries.first.date, DateTime(2026, 6, 10));
      expect(stats.dailySeries.last.date, DateTime(2026, 8, 26));
    });
  });

  group('hourly buckets', () {
    test('sum to the daily total for today', () {
      // 08:30 for 90 minutes, plus a 20-minute evening session.
      final stats = build([
        session(lessonId: 1, at: DateTime(2026, 8, 26, 8, 30), minutes: 90),
        session(lessonId: 2, at: DateTime(2026, 8, 26, 21), minutes: 20),
      ]);

      final hourlySum = stats.hourlyToday.fold<double>(0, (a, b) => a + b);
      expect(hourlySum, closeTo(stats.totalSeconds / 60.0, 0.001));
      // The boundary session is split, not dumped on its start hour.
      expect(stats.hourlyToday[8], 30);
      expect(stats.hourlyToday[9], 60);
      expect(stats.hourlyToday[21], 20);
    });

    test('yesterday keeps its own buckets', () {
      final stats = build([
        session(lessonId: 1, at: DateTime(2026, 8, 26, 9), minutes: 60),
        session(lessonId: 1, at: DateTime(2026, 8, 25, 9), minutes: 30),
      ]);
      expect(stats.hourlyToday[9], 60);
      expect(stats.hourlyYesterday[9], 30);
    });

    test('the average divides by active days only', () {
      // Two active days, both with 60 min at 9am -> the mean stays 60.
      final stats = build([
        session(lessonId: 1, at: DateTime(2026, 8, 26, 9), minutes: 60),
        session(lessonId: 1, at: DateTime(2026, 8, 20, 9), minutes: 60),
      ]);
      expect(stats.hourlyAverage[9], 60);
    });
  });

  group('per lesson', () {
    test('is busiest first and sums to the total', () {
      final stats = build([
        session(lessonId: 1, at: DateTime(2026, 8, 26, 9), minutes: 30),
        session(lessonId: 2, at: DateTime(2026, 8, 26, 10), minutes: 90),
        session(lessonId: 3, at: DateTime(2026, 8, 25, 11), minutes: 60),
      ]);

      expect(
        stats.perLesson.map((lesson) => lesson.name),
        ['فیزیک', 'شیمی', 'ریاضی'],
      );
      final sum = stats.perLesson.fold<int>(
        0,
        (total, lesson) => total + lesson.totalSeconds,
      );
      expect(sum, stats.totalSeconds);
    });

    test('drops lessons with no time in the window', () {
      final stats = build(
        [session(lessonId: 1, at: DateTime(2026, 8, 26, 9))],
        range: StatsRange.week,
      );
      expect(stats.perLesson.length, 1);
      expect(stats.perLesson.first.name, 'ریاضی');
    });

    test('ignores digests whose lesson no longer exists', () {
      final stats = build(
        [session(lessonId: 99, at: DateTime(2026, 8, 26, 9))],
      );
      expect(stats.perLesson, isEmpty);
      // The session still counts toward the window totals.
      expect(stats.totalSeconds, 3600);
    });
  });

  group('streaks', () {
    test('longest run ignores gaps, current run ends at today', () {
      // Active on 24, 25, 26 (today) and a separate run on 10, 11.
      final stats = build([
        session(lessonId: 1, at: DateTime(2026, 8, 24, 9)),
        session(lessonId: 1, at: DateTime(2026, 8, 25, 9)),
        session(lessonId: 1, at: DateTime(2026, 8, 26, 9)),
        session(lessonId: 1, at: DateTime(2026, 8, 10, 9)),
        session(lessonId: 1, at: DateTime(2026, 8, 11, 9)),
      ]);
      expect(stats.longestStreak, 3);
      expect(stats.currentStreak, 3);
    });

    test('an untouched today does not read as a broken streak', () {
      // Yesterday and the day before are active; today is still empty.
      final stats = build([
        session(lessonId: 1, at: DateTime(2026, 8, 25, 9)),
        session(lessonId: 1, at: DateTime(2026, 8, 24, 9)),
      ]);
      expect(stats.currentStreak, 2);
    });
  });

  group('period comparison', () {
    test('this week compares against the week before it', () {
      // Iranian week starts Saturday. 2026-08-26 is a Wednesday, so the week
      // so far runs Sat 2026-08-22 .. Wed 2026-08-26 (5 days), and the
      // window before it is Aug 17..21.
      final stats = build([
        session(lessonId: 1, at: DateTime(2026, 8, 26, 9), minutes: 30),
        session(lessonId: 1, at: DateTime(2026, 8, 20, 9), minutes: 15),
      ]);
      final week = stats.thisWeek;
      expect(week.label, 'این هفته');
      expect(week.currentSeconds, 1800);
      expect(week.previousSeconds, 900);
      expect(week.timeDeltaPercent, 100);
    });

    test('this month compares against the month before it', () {
      // now is Aug 26 = 4 Shahrivar: the month is Aug 23-26, the previous
      // 4-day stretch Aug 19-22. Sessions sit in each on purpose.
      final stats = RangeStats.forRange(
        range: StatsRange.month,
        digests: [
          session(lessonId: 1, at: DateTime(2026, 8, 24, 9), minutes: 40),
          session(lessonId: 1, at: DateTime(2026, 8, 20, 9), minutes: 20),
        ],
        lessons: lessons,
        now: DateTime(2026, 8, 26, 12),
      );
      expect(stats.thisMonth.label, 'این ماه');
      expect(stats.thisMonth.currentSeconds, 2400);
      expect(stats.thisMonth.previousSeconds, 1200);
      expect(stats.thisMonth.timeDeltaPercent, 100);
    });

    test('this month starts on the Jalali 1st, not the Gregorian 1st', () {
      // Oct 4, 2026 is 12 Mehr 1405: 1 Mehr is Sep 23, so 12 days elapsed.
      // A Sep 30 session (8 Mehr) belongs to this month; starting at the
      // Gregorian Oct 1 would drop it and report 4 days.
      final stats = RangeStats.forRange(
        range: StatsRange.month,
        digests: [session(lessonId: 1, at: DateTime(2026, 9, 30, 9))],
        lessons: lessons,
        now: DateTime(2026, 10, 4, 12),
      );
      expect(stats.thisMonth.dailyMinutes.length, 12);
      expect(stats.thisMonth.dailyMinutes[7], 60.0);
      expect(stats.thisMonth.currentSeconds, 3600);
    });

    test('an empty previous period has no delta rather than infinity', () {
      final stats = build([
        session(lessonId: 1, at: DateTime(2026, 8, 26, 9)),
      ]);
      expect(stats.thisMonth.timeDeltaPercent, isNull);
      expect(stats.thisMonth.reviewDeltaPercent, isNull);
    });
  });

  group('per-lesson drill-down', () {
    test('daily minutes and the peak hour come from the same pass', () {
      // Two lessons, several days, two different peak hours.
      final stats = build([
        session(lessonId: 1, at: DateTime(2026, 8, 26, 9), minutes: 60),
        session(lessonId: 1, at: DateTime(2026, 8, 26, 14), minutes: 30),
        session(lessonId: 1, at: DateTime(2026, 8, 25, 9), minutes: 20),
        session(lessonId: 2, at: DateTime(2026, 8, 26, 21), minutes: 45),
      ]);

      final maths = stats.dailyMinutesFor(1);
      // Aligned to the daily series, one slot per day, ending today.
      expect(maths.length, stats.dailySeries.length);
      expect(maths.last, 90); // 60 + 30 minutes today
      expect(maths[maths.length - 2], 20); // yesterday

      expect(stats.lessonPeakHour[1], 9);
      expect(stats.lessonPeakHour[2], 21);

      // The per-lesson series must reconcile with the lesson total.
      final sum = maths.fold<double>(0, (a, b) => a + b);
      expect(sum, closeTo(stats.perLesson.first.totalSeconds / 60.0, 0.01));
    });

    test('a lesson with no data has no series and no peak hour', () {
      final stats = build([
        session(lessonId: 1, at: DateTime(2026, 8, 26, 9)),
      ]);
      expect(stats.dailyMinutesFor(2), isEmpty);
      expect(stats.lessonPeakHour.containsKey(2), isFalse);
    });
  });

  group('empty input', () {
    test('produces a zeroed, gapless series', () {
      final stats = build([]);
      expect(stats.dailySeries.length, 28);
      expect(stats.totalSeconds, 0);
      expect(stats.activeDays, 0);
      expect(stats.perLesson, isEmpty);
      expect(stats.peakHour, isNull);
      expect(stats.currentStreak, 0);
      expect(stats.longestStreak, 0);
      expect(stats.hourlyToday.every((hours) => hours == 0), isTrue);
      expect(stats.headline, contains('هنوز جلسه‌ای'));
    });
  });

  group('StatsRange', () {
    test('parses a stored name and falls back on garbage', () {
      expect(StatsRange.fromName('week'), StatsRange.week);
      expect(StatsRange.fromName('nonsense'), StatsRange.defaultRange);
      expect(StatsRange.fromName(null), StatsRange.defaultRange);
    });
  });

  group('archived lessons', () {
    test('keep their row, so the rows add up to the window total', () {
      // Archiving keeps the history: the digest is in the window total, so it
      // must also have a row. Dropping the name used to leave the table
      // summing to less than the number printed above it.
      final stats = build(
        [session(lessonId: 4, at: DateTime(2026, 8, 25, 9))],
        lessonList: [
          ...lessons,
          const Lesson(
            lessonId: 4,
            name: 'بایگانی‌شده',
            createdAt: '2026-01-01T00:00:00Z',
            isArchived: true,
          ),
        ],
      );

      expect(stats.perLesson.single.lessonId, 4);
      expect(
        stats.perLesson.fold<int>(0, (sum, row) => sum + row.totalSeconds),
        stats.totalSeconds,
      );
    });
  });
}
