import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_review_tracker/services/session_goal_preference_service.dart';

void main() {
  const service = SessionGoalPreferenceService();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('uses the 25-minute default when no goal has been chosen', () async {
    expect(await service.loadMinutes(), 25);
    expect(SessionGoalPreferenceService.defaultMinutes, 25);
  });

  test('persists the chosen session goal on the device', () async {
    await service.saveMinutes(50);

    expect(await service.loadMinutes(), 50);
  });

  test('keeps a saved goal inside the supported minute range', () async {
    await service.saveMinutes(0);
    expect(
      await service.loadMinutes(),
      SessionGoalPreferenceService.minimumMinutes,
    );

    await service.saveMinutes(9999);
    expect(
      await service.loadMinutes(),
      SessionGoalPreferenceService.maximumMinutes,
    );
  });

  test(
    'falls back to the default when the stored value is not an int',
    () async {
      // A corrupted preference must never fail the startup path that loads the
      // goal for the next session.
      SharedPreferences.setMockInitialValues({
        'session_goal_minutes': 'not-a-number',
      });

      expect(
        await service.loadMinutes(),
        SessionGoalPreferenceService.defaultMinutes,
      );
    },
  );
}
