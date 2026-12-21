import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/shared/theme/app_theme.dart';
import 'package:study_review_tracker/features/statistics/widgets/lesson_radar_chart.dart';

LessonStats _lesson(int id, String name, int minutes) => LessonStats(
      lessonId: id,
      name: name,
      reviewCount: minutes ~/ 10,
      totalSeconds: minutes * 60,
      averageSeconds: 600,
      lastReviewed: null,
    );

/// The spoke names and the percentages are painted, not built as `Text`, so
/// nothing in the widget tree carries their typeface. This reads the painter's
/// own field: a null here means the labels fall back to the platform face
/// beside Vazirmatn, which no widget test would ever notice.
void main() {
  testWidgets('the painted spoke labels use the theme typeface', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SizedBox(
              width: 600,
              child: LessonRadarChart(
                lessons: [
                  _lesson(1, 'ریاضی', 120),
                  _lesson(2, 'فیزیک', 60),
                  _lesson(3, 'شیمی', 30),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final painters = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((widget) => widget.painter)
        .whereType<CustomPainter>()
        .where(
          (painter) => painter.runtimeType.toString().contains('RadarPainter'),
        )
        .toList();
    expect(painters, hasLength(1));

    final paintedFamily = (painters.single as dynamic).fontFamily as String?;
    final themeFamily = Theme.of(
      tester.element(find.byType(LessonRadarChart)),
    ).textTheme.bodySmall?.fontFamily;

    expect(themeFamily, isNotNull);
    expect(paintedFamily, themeFamily);
    expect(paintedFamily, 'Vazirmatn');
  });
}
