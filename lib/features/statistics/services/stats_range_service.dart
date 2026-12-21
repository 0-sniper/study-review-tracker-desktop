import 'package:shared_preferences/shared_preferences.dart';

import '../models/range_stats.dart';

/// Stores which statistics window the dashboard was last showing.
///
/// Local device only, like every other preference in the app. A crash or a
/// failed read falls back to the default window rather than blocking startup.
class StatsRangeService {
  const StatsRangeService();

  static const _key = 'stats_window';

  Future<StatsRange> load() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      return StatsRange.fromName(preferences.getString(_key));
    } catch (_) {
      return StatsRange.defaultRange;
    }
  }

  Future<void> save(StatsRange range) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_key, range.name);
  }
}
