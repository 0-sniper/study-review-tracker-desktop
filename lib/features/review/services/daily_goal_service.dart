import 'package:shared_preferences/shared_preferences.dart';

/// Stores the user's daily study target only on the local device.
class DailyGoalService {
  const DailyGoalService();

  static const defaultMinutes = 60;
  static const minimumMinutes = 15;
  static const maximumMinutes = 480;
  static const _dailyGoalKey = 'daily_study_goal_minutes';

  Future<int> loadMinutes() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final savedValue = preferences.getInt(_dailyGoalKey) ?? defaultMinutes;
      return savedValue.clamp(minimumMinutes, maximumMinutes);
    } catch (_) {
      return defaultMinutes;
    }
  }

  Future<void> saveMinutes(int minutes) async {
    final safeMinutes = minutes.clamp(minimumMinutes, maximumMinutes);
    final preferences = await SharedPreferences.getInstance();
    await preferences.setInt(_dailyGoalKey, safeMinutes);
  }
}
