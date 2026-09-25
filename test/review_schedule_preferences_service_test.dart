import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_review_tracker/services/review_schedule_preferences_service.dart';

void main() {
  const service = ReviewSchedulePreferencesService();

  test('uses the requested defaults when no schedule is stored', () async {
    SharedPreferences.setMockInitialValues({});

    expect(
      await service.loadIntervals(),
      ReviewSchedulePreferencesService.defaultIntervalsDays,
    );
  });

  test('persists custom intervals and clamps unsafe values', () async {
    SharedPreferences.setMockInitialValues({});

    await service.saveIntervals([7, 14, 45, 5000]);

    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getStringList('review_schedule_intervals_days'), [
      '7',
      '14',
      '45',
      '3650',
    ]);
  });

  group('adaptive intervals preference', () {
    test('defaults to off when nothing is stored', () async {
      SharedPreferences.setMockInitialValues({});

      expect(await service.loadAdaptiveEnabled(), isFalse);
    });

    test('persists and reloads an enabled value', () async {
      SharedPreferences.setMockInitialValues({});

      await service.saveAdaptiveEnabled(true);

      expect(await service.loadAdaptiveEnabled(), isTrue);
    });

    test('persists a disabled value after having been enabled', () async {
      SharedPreferences.setMockInitialValues({
        'review_schedule_adaptive_enabled': true,
      });
      expect(await service.loadAdaptiveEnabled(), isTrue);

      await service.saveAdaptiveEnabled(false);

      expect(await service.loadAdaptiveEnabled(), isFalse);
    });
  });
}
