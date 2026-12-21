import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/shared/theme/app_theme.dart';
import 'package:study_review_tracker/features/statistics/widgets/forecast_fan_chart.dart';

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
  }) =>
      FanChartGeometry(
        data: FanChartData(
          days: days ?? sampleDays(),
          horizonDays: horizonDays,
          dailyGoalMinutes: dailyGoalMinutes,
        ),
        size: size,
      );

  Future<void> mountChart(
    WidgetTester tester, [
    List<DailyActivity>? days,
    Brightness brightness = Brightness.light,
  ]) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: brightness),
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
  }

  Future<void> pumpChart(
    WidgetTester tester, [
    List<DailyActivity>? days,
    Brightness brightness = Brightness.light,
  ]) async {
    await mountChart(tester, days, brightness);
    // The reveal is short; a chart that keeps ticking would keep
    // scheduling frames here and never settle.
    await tester.pump(const Duration(milliseconds: 500));
  }

  /// Reads a field off the live painter instance - the colour the canvas
  /// will actually be painted with, not a constant the widget could ignore.
  Color painterColor(
    WidgetTester tester,
    String painterName,
    Color Function(dynamic painter) read,
  ) {
    final paints = tester.widgetList<CustomPaint>(
      find.descendant(
        of: find.byType(ForecastFanChart),
        matching: find.byType(CustomPaint),
      ),
    );
    for (final paint in paints) {
      final painter = paint.painter;
      if (painter != null && painter.runtimeType.toString() == painterName) {
        return read(painter);
      }
    }
    fail('no $painterName found under the chart');
  }

  testWidgets('history columns wear the month blue, in both brightnesses', (
    tester,
  ) async {
    await pumpChart(tester);

    // The forecast chart's history is the same study data as the month
    // chart, and the user asked it to draw the same blue rather than the
    // page teal. Assert what the live painters carry, not a constant.
    expect(
      painterColor(tester, '_FanPainter', (p) => p.historyColor as Color),
      ChartColors.monthBlue,
    );
    // The today dot is painted by the same painter, so it carries the same
    // blue as the columns it heads - teal there would clash with the data.

    // At night both swap to the sky blue so they stay legible on dark.
    await pumpChart(tester, null, Brightness.dark);
    expect(
      painterColor(tester, '_FanPainter', (p) => p.historyColor as Color),
      ChartColors.monthBlueDark,
    );
  });

  testWidgets('header shows the added minutes, not the total', (
    tester,
  ) async {
    await pumpChart(tester);

    // Today (the last day, 35 minutes) is still in progress, so it is not a
    // pace. The six completed days are 30+45+20+60+40+55 = 250, a mean of
    // 41.7/day, and the header reads what that ADDS over 3 days: 125.
    expect(find.text('پیش‌بینی روند مطالعه'), findsOneWidget);
    expect(find.textContaining('موردانتظار'), findsWidgets);
    expect(find.text('۱۲۵ دقیقه'), findsOneWidget);
    expect(find.text('روزی ≈۴۲ دقیقه'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('x-axis days are Jalali, not Gregorian', () {
    // Aug 24-30, 2026 is 2-8 Shahrivar. DateTime.day would print ۲۴..۳۰.
    expect(fanDayLabel(DateTime(2026, 8, 24)), '۲');
    expect(fanDayLabel(DateTime(2026, 8, 30)), '۸');
    expect(fanDayLabel(DateTime(2026, 10, 4)), '۱۲');
  });

  testWidgets('today is excluded from every pace', (tester) async {
    // A day still in progress is not a slow day. Reading it as one dragged
    // both the mean and the cautious scenario down and made the fan start
    // under the user's actual level.
    final base = DateTime(2026, 8, 24);
    // Three completed days at 60 minutes, then today part-way through.
    final days = [
      for (var i = 0; i < 4; i++)
        DailyActivity(
          date: base.add(Duration(days: i)),
          reviewCount: 1,
          totalSeconds: (i == 3 ? 10 : 60) * 60,
        ),
    ];

    final data = FanChartData(days: days, horizonDays: 3);

    expect(data.completedMinutes, [60, 60, 60]);
    expect(data.now, 60, reason: 'the fan springs from the completed mean');
    expect(data.scenarios[1].pacePerDay, 60, reason: 'mean pace');
    expect(data.scenarios[2].pacePerDay, 60, reason: 'cautious pace');
    expect(
      data.scenarios[2].pacePerDay,
      isNot(10),
      reason: 'a partial day must never become the slowest day',
    );
    expect(data.scenarios[0].pacePerDay, 60, reason: 'best completed day');
  });

  testWidgets('the fan starts at the completed mean, not today total', (
    tester,
  ) async {
    final base = DateTime(2026, 8, 24);
    final days = [
      for (var i = 0; i < 4; i++)
        DailyActivity(
          date: base.add(Duration(days: i)),
          reviewCount: 1,
          totalSeconds: (i == 3 ? 5 : 90) * 60,
        ),
    ];
    await pumpChart(tester, days);

    // 90/day completed, today only 5 minutes in.
    expect(find.text('۲۷۰ دقیقه'), findsWidgets, reason: '90 * 3 days');
    expect(find.text('روزی ≈۹۰ دقیقه'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping a scenario chip hands it the header', (tester) async {
    await pumpChart(tester);

    await tester.tap(find.text('خوش‌بینانه'));
    await tester.pump();

    // Best completed day is 60 minutes: 60*3 = 180 added. It shows twice:
    // once in the header, once in the hot-target tooltip card.
    expect(find.text('۱۸۰ دقیقه'), findsWidgets);
    expect(
      find.text('مطالعهٔ اضافه در ۳ روز آینده (سناریوی خوش‌بینانه)'),
      findsOneWidget,
    );

    // Tapping the active chip hands the header back to the mean.
    await tester.tap(find.text('خوش‌بینانه'));
    await tester.pump();
    expect(find.text('۱۲۵ دقیقه'), findsOneWidget);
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

    // Slowest ACTIVE day is 30: 30*3 = 90 added, not a flat zero pinned by
    // the missed day and not today's own 30 (today is excluded).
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
      find
          .descendant(
            of: find.byType(ForecastFanChart),
            matching: find.byType(CustomPaint),
          )
          .first,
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
    // And the taller column's top edge sits higher on screen.
    expect(geo.barTop(1), lessThan(geo.barTop(0)));
    expect(tester.takeException(), isNull);
  });

  test('the axis is linear in per-day minutes', () {
    // Height is proportional to one day's own minutes, so 241 always draws
    // taller than 120 - the invariant the reported bug was about.
    //
    // The ceiling comes from the busiest *completed* day (today excluded), so
    // this uses a window whose last day is the busy one.
    final base = DateTime(2026, 8, 24);
    final days = [
      DailyActivity(
        date: base,
        reviewCount: 1,
        totalSeconds: 120 * 60,
      ),
      DailyActivity(
        date: base.add(const Duration(days: 1)),
        reviewCount: 1,
        totalSeconds: 241 * 60,
      ),
      DailyActivity(
        date: base.add(const Duration(days: 2)),
        reviewCount: 1,
        totalSeconds: 241 * 60,
      ),
    ];
    final geo = FanChartGeometry(
      data: FanChartData(days: days, horizonDays: 3),
      size: const Size(600, 210),
    );

    expect(geo.barHeight(1), greaterThan(geo.barHeight(0)));
    expect(geo.barTop(1), lessThan(geo.barTop(0)));
    // Linear: the ratio of drawn heights is the ratio of minutes, both
    // measured against the same ceiling.
    expect(
      geo.barHeight(0) / geo.barHeight(1),
      closeTo(120 / 241, 0.02),
    );
  });

  test('future slots share the history pitch, and today sits on its bar', () {
    // The fan used to own 44% of the plot for 3 slots while 7 history days
    // shared 56% - the future read twice as long as the past. And the today
    // guide sat half a slot right of the last bar, next to a second label.
    final geo = geometry(const Size(600, 210));
    final historyPitch = geo.historyX(1) - geo.historyX(0);

    // One pitch per future day, same as history.
    expect(geo.futureX(1) - geo.futureX(0), closeTo(historyPitch, 0.001));
    expect(geo.futureX(2) - geo.futureX(1), closeTo(historyPitch, 0.001));
    // The fan starts where the last bar stands, not half a slot beside it.
    final n = sampleDays().length;
    expect(geo.nowX, closeTo(geo.historyX(n - 1), 0.001));
  });

  test('the axis belongs to the data, not the goal', () {
    // A 480 minute/day goal over a 60-minute week used to set the ceiling at
    // 528, crushing every column into the bottom eighth of the plot. The
    // axis now follows the busiest completed day; the goal is named in the
    // header instead of plotted off-chart.
    final days = sampleDays();
    final data = FanChartData(
      days: days,
      horizonDays: 3,
      dailyGoalMinutes: 480,
    );
    expect(data.goalPerDay, 480);
    expect(data.yMax, closeTo(60 * 1.15, 0.001));
    expect(data.goalAboveChart, isTrue);

    // A goal inside the range still belongs on the plot.
    final inside = FanChartData(
      days: days,
      horizonDays: 3,
      dailyGoalMinutes: 50,
    );
    expect(inside.goalAboveChart, isFalse);

    // With no goal the ceiling follows the busiest completed day.
    expect(
      FanChartData(days: days, horizonDays: 3).yMax,
      closeTo(60 * 1.15, 0.001),
    );
  });

  test('an out-of-range goal is named, not plotted', () {
    // Goal 200 over a 60-minute week: a line there would sit off-chart where
    // no column could be compared with it. The painter must skip it and the
    // header must say where it is instead.
    final data = FanChartData(
      days: sampleDays(),
      horizonDays: 3,
      dailyGoalMinutes: 200,
    );
    expect(data.goalAboveChart, isTrue);
  });

  testWidgets('the header names an off-chart goal', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SizedBox(
              width: 600,
              child: ForecastFanChart(
                days: sampleDays(),
                dailyGoalMinutes: 480,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.textContaining('بالاتر از نمودار'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('every drawn column is proportional to that day own minutes', () {
    // Height tracks one day's minutes, not a running total.
    final geo = geometry(const Size(600, 210));
    final days = sampleDays();
    for (var i = 0; i < days.length; i++) {
      expect(geo.barHeight(i), greaterThan(0), reason: 'day $i');
      expect(
        geo.barHeight(i),
        closeTo(
          geo.barHeight(0) * days[i].totalSeconds / days[0].totalSeconds,
          0.01,
        ),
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

  testWidgets('each scenario chip announces once and still switches', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpChart(tester);

    for (final label in ['خوش‌بینانه', 'موردانتظار', 'محتاطانه']) {
      expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
    }

    // The chip's InkWell sits inside the Semantics wrapper; the merged node
    // must stay a button and still switch the readout when tapped.
    expect(
      tester
          .getSemantics(find.bySemanticsLabel('خوش‌بینانه'))
          .flagsCollection
          .isButton,
      isTrue,
    );
    await tester.tap(find.bySemanticsLabel('خوش‌بینانه'));
    await tester.pump();
    expect(
      find.text('مطالعهٔ اضافه در ۳ روز آینده (سناریوی خوش‌بینانه)'),
      findsOneWidget,
    );

    semantics.dispose();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the reveal lands inside 400ms and then holds still', (
    tester,
  ) async {
    await mountChart(tester);
    // Frequency gate: this chart is opened now and then, so its reveal is
    // standard motion. Past the budget it must be done - a ring that repeats
    // forever asks for a frame on every tick for as long as the tab lives.
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });
}
