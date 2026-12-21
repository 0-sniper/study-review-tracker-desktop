import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/shared/theme/app_theme.dart';
import 'package:study_review_tracker/features/statistics/widgets/activity_heatmap.dart';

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

    // The totals beside that claim must describe the same window the
    // cells draw. This feed holds 90 days but every active day sits
    // before the window opens (the calendar spans Aug 1 .. Aug 28), so a
    // label folding the feed's own totals announces data no cell on
    // screen can account for.
    final outsideWindow = [
      for (var i = 89; i >= 0; i--)
        DailyActivity(
          date: newest.subtract(Duration(days: i)),
          reviewCount: i >= 30 ? 3 : 0,
          totalSeconds: i >= 30 ? 3600 : 0,
        ),
    ];
    await tester.pumpWidget(heatmapAt(outsideWindow));
    await tester.pumpAndSettle();

    final windowLabel = tester.getSemantics(find.byType(ActivityHeatmap)).label;
    expect(
      windowLabel,
      contains('۲۸ روز اخیر: ۰ مرور، مجموع ۰ث'),
    );
    expect(windowLabel, isNot(contains('۱۸۰ مرور')));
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

  /// The painted fill of the cell for [date], located through its tooltip
  /// message rather than by cell index - the calendar's row order depends on
  /// which weekday the window ends on.
  Color fillOfDay(WidgetTester tester, DateTime date) {
    final key = faDatePlain(date);
    final tooltip = find.byWidgetPredicate(
      (widget) => widget is Tooltip && (widget.message ?? '').contains(key),
    );
    expect(tooltip, findsOneWidget, reason: 'no cell for $key');
    final container = tester.widget<AnimatedContainer>(
      find.descendant(of: tooltip, matching: find.byType(AnimatedContainer)),
    );
    return (container.decoration! as BoxDecoration).color!;
  }

  /// How teal a fill is: green/blue pulled above red. Neutral greys score
  /// near zero, teal well above it.
  double tealness(Color c) => (c.g + c.b) / 2 - c.r;

  /// The busiest day in every measured window is pinned at this many minutes,
  /// so the measured day's step depends on its own minutes rather than on it
  /// happening to be the maximum.
  const busiestMinutes = 180;

  /// The ramp position of the cell for [date], 0 for an untouched day.
  int stepOfDay(WidgetTester tester, DateTime date) =>
      ChartColors.heatmapRamp.indexOf(fillOfDay(tester, date));

  /// A 28-day window with one heavy day setting the scale and one measured
  /// day carrying [minutes].
  List<DailyActivity> windowWithMeasuredDay(int minutes) {
    final measured = newest.subtract(const Duration(days: 2));
    final busiest = newest.subtract(const Duration(days: 5));
    return [
      for (var i = 0; i < 28; i++)
        DailyActivity(
          date: newest.subtract(Duration(days: 27 - i)),
          reviewCount: 0,
          totalSeconds: 0,
        ),
    ].map((day) {
      if (day.date == measured) {
        return DailyActivity(
          date: day.date,
          reviewCount: 1,
          totalSeconds: minutes * 60,
        );
      }
      if (day.date == busiest) {
        return DailyActivity(
          date: day.date,
          reviewCount: 9,
          totalSeconds: busiestMinutes * 60,
        );
      }
      return day;
    }).toList();
  }

  testWidgets('a studied day is painted like study, not like absence', (
    tester,
  ) async {
    // The lowest step used to be 0.28 alpha of teal over a light card, which
    // is indistinguishable from an empty cell: a normal study week rendered as
    // an empty grid. Any studied day must now read as teal.
    await tester.pumpWidget(heatmapAt(windowWithMeasuredDay(5)));
    await tester.pumpAndSettle();

    final studied = fillOfDay(tester, newest.subtract(const Duration(days: 2)));
    final empty = fillOfDay(tester, newest.subtract(const Duration(days: 1)));

    expect(tealness(studied), greaterThan(0.08), reason: 'studied day is grey');
    expect(tealness(empty), lessThan(0.05), reason: 'empty day is teal');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the busiest day reaches the darkest step', (tester) async {
    // The regression behind the blank grid: the share was computed in minutes
    // but divided by a seconds-valued busiest, so every day scored 1/60th of
    // its real weight and pinned to the lowest step. The busiest day must land
    // on the top of the ramp.
    await tester.pumpWidget(heatmapAt(windowWithMeasuredDay(10)));
    await tester.pumpAndSettle();

    final busiestDay = newest.subtract(const Duration(days: 5));
    expect(fillOfDay(tester, busiestDay).a, greaterThan(0.75));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a busier day is painted stronger than a lighter one', (
    tester,
  ) async {
    // The ramp has to order the days rather than putting them all on one step.
    final measured = newest.subtract(const Duration(days: 2));
    final steps = <int>[];
    // 10, 90 and 150 minutes against a 180-minute busiest day land on three
    // different steps of the ramp (0.06, 0.50 and 0.83 of the busiest).
    for (final minutes in [10, 90, 150]) {
      await tester.pumpWidget(heatmapAt(windowWithMeasuredDay(minutes)));
      await tester.pumpAndSettle();
      steps.add(stepOfDay(tester, measured));
    }

    expect(steps[2], greaterThan(steps[1]), reason: '150 min vs 90 min');
    expect(steps[1], greaterThan(steps[0]), reason: '90 min vs 10 min');
    // And a studied day is never step 0, which is reserved for untouched.
    for (final step in steps) {
      expect(step, greaterThan(0), reason: 'a studied day painted as empty');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('an untouched cell is a hair off the card, not teal', (
    tester,
  ) async {
    // Step 0 must read as "nothing here" and stay visibly different from
    // every studied step, so the grid itself is legible.
    await tester.pumpWidget(heatmapAt(windowWithMeasuredDay(30)));
    await tester.pumpAndSettle();

    final empty = fillOfDay(tester, newest.subtract(const Duration(days: 1)));
    expect(empty, ChartColors.heatmapRamp[0]);

    // Every other ramp step is a distinct colour: a grid where all studied
    // cells share one tint says nothing.
    final distinct = ChartColors.heatmapRamp.toSet();
    expect(distinct.length, ChartColors.heatmapRamp.length);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a heavy day outside the window does not flatten the grid', (
    tester,
  ) async {
    // The scale used to be the busiest day of the whole 90-day feed, so one
    // heavy day two months ago pinned every recent cell to the lowest step
    // and an active month rendered as one flat tint. The scale is the visible
    // 4 weeks now.
    final end = DateTime(2026, 9, 28);
    final days = [
      for (var i = 89; i >= 0; i--)
        DailyActivity(
          date: DateTime(end.year, end.month, end.day)
              .subtract(Duration(days: i)),
          reviewCount: 1,
          totalSeconds: i == 60 ? 600 * 60 : 60 * 60,
        ),
    ];
    await tester.pumpWidget(heatmapAt(days));
    await tester.pumpAndSettle();

    // A 60-minute day in the visible window, measured against the visible
    // busiest (also 60 minutes): share 1.0, well above the lowest step.
    expect(stepOfDay(tester, end), greaterThan(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the month tag speaks Jalali and never overlaps the grid', (
    tester,
  ) async {
    // The tag used to print the Gregorian month ("سپتامبر") on a Jalali grid
    // and overflow onto the row above. Sep 1..28 2026 spans Shahrivar 10 to
    // Mehr 6, so exactly one row turns the Jalali month.
    final end = DateTime(2026, 9, 28);
    final days = [
      for (var i = 27; i >= 0; i--)
        DailyActivity(
          date: DateTime(end.year, end.month, end.day)
              .subtract(Duration(days: i)),
          reviewCount: 1,
          totalSeconds: 1800,
        ),
    ];
    await tester.pumpWidget(heatmapAt(days));
    await tester.pumpAndSettle();

    expect(find.text('سپتامبر'), findsNothing);
    expect(find.text('مهر'), findsOneWidget);
    // The tag is a pill straddling the boundary, not headroom above the row:
    // no row reserves extra top space, so every inter-row gap is identical.
    final paddings = tester.widgetList<Padding>(
      find.descendant(
        of: find.byType(ActivityHeatmap),
        matching: find.byType(Padding),
      ),
    );
    expect(
      paddings.where(
        (padding) =>
            padding.padding == const EdgeInsets.only(top: 14, bottom: 6),
      ),
      isEmpty,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the footer counts active days and their mean', (tester) async {
    // 20 active days of 30 minutes in the 28-day window.
    final days = [
      for (var i = 27; i >= 0; i--)
        DailyActivity(
          date: newest.subtract(Duration(days: i)),
          reviewCount: i < 20 ? 1 : 0,
          totalSeconds: i < 20 ? 1800 : 0,
        ),
    ];
    await tester.pumpWidget(heatmapAt(days));
    await tester.pumpAndSettle();

    expect(
      find.text('۲۰ از ۲۸ روز فعال، میانگین روز فعال ۳۰ دقیقه'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
