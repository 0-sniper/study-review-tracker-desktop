import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_review_tracker/features/review/services/review_schedule_preferences_service.dart';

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

  test('defaults the retention target to the middle preset', () async {
    SharedPreferences.setMockInitialValues({});

    expect(
      await service.loadTargetRetention(),
      ReviewSchedulePreferencesService.defaultTargetRetention,
    );
    expect(ReviewSchedulePreferencesService.defaultTargetRetention, 0.90);
  });

  test('persists a continuous retention target without snapping it', () async {
    SharedPreferences.setMockInitialValues({});

    await service.saveTargetRetention(0.83);

    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getDouble('review_schedule_target_retention'), 0.83);
  });

  test('loads a stored continuous target without snapping it', () async {
    SharedPreferences.setMockInitialValues({
      'review_schedule_target_retention': 0.93,
    });

    expect(await service.loadTargetRetention(), 0.93);
  });

  test('clamps retention to the slider range and keeps the presets', () {
    expect(
      ReviewSchedulePreferencesService.targetRetentionPresets,
      [0.80, 0.85, 0.90, 0.95],
    );
    expect(service.sanitizeTargetRetention(double.nan), 0.90);
    expect(service.sanitizeTargetRetention(double.infinity), 0.90);
    expect(service.sanitizeTargetRetention(0), 0.70);
    expect(service.sanitizeTargetRetention(0.69), 0.70);
    expect(service.sanitizeTargetRetention(0.93), 0.93);
    expect(service.sanitizeTargetRetention(0.999), 0.97);
  });
}
