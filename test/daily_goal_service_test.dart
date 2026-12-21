import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_review_tracker/features/review/services/daily_goal_service.dart';

void main() {
  const service = DailyGoalService();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('uses the local default when the user has not chosen a goal', () async {
    expect(await service.loadMinutes(), DailyGoalService.defaultMinutes);
  });

  test('persists the selected daily goal on the device', () async {
    await service.saveMinutes(90);

    expect(await service.loadMinutes(), 90);
  });

  test('keeps saved goals within the supported range', () async {
    await service.saveMinutes(5);
    expect(await service.loadMinutes(), DailyGoalService.minimumMinutes);

    await service.saveMinutes(1000);
    expect(await service.loadMinutes(), DailyGoalService.maximumMinutes);
  });
}
