import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/models/statistics.dart';
import 'package:study_review_tracker/widgets/activity_heatmap.dart';

void main() {
  final days = List.generate(
    28,
    (index) => DailyActivity(
      date: DateTime(2026, 8, 1).add(Duration(days: index)),
      reviewCount: (index % 5) + 1,
      totalSeconds: (index + 1) * 60,
    ),
  );

  Widget heatmapAt(double width) => MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: ActivityHeatmap(days: days),
            ),
          ),
        ),
      );

  testWidgets('renders every activity cell in a wide desktop card', (
    tester,
  ) async {
    await tester.pumpWidget(heatmapAt(460));
    await tester.pumpAndSettle();

    expect(find.byType(Tooltip), findsNWidgets(28));
    final cells = find.descendant(
      of: find.byType(Tooltip),
      matching: find.byType(AnimatedContainer),
    );
    expect(cells, findsNWidgets(28));
    for (var index = 0; index < 28; index++) {
      final size = tester.getSize(cells.at(index));
      expect(size.width, greaterThan(10));
      expect(size.height, greaterThan(10));
      expect(size.width, lessThanOrEqualTo(40));
      expect(size.height, lessThanOrEqualTo(40));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'keeps every activity cell inside the heatmap card at narrow widths',
    (tester) async {
      await tester.pumpWidget(heatmapAt(220));
      await tester.pumpAndSettle();

      final heatmapRect = tester.getRect(find.byType(ActivityHeatmap));
      final cells = find.descendant(
        of: find.byType(Tooltip),
        matching: find.byType(AnimatedContainer),
      );
      for (var index = 0; index < 28; index++) {
        final rect = tester.getRect(cells.at(index));
        expect(rect.left, greaterThanOrEqualTo(heatmapRect.left));
        expect(rect.right, lessThanOrEqualTo(heatmapRect.right));
        expect(rect.top, greaterThanOrEqualTo(heatmapRect.top));
        expect(rect.bottom, lessThanOrEqualTo(heatmapRect.bottom));
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('keeps every activity cell visible across responsive widths', (
    tester,
  ) async {
    for (final width in [220.0, 290.0, 360.0]) {
      await tester.pumpWidget(heatmapAt(width));
      await tester.pumpAndSettle();

      expect(find.byType(Tooltip), findsNWidgets(28), reason: 'width: $width');
      final cells = find.descendant(
        of: find.byType(Tooltip),
        matching: find.byType(AnimatedContainer),
      );
      expect(cells, findsNWidgets(28), reason: 'width: $width');
      for (var index = 0; index < 28; index++) {
        final size = tester.getSize(cells.at(index));
        expect(size.width, greaterThan(10), reason: 'width: $width');
        expect(size.height, greaterThan(10), reason: 'width: $width');
      }
      expect(tester.takeException(), isNull);
    }
  });
}
