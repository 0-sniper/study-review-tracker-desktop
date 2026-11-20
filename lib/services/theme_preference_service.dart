import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keeps the selected display theme on the current device.
class ThemePreferenceService {
  const ThemePreferenceService();

  static const _themeModeKey = 'theme_mode';

  Future<ThemeMode> load() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      return switch (preferences.getString(_themeModeKey)) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
    } catch (_) {
      return ThemeMode.system;
    }
  }

  Future<void> save(ThemeMode themeMode) async {
    final value = switch (themeMode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_themeModeKey, value);
  }
}
