import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/utils/time_utils.dart';

// Formatting (formatHms, formatDuration, formatStudySummary, toPersianDigits)
// moved to lib/core/formatting/fa_format.dart - see fa_format_test.dart.
// This file covers only the calendar arithmetic that remains here.

void main() {
  test('reconciles a stale active duration with the wall-clock range', () {
    expect(
      reconcileActiveDuration(
        activeDuration: const Duration(hours: 1),
        wallClockDuration: const Duration(minutes: 3),
      ),
      const Duration(minutes: 3),
    );
    expect(
      reconcileActiveDuration(
        activeDuration: const Duration(minutes: 20),
        wallClockDuration: const Duration(minutes: 20),
      ),
      const Duration(minutes: 20),
    );
  });

  test('reconciles a negative active duration to zero', () {
    expect(
      reconcileActiveDuration(
        activeDuration: const Duration(seconds: -5),
        wallClockDuration: const Duration(minutes: 1),
      ),
      const Duration(minutes: 1),
    );
  });

  test('converts stored UTC timestamps to local editor time once', () {
    const stored = '2026-08-28T04:30:00.000Z';
    final local = parseStoredLocalTime(stored);

    expect(local.isUtc, isFalse);
    expect(local, DateTime.parse(stored).toLocal());
  });

  group('local calendar helpers', () {
    test('localMidnight strips the time of day', () {
      expect(
        localMidnight(DateTime(2026, 8, 29, 23, 59, 59)),
        DateTime(2026, 8, 29),
      );
    });

    test('calendarDaysBetween counts date boundaries, not 24-hour spans', () {
      expect(
        calendarDaysBetween(DateTime(2026, 8, 26), DateTime(2026, 8, 29)),
        3,
      );
      expect(
        calendarDaysBetween(
          DateTime(2026, 8, 31, 23, 59),
          DateTime(2026, 9, 1),
        ),
        1,
      );
      expect(
        calendarDaysBetween(DateTime(2026, 9, 1), DateTime(2026, 8, 29)),
        -3,
      );
    });

    test('addLocalDays crosses month and year boundaries', () {
      expect(addLocalDays(DateTime(2026, 8, 31), 1), DateTime(2026, 9, 1));
      expect(addLocalDays(DateTime(2026, 1, 1), -1), DateTime(2025, 12, 31));
      expect(addLocalDays(DateTime(2026, 3, 1), -1), DateTime(2026, 2, 28));
    });

    test('startOfIranianWeek anchors the week to Saturday', () {
      // 2026-08-29 is a Saturday, so it is its own week start.
      final saturday = DateTime(2026, 8, 29);
      expect(saturday.weekday, DateTime.saturday);
      expect(startOfIranianWeek(saturday), saturday);

      // Every following day up to Friday maps back to that same Saturday.
      for (var offset = 0; offset < 7; offset++) {
        expect(
          startOfIranianWeek(addLocalDays(saturday, offset)),
          saturday,
          reason: 'offset $offset should stay in the week starting $saturday',
        );
      }

      // The next Saturday starts a new week.
      expect(
        startOfIranianWeek(addLocalDays(saturday, 7)),
        addLocalDays(saturday, 7),
      );
    });
  });
}
