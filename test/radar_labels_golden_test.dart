import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/shared/theme/app_theme.dart';
import 'package:study_review_tracker/features/statistics/widgets/lesson_radar_chart.dart';

import 'support/test_fonts.dart';

/// The radar's spoke names are painted by a CustomPainter, so they never
/// appear in a widget tree assertion - and the page goldens cut the card off
/// below the fold. This render is the only place the painted labels can be
/// looked at, which is how a fallback typeface would show up.
///
/// Refreshed on demand, skipped in the normal suite:
///
///   RUN_GOLDENS=1 flutter test --update-goldens test/radar_labels_golden_test.dart
void main() {
  setUpAll(() async {
    await loadAppFonts();
    await loadMaterialIcons();
  });

  LessonStats lesson(int id, String name, int minutes) => LessonStats(
        lessonId: id,
        name: name,
        reviewCount: minutes ~/ 10,
        totalSeconds: minutes * 60,
        averageSeconds: 600,
        lastReviewed: null,
      );

  testWidgets(
    'radar labels (desktop_100)',
    (tester) async {
      tester.view.physicalSize = const Size(640, 620);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(),
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: LessonRadarChart(
                  lessons: [
                    lesson(1, 'زیست‌شناسی', 210),
                    lesson(2, 'ریاضی', 150),
                    lesson(3, 'ادبیات فارسی', 95),
                    lesson(4, 'شیمی', 60),
                    lesson(5, 'فیزیک', 30),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 1200));

      await expectLater(
        find.byType(LessonRadarChart),
        matchesGoldenFile('goldens/radar_labels_desktop_100.png'),
      );
    },
    skip: Platform.environment['RUN_GOLDENS'] != '1',
  );
}
