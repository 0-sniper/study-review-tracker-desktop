import 'package:shared_preferences/shared_preferences.dart';

import './retention_workload_service.dart';

/// Stores the user's spaced-review intervals and retention target on the
/// local device.
class ReviewSchedulePreferencesService {
  const ReviewSchedulePreferencesService();

  static const defaultIntervalsDays = <int>[7, 14, 45];
  static const minimumDays = 1;
  static const maximumDays = 3650;
  static const _intervalsKey = 'review_schedule_intervals_days';

  /// The chance the learner should still recall a card when its next review
  /// comes due. 90% is FSRS's own default and the middle of the shipped
  /// presets, so an untouched install behaves exactly as before.
  static const double defaultTargetRetention = 0.90;

  /// The four presets are shortcuts beside the continuous slider in the
  /// review settings. The slider's supported range is shared with the
  /// workload preview so the readout and the saved value cannot drift.
  static const targetRetentionPresets = <double>[0.80, 0.85, 0.90, 0.95];
  static const double minimumTargetRetention =
      RetentionWorkloadService.minimumTargetRetention;
  static const double maximumTargetRetention =
      RetentionWorkloadService.maximumTargetRetention;

  static const _targetRetentionKey = 'review_schedule_target_retention';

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

  Future<double> loadTargetRetention() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final stored = preferences.getDouble(_targetRetentionKey);
      if (stored == null) return defaultTargetRetention;
      return sanitizeTargetRetention(stored);
    } catch (_) {
      return defaultTargetRetention;
    }
  }

  Future<void> saveTargetRetention(double retention) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setDouble(
      _targetRetentionKey,
      sanitizeTargetRetention(retention),
    );
  }

  /// Clamps a stored or requested value to the range the slider and the
  /// workload preview can explain. Finite in-range values are kept as-is, so
  /// a continuous target loads and saves without being snapped to a preset.
  double sanitizeTargetRetention(double value) {
    if (!value.isFinite) return defaultTargetRetention;
    return value
        .clamp(minimumTargetRetention, maximumTargetRetention)
        .toDouble();
  }
}
