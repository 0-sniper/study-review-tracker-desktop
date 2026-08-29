import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/utils/time_utils.dart';

void main() {
  test('formats review elapsed time consistently', () {
    expect(formatHms(const Duration(hours: 1, minutes: 2, seconds: 3)),
        '01:02:03');
    expect(formatHms(const Duration(seconds: 9)), '00:00:09');
  });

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

  test('converts stored UTC timestamps to local editor time once', () {
    const stored = '2026-08-28T04:30:00.000Z';
    final local = parseStoredLocalTime(stored);

    expect(local.isUtc, isFalse);
    expect(local, DateTime.parse(stored).toLocal());
  });

  test('formats study summaries with an explicit Persian review unit', () {
    expect(
      formatStudySummary(totalSeconds: 786, reviewCount: 2),
      '۱۳د ۶ث · ۲ مرور',
    );
    expect(
      formatStudySummary(totalSeconds: 85200, reviewCount: 57),
      '۲۳س ۴۰د · ۵۷ مرور',
    );
  });

  test('formats durations with Persian digits and units', () {
    expect(formatDuration(45), '۴۵ث');
    expect(formatDuration(125), '۲د ۵ث');
    expect(formatDuration(120), '۲د');
    expect(formatDuration(4920), '۱س ۲۲د');
    expect(formatDuration(7200), '۲س');
  });

  test('converts Western digits to Persian-Indic digits', () {
    expect(toPersianDigits('2026-08-29'), '۲۰۲۶-۰۸-۲۹');
    expect(toPersianDigits('no digits'), 'no digits');
  });

  group('local calendar helpers', () {
    test('localMidnight strips the time of day', () {
      expect(
        localMidnight(DateTime(2026, 8, 29, 23, 59, 59)),
        DateTime(2026, 8, 29),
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
