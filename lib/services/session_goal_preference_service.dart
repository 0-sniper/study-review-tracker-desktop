import 'package:shared_preferences/shared_preferences.dart';

/// Stores the target duration the user picked for study sessions, locally.
///
/// This is a preference, not session data: the value survives restarts and is
/// reused by the next session, while the recorded row still contains the real
/// active time the user studied. A goal of 25 minutes is the default because
/// it is the common single-focus block; the picker offers 15/25/50 and a
/// custom minute value.
class SessionGoalPreferenceService {
  const SessionGoalPreferenceService();

  static const defaultMinutes = 25;
  static const minimumMinutes = 1;
  static const maximumMinutes = 600;
  static const _sessionGoalKey = 'session_goal_minutes';

  Future<int> loadMinutes() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final savedValue = preferences.getInt(_sessionGoalKey) ?? defaultMinutes;
      return savedValue.clamp(minimumMinutes, maximumMinutes);
    } catch (_) {
      return defaultMinutes;
    }
  }

  Future<void> saveMinutes(int minutes) async {
    final safeMinutes = minutes.clamp(minimumMinutes, maximumMinutes);
    final preferences = await SharedPreferences.getInstance();
    await preferences.setInt(_sessionGoalKey, safeMinutes);
  }
}
