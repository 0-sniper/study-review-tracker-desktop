import 'dart:math' show max;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/models/statistics.dart';
import 'package:study_review_tracker/widgets/forecast_fan_chart.dart';

/// The forecast fan: per-day columns, a Persian header, scenario chips that
/// own the readout, and a screen-reader summary of history + projections.
void main() {
  List<DailyActivity> sampleDays() {
    final base = DateTime(2026, 8, 24);
    const minutes = [30, 45, 20, 60, 40, 55, 35];
    return [
      for (var i = 0; i < minutes.length; i++)
        DailyActivity(
          date: base.add(Duration(days: i)),
          reviewCount: i + 1,
          totalSeconds: minutes[i] * 60,
        ),
    ];
  }

  /// The same scale the painter uses, rebuilt for a concrete chart size.
  FanChartGeometry geometry(
    Size size, {
    List<DailyActivity>? days,
    int horizonDays = 3,
    int dailyGoalMinutes = 0,
  }) => FanChartGeometry(
    data: FanChartData(
      days: days ?? sampleDays(),
      horizonDays: horizonDays,
      dailyGoalMinutes: dailyGoalMinutes,
    ),
    size: size,
  );

  Future<void> pumpChart(
    WidgetTester tester, [
    List<DailyActivity>? days,
  ]) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SizedBox(
              width: 600,
              child: ForecastFanChart(days: days ?? sampleDays()),
            ),
          ),
        ),
      ),
    );
    // Let the entrance animation finish (finite controller; the pulse ring
    // repeats, so pumpAndSettle would never settle).
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('header shows the added minutes, not the total', (
    tester,
  ) async {
    await pumpChart(tester);

    // 30+45+20+60+40+55+35 = 285 cumulative; mean pace 285/7.
    // The header reads what the mean scenario ADDS over 3 days:
    // 285/7*3 = 122 minutes, at ≈41/day.
    expect(find.text('پیش‌بینی روند مطالعه'), findsOneWidget);
    expect(find.textContaining('موردانتظار'), findsWidgets);
    expect(find.text('۱۲۲ دقیقه'), findsOneWidget);
    expect(find.text('روزی ≈۴۱ دقیقه'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping a scenario chip hands it the header', (tester) async {
    await pumpChart(tester);

    await tester.tap(find.text('خوش‌بینانه'));
    await tester.pump();

    // Best day is 60 minutes: 60*3 = 180 added. It shows twice: once in
    // the header, once in the hot-target tooltip card (mirrors beUI).
    expect(find.text('۱۸۰ دقیقه'), findsWidgets);
    expect(
      find.text('مطالعهٔ اضافه در ۳ روز آینده (سناریوی خوش‌بینانه)'),
      findsOneWidget,
    );

    // Tapping the active chip hands the header back to the mean.
    await tester.tap(find.text('خوش‌بینانه'));
    await tester.pump();
    expect(find.text('۱۲۲ دقیقه'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the cautious pace ignores missed days', (tester) async {
    List<DailyActivity> daysWithGap() {
      final base = DateTime(2026, 8, 24);
      const minutes = [0, 30, 30];
      return [
        for (var i = 0; i < minutes.length; i++)
          DailyActivity(
            date: base.add(Duration(days: i)),
            reviewCount: minutes[i] > 0 ? 1 : 0,
            totalSeconds: minutes[i] * 60,
          ),
      ];
    }

    await pumpChart(tester, daysWithGap());

    // Slowest ACTIVE day is 30: 30*3 = 90 added, not a flat zero pinned
    // by the missed day.
    await tester.tap(find.text('محتاطانه'));
    await tester.pump();
    expect(find.text('۹۰ دقیقه'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hovering the history shows that day own minutes', (
    tester,
  ) async {
    await pumpChart(tester);

    // Chart is 600 wide with no card padding: plotWidth = 486, history
    // width = 272 over 7 slots, so day 3 centres near 46 + 3.5/7*272.
    // Hover in the chart's own coordinates, translated to the screen: the
    // chart sits under the header, so a bare (x, y) would miss it. Any y
    // inside the plot works - the day is picked by x alone.
    final chart = tester.getRect(
      find.descendant(
        of: find.byType(ForecastFanChart),
        matching: find.byType(CustomPaint),
      ).first,
    );
    final geo = geometry(const Size(600, 210));
    final at = Offset(
      chart.left + geo.historyX(3),
      chart.top + chart.height * 0.5,
    );
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: at);
    await mouse.moveTo(at);
    await tester.pump();

    // The fourth day of the sample week is 60 minutes over 4 reviews, and
    // the tooltip no longer offers a cumulative figure - the axis is per-day,
    // so the readout must be too.
    expect(find.textContaining('۶۰ دقیقه'), findsOneWidget);
    expect(find.textContaining('۴ مرور'), findsOneWidget);
    expect(find.textContaining('انباشته'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a taller day is drawn taller, not merely as a slope', (
    tester,
  ) async {
    // The regression this chart exists to prevent. On a cumulative line, a
    // 241-minute day and a 120-minute day could sit at any relative height,
    // so the reader could not tell which day they had actually studied more.
    final base = DateTime(2026, 8, 24);
    const minutes = [120, 241];
    final days = [
      for (var i = 0; i < minutes.length; i++)
        DailyActivity(
          date: base.add(Duration(days: i)),
          reviewCount: 1,
          totalSeconds: minutes[i] * 60,
        ),
    ];
    await pumpChart(tester, days);

    final geo = geometry(const Size(600, 210), days: days);
    // 241 must be drawn strictly taller than 120: twice the height, in fact,
    // since the domain is linear and both are under the ceiling.
    expect(geo.barHeight(1), greaterThan(geo.barHeight(0)));
    expect(geo.barHeight(0) / geo.barHeight(1), closeTo(120 / 241, 0.02));
    // And the taller column's top edge sits higher on screen.
    expect(geo.barTop(1), lessThan(geo.barTop(0)));
    expect(tester.takeException(), isNull);
  });

  test('the goal line is the daily goal, not a 3-day total', () {
    // A 480 minute/day goal over a 3-day horizon used to be drawn at 1440 -
    // three times any real day in the week, so the goal line could never be
    // compared with a column. The horizon must not multiply the goal.
    final days = sampleDays();
    final busiest = days.map((day) => day.totalSeconds / 60).reduce(max);

    for (final horizon in [1, 3, 7]) {
      final data = FanChartData(
        days: days,
        horizonDays: horizon,
        dailyGoalMinutes: 480,
      );
      expect(data.goalPerDay, 480, reason: 'horizon: $horizon');
      // The goal raises the ceiling to itself (plus 10% headroom), never to
      // itself times the horizon - the headroom is what the second check
      // allows for.
      expect(data.yMax, closeTo(480 * 1.1, 0.001), reason: 'horizon: $horizon');
      expect(
        data.yMax,
        lessThanOrEqualTo(480 * 1.1),
        reason: 'horizon: $horizon',
      );
      // 3 and 7 days must not stretch the axis past what 1 day needs: the
      // whole point is that the line is comparable with a column.
      for (final longer in [3, 7]) {
        expect(
          data.yMax,
          lessThan(480 * longer),
          reason: 'horizon: $horizon vs $longer',
        );
      }
    }

    // With no goal the ceiling follows the busiest real day.
    expect(
      FanChartData(days: days, horizonDays: 3).yMax,
      closeTo(busiest * 1.1, 0.001),
    );
    // A goal under the busiest day never compresses the history.
    expect(
      FanChartData(
        days: days,
        horizonDays: 3,
        dailyGoalMinutes: 10,
      ).yMax,
      closeTo(busiest * 1.1, 0.001),
    );
  });

  test('every drawn column is proportional to that day own minutes', () {
    // The invariant the reported bug was about, checked across a whole week:
    // height tracks one day's minutes, not a running total.
    final geo = geometry(const Size(600, 210));
    for (var i = 0; i < sampleDays().length; i++) {
      expect(geo.barHeight(i), greaterThan(0), reason: 'day $i');
      expect(
        geo.barHeight(i),
        closeTo(geo.barHeight(0) * sampleDays()[i].totalSeconds / 1800, 0.01),
        reason: 'day $i',
      );
    }
  });

  testWidgets('screen readers get history plus all three targets', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpChart(tester);

    final summary = tester.getSemantics(find.byType(ForecastFanChart)).label;
    expect(summary, contains('پیش‌بینی'));
    expect(summary, contains('خوش‌بینانه'));
    expect(summary, contains('محتاطانه'));

    semantics.dispose();
    expect(tester.takeException(), isNull);
  });
}
