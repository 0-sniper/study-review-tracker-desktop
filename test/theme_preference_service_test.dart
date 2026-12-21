import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_review_tracker/features/settings/services/theme_preference_service.dart';

void main() {
  const service = ThemePreferenceService();

  test('loads the stored display theme and falls back to system', () async {
    SharedPreferences.setMockInitialValues({'theme_mode': 'dark'});
    expect(await service.load(), ThemeMode.dark);

    SharedPreferences.setMockInitialValues({});
    expect(await service.load(), ThemeMode.system);
  });

  test('saves the selected display theme locally', () async {
    SharedPreferences.setMockInitialValues({});
    await service.save(ThemeMode.light);

    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('theme_mode'), 'light');
  });
}
