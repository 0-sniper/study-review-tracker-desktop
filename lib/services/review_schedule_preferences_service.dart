import 'package:shared_preferences/shared_preferences.dart';

/// Stores the user's spaced-review intervals on the local device.
class ReviewSchedulePreferencesService {
  const ReviewSchedulePreferencesService();

  static const defaultIntervalsDays = <int>[7, 14, 45];
  static const minimumDays = 1;
  static const maximumDays = 3650;
  static const _intervalsKey = 'review_schedule_intervals_days';

  Future<List<int>> loadIntervals() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final stored = preferences.getStringList(_intervalsKey);
      if (stored == null || stored.isEmpty) return defaultIntervalsDays;
      return sanitize(stored.map(int.tryParse).whereType<int>());
    } catch (_) {
      return defaultIntervalsDays;
    }
  }

  Future<void> saveIntervals(List<int> intervalsDays) async {
    final safeIntervals = sanitize(intervalsDays);
    final preferences = await SharedPreferences.getInstance();
    await preferences.setStringList(
      _intervalsKey,
      safeIntervals.map((value) => value.toString()).toList(),
    );
  }

  List<int> sanitize(Iterable<int> values) {
    final sanitized = values
        .map((value) => value.clamp(minimumDays, maximumDays))
        .toList(growable: false);
    return sanitized.isEmpty ? defaultIntervalsDays : sanitized;
  }

  /// Whether adaptive (retention-model-based) intervals are used instead of
  /// the fixed [defaultIntervalsDays]-style list. Off by default - turning
  /// this on is an explicit choice, never a silent behavior change for
  /// someone who never asked for it.
  static const _adaptiveEnabledKey = 'review_schedule_adaptive_enabled';

  Future<bool> loadAdaptiveEnabled() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      return preferences.getBool(_adaptiveEnabledKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> saveAdaptiveEnabled(bool enabled) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_adaptiveEnabledKey, enabled);
  }
}
