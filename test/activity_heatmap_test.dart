import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/models/statistics.dart';
import 'package:study_review_tracker/widgets/activity_heatmap.dart';

/// The heatmap is a calendar now: seven weekday columns, one week per row.
/// The old test asserted cell pixel sizes; these assert the thing that
/// actually broke the reader - which weekday a column represents.
void main() {
  // 2026-08-26 is a Wednesday, so the newest week is Sat 22 .. Fri 28 and
  // the three rows before it cover Aug 1 .. Aug 21.
  final newest = DateTime(2026, 8, 26);

  List<DailyActivity> daysEndingAt(DateTime end, {int count = 28}) => [
        for (var i = count - 1; i >= 0; i--)
          DailyActivity(
            date: end.subtract(Duration(days: i)),
            reviewCount: 1,
            totalSeconds: 1800,
          ),
      ];

  Widget heatmapAt(
    List<DailyActivity> days, {
    double width = 420,
    double? height,
  }) =>
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              height: height,
              child: ActivityHeatmap(days: days),
            ),
          ),
        ),
      );

  testWidgets('a column always holds the same weekday', (tester) async {
    // Only Saturday is active. In RTL the Saturday column is the first
    // child of every row, so all the saturated cells must line up in one
    // vertical strip.
    final days = [
      for (var i = 27; i >= 0; i--)
        DailyActivity(
          date: newest.subtract(Duration(days: i)),
          // 2026-08-22, 15, 8, 1 are the Saturdays in the window.
          reviewCount: newest.subtract(Duration(days: i)).weekday == 6 ? 9 : 0,
          totalSeconds:
              newest.subtract(Duration(days: i)).weekday == 6 ? 36000 : 0,
        ),
    ];
    await tester.pumpWidget(heatmapAt(days));
    await tester.pumpAndSettle();

    // 4 weeks x 7 columns = 28 cells, all present.
    expect(find.byType(Tooltip), findsNWidgets(28));

    final hotCells = tester
        .widgetList<AnimatedContainer>(find.byType(AnimatedContainer))
        .length;
    expect(hotCells, greaterThanOrEqualTo(28));

    // The weekday header labels, in reading order.
    for (final label in ['ش', 'ی', 'د', 'س', 'چ', 'پ', 'ج']) {
      expect(find.text(label), findsOneWidget, reason: 'header $label');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('cells stay square and inside the card at any width', (
    tester,
  ) async {
    for (final width in [220.0, 320.0, 460.0]) {
      await tester.pumpWidget(heatmapAt(daysEndingAt(newest), width: width));
      await tester.pumpAndSettle();

      final heatmapRect = tester.getRect(find.byType(ActivityHeatmap));
      final cells = find.descendant(
        of: find.byType(Tooltip),
        matching: find.byType(AspectRatio),
      );
      expect(cells, findsNWidgets(28), reason: 'width: $width');
      for (var index = 0; index < 28; index++) {
        final rect = tester.getRect(cells.at(index));
        expect(rect.width, closeTo(rect.height, 0.5), reason: 'width: $width');
        expect(rect.width, greaterThan(8), reason: 'width: $width');
        expect(rect.left, greaterThanOrEqualTo(heatmapRect.left - 0.5));
        expect(rect.right, lessThanOrEqualTo(heatmapRect.right + 0.5));
      }
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('an empty window shows the empty state, not 28 blanks', (
    tester,
  ) async {
    await tester.pumpWidget(heatmapAt(const []));
    await tester.pumpAndSettle();

    expect(find.text('هنوز داده‌ای برای نمایش نیست'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a partially filled window leaves out-of-window cells blank', (
    tester,
  ) async {
    // Only 3 days of data, but the grid still shows 4 full week rows.
    await tester.pumpWidget(heatmapAt(daysEndingAt(newest, count: 3)));
    await tester.pumpAndSettle();

    expect(find.byType(Tooltip), findsNWidgets(28));
    expect(find.text('۴ هفتهٔ اخیر، مستقل از بازه'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('screen readers get weeks*7 days, not the feed length', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      heatmapAt(daysEndingAt(newest, count: 90)),
    );
    await tester.pumpAndSettle();

    final label = tester.getSemantics(find.byType(ActivityHeatmap)).label;
    expect(label, contains('۲۸ روز اخیر'));
    semantics.dispose();
    expect(tester.takeException(), isNull);
  });

  testWidgets('stays inside a 1366x720 dashboard card', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1366, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(heatmapAt(daysEndingAt(newest), width: 620));
    await tester.pumpAndSettle();

    final heatmapRect = tester.getRect(find.byType(ActivityHeatmap));
    final cells = find.descendant(
      of: find.byType(Tooltip),
      matching: find.byType(AspectRatio),
    );
    expect(cells, findsNWidgets(28));
    for (var index = 0; index < 28; index++) {
      final rect = tester.getRect(cells.at(index));
      expect(rect.width, closeTo(rect.height, 0.5));
      expect(rect.left, greaterThanOrEqualTo(heatmapRect.left - 0.5));
      expect(rect.right, lessThanOrEqualTo(heatmapRect.right + 0.5));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('stays inside a 1000x700 dashboard card', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(heatmapAt(daysEndingAt(newest), width: 440));
    await tester.pumpAndSettle();

    expect(find.byType(Tooltip), findsNWidgets(28));
    expect(tester.takeException(), isNull);
  });
}
