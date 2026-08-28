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
      '13m 6s · 2 مرور',
    );
    expect(
      formatStudySummary(totalSeconds: 85200, reviewCount: 57),
      '23h 40m · 57 مرور',
    );
  });
}
