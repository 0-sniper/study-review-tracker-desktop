import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/formatting/jalali.dart';

// Anchor dates verified against a Python port of the same breaks-table
// algorithm before this file was written (see the audit rebuild notes),
// including a full day-by-day round trip over Gregorian 1960-2060 with zero
// mismatches. These are the same handful of anchors re-checked here so a
// regression in the Dart port is caught without needing to re-run that
// external verification.
void main() {
  group('Jalali.fromDateTime', () {
    final cases = <DateTime, (int, int, int)>{
      DateTime(2026, 9, 15): (1405, 6, 24),
      DateTime(2026, 3, 21): (1405, 1, 1),
      DateTime(2023, 3, 21): (1402, 1, 1),
      DateTime(2024, 3, 20): (1403, 1, 1), // a Gregorian leap year
      DateTime(2000, 1, 1): (1378, 10, 11),
      DateTime(1999, 1, 1): (1377, 10, 11),
      DateTime(2026, 9, 7): (1405, 6, 16),
      DateTime(2026, 1, 1): (1404, 10, 11),
      DateTime(2025, 3, 20): (1403, 12, 30), // last day of a Jalali leap year
    };

    for (final entry in cases.entries) {
      final (year, month, day) = entry.value;
      test(
          '${entry.key.toIso8601String().split('T').first} -> '
          '$year/$month/$day', () {
        final jalali = Jalali.fromDateTime(entry.key);
        expect(jalali.year, year);
        expect(jalali.month, month);
        expect(jalali.day, day);
      });
    }
  });

  test('toDateTime round-trips through fromDateTime', () {
    // Spans a Jalali leap year (1403) and a common year (1405) on both sides
    // of Nowruz, where an off-by-one in the breaks table would first show up.
    final dates = [
      DateTime(2024, 3, 20),
      DateTime(2024, 3, 21),
      DateTime(2025, 3, 20),
      DateTime(2025, 3, 21),
      DateTime(2026, 9, 15),
    ];
    for (final date in dates) {
      final jalali = Jalali.fromDateTime(date);
      final roundTripped = jalali.toDateTime();
      expect(
        roundTripped,
        DateTime(date.year, date.month, date.day),
        reason: '$date -> $jalali -> $roundTripped',
      );
    }
  });

  test('isLeapYear matches the known Jalali leap years around 1400-1410', () {
    // 1403 and 1408 are Jalali leap years in this range; every other year in
    // it is not.
    const leapYears = {1403, 1408};
    for (var year = 1400; year <= 1410; year++) {
      expect(
        Jalali(year, 1, 1).isLeapYear,
        leapYears.contains(year),
        reason: 'year $year',
      );
    }
  });

  test('monthLength is 31/30/29-or-30 across the year', () {
    const leapYear = 1403;
    const commonYear = 1404;
    for (var month = 1; month <= 6; month++) {
      expect(
        Jalali(commonYear, month, 1).monthLength,
        31,
        reason: 'month $month',
      );
    }
    for (var month = 7; month <= 11; month++) {
      expect(
        Jalali(commonYear, month, 1).monthLength,
        30,
        reason: 'month $month',
      );
    }
    expect(const Jalali(leapYear, 12, 1).monthLength, 30);
    expect(const Jalali(commonYear, 12, 1).monthLength, 29);
  });

  test('weekDay puts Saturday first, matching startOfIranianWeek', () {
    // 2026-08-29 is a Gregorian Saturday (see time_utils_test.dart).
    final saturday = Jalali.fromDateTime(DateTime(2026, 8, 29));
    expect(saturday.weekDay, 1);
    final sunday = Jalali.fromDateTime(DateTime(2026, 8, 30));
    expect(sunday.weekDay, 2);
    final friday = Jalali.fromDateTime(DateTime(2026, 9, 4));
    expect(friday.weekDay, 7);
  });

  group('addMonths', () {
    test('advances within a year', () {
      expect(
        const Jalali(1404, 3, 15).addMonths(2),
        const Jalali(1404, 5, 15),
      );
    });

    test('rolls over into the next year', () {
      expect(
        const Jalali(1404, 11, 10).addMonths(3),
        const Jalali(1405, 2, 10),
      );
    });

    test('rolls back into the previous year', () {
      expect(
        const Jalali(1404, 2, 10).addMonths(-3),
        const Jalali(1403, 11, 10),
      );
    });

    test('clamps the day when the target month is shorter', () {
      // Farvardin (month 1) has 31 days; Aban (month 8) has 30.
      expect(
        const Jalali(1404, 1, 31).addMonths(7),
        const Jalali(1404, 8, 30),
      );
    });
  });

  test('compareTo orders chronologically', () {
    const earlier = Jalali(1404, 6, 24);
    const later = Jalali(1405, 1, 1);
    expect(earlier.compareTo(later), lessThan(0));
    expect(later.compareTo(earlier), greaterThan(0));
    expect(earlier.compareTo(const Jalali(1404, 6, 24)), 0);
  });
}
