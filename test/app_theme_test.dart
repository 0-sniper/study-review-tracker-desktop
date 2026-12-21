import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/theme/app_theme.dart';

/// The theme builder runs for both brightnesses without throwing, exposes
/// the surfaces the app actually uses (drawer, pickers, focus), and keeps
/// Persian labels legible on both.
void main() {
  test('light and dark themes carry their brightness and key surfaces', () {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      final theme = buildAppTheme(brightness: brightness);

      expect(theme.colorScheme.brightness, brightness);
      expect(theme.drawerTheme.backgroundColor, isNotNull);
      expect(theme.datePickerTheme.backgroundColor, isNotNull);
      expect(theme.timePickerTheme.backgroundColor, isNotNull);
      expect(theme.focusColor, isNotNull);
      expect(theme.textTheme.bodyMedium?.fontFamily, 'Vazirmatn');
    }
  });

  testWidgets('a material app builds under the app theme', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(brightness: Brightness.light),
        darkTheme: buildAppTheme(brightness: Brightness.dark),
        home: Scaffold(
          appBar: AppBar(title: const Text('مرور')),
          drawer: const Drawer(child: Text('درس‌ها')),
          body: const Text('متن'),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('مرور'), findsOneWidget);
    expect(find.text('متن'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('lesson colors are stable per lesson', () {
    expect(lessonColor(1), lessonColor(1));
    expect(lessonColor(null), isNotNull);
    expect(lessonInitial('  '), '?');
    expect(lessonInitial('فیزیک'), 'ف');
  });

  test('onLessonColor picks the higher-contrast foreground', () {
    expect(onLessonColor(const Color(0xFF247A73)), Colors.white);
    expect(onLessonColor(const Color(0xFFBFE0DA)), Colors.black87);
    expect(onLessonColor(Colors.black), Colors.white);
    expect(onLessonColor(Colors.white), Colors.black87);
    // Regression: saturated orange keeps a white glyph (black read as
    // "broken" on the small avatar even though it contrasts a hair more).
    expect(onLessonColor(const Color(0xFFC06C3B)), Colors.white);
    for (final color in lessonPalette) {
      expect(
        onLessonColor(color),
        anyOf([Colors.white, Colors.black87]),
      );
    }
  });
}
