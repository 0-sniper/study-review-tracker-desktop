import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';
import 'package:study_review_tracker/models/session_digest.dart';
import 'package:study_review_tracker/widgets/hourly_bars_chart.dart';

/// One axis tick: the value it stands for, and where it landed on screen.
class _Tick {
  const _Tick(this.value, this.y);

  final int value;
  final double y;

  String get label => faNum(value);
}

/// Mirrors the chart's ceiling rounding so the test can predict the labels.
double _niceCeiling(double value) {
  if (value <= 0) return 10;
  final mag = math.pow(10, (math.log(value) / math.ln10).floor()).toDouble();
  for (final step in const [1.0, 2.0, 2.5, 5.0, 10.0]) {
    final candidate = step * mag;
    if (candidate >= value) return candidate;
  }
  return 10 * mag;
}

/// Hourly bucketing: split across hour boundaries, day pages, and the
/// active-day average.
void main() {
  // A fixed Wednesday noon: today = 2026-08-26, yesterday = 2026-08-25.
  final now = DateTime(2026, 8, 26, 12);

  SessionDigest session(
    int dayOffset,
    int hour, [
    int minute = 0,
    int durationMinutes = 60,
  ]) =>
      SessionDigest(
        lessonId: 1,
        startedAt: DateTime(2026, 8, 26 + dayOffset, hour, minute),
        durationSeconds: durationMinutes * 60,
      );

  group('HourlyBuckets', () {
    test('splits a session across the hours it covers', () {
      // 10:30 for 90 minutes -> 30 in hour 10, 60 in hour 11.
      final hours = HourlyBuckets.forDay(
        [session(0, 10, 30, 90)],
        DateTime(2026, 8, 26),
      );
      expect(hours[10], 30);
      expect(hours[11], 60);
      expect(hours[12], 0);
    });

    test('ignores sessions outside the day', () {
      final hours = HourlyBuckets.forDay(
        [session(-1, 20)],
        DateTime(2026, 8, 26),
      );
      expect(hours.every((value) => value == 0), isTrue);
    });

    test('average divides by active days only', () {
      final digests = [
        session(0, 9), // today: 60 in hour 9
        session(-1, 9), // yesterday: 60 in hour 9
        session(-2, 9), // two days ago: 60 in hour 9
      ];
      final mean = HourlyBuckets.averageOver(digests);
      expect(mean[9], 60);
      expect(HourlyBuckets.activeDays(digests).length, 3);
    });
  });

  Future<void> pumpChart(
    WidgetTester tester,
    List<SessionDigest> digests,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SizedBox(
              width: 600,
              child: HourlyBarsChart(digests: digests, now: now),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('today is the default page with total and peak', (
    tester,
  ) async {
    await pumpChart(tester, [
      session(0, 9), // 60 min at hour 9
      session(0, 14, 0, 30), // 30 min at hour 14
      session(-1, 20, 0, 30), // yesterday, other page
    ]);

    expect(find.text('ساعات مطالعه در روز'), findsOneWidget);
    expect(find.text('۹۰ دقیقه'), findsWidgets);
    expect(find.text('ساعت ۹'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the y axis increases upward, and the mean line agrees', (
    tester,
  ) async {
    // The axis once mapped 0 / half / max onto Alignment -1 / -0.5 / 0, so
    // the largest label sat in the *middle* of the plot, the gridlines all
    // bunched in the top half, and the mean line landed next to the wrong
    // number. Later it mapped 0 to the top and max to the bottom, so bigger
    // was on top of the bars and at the bottom of the axis. The axis must
    // grow upward: max at the top, zero at the baseline.
    await pumpChart(tester, [
      session(0, 9), // 60 min at hour 9
      session(0, 14, 0, 30), // 30 min at hour 14
    ]);

    // The axis ceiling is rounded to a friendly 1/2/2.5/5 x 10^n, so read the
    // three tick labels off the axis lane instead of assuming 60. The hour
    // ticks below the plot print the same numerals, so matches are told apart
    // by the axis label's own 10px style.
    final ticks = <_Tick>[];
    for (var step = 0; step <= 2; step++) {
      final value = _niceCeiling(60).toInt() * step ~/ 2;
      final found = find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.data == faNum(value) &&
            widget.style?.fontSize == 10,
      );
      expect(found, findsOneWidget, reason: 'one axis tick for $value');
      ticks.add(_Tick(value, tester.getCenter(found).dy));
    }

    // Largest value at the top, zero at the baseline: the order a bar
    // chart's axis has to be read in.
    expect(
      ticks[2].y,
      lessThan(ticks[1].y),
      reason: '${ticks[2].label} must sit above ${ticks[1].label}',
    );
    expect(
      ticks[1].y,
      lessThan(ticks[0].y),
      reason: '${ticks[1].label} must sit above ${ticks[0].label}',
    );

    // The mean line is drawn at the height its own number says: a mean of
    // (60+30)/24 = 4 minutes must sit just above the baseline, not in the
    // middle of the plot beside the mid label. On screen that means *below*
    // the mid tick and above the zero tick.
    final meanLine = tester.getCenter(find.text('میانگین ۴')).dy;
    expect(
      meanLine,
      greaterThan(ticks[1].y),
      reason: 'a 4-minute mean must sit below the mid tick, near the floor',
    );
    expect(
      meanLine,
      lessThan(ticks[0].y),
      reason: 'a 4-minute mean must sit above the zero tick',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the mean line is dashed, as the subtitle promises', (
    tester,
  ) async {
    // The subtitle says «خط چین، میانگین» while the line was a solid
    // 1px Container. The dashed painter's runtime name pins it.
    await pumpChart(tester, [
      session(0, 9), // 60 min at hour 9
      session(0, 14, 0, 30), // 30 min at hour 14
    ]);

    final paints = tester.widgetList<CustomPaint>(
      find.descendant(
        of: find.byType(HourlyBarsChart),
        matching: find.byType(CustomPaint),
      ),
    );
    expect(
      paints
          .where((paint) => paint.painter.runtimeType.toString() == '_DashedLine')
          .length,
      1,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('bars stand on the zero line when the ceiling rounds up', (
    tester,
  ) async {
    // The axis ceiling is rounded up to a friendly number, so a peak of 29
    // sits on a 0..50 scale and the tallest bar is only 58% of the plot. The
    // bar row used to be a non-positioned Stack child, so it was pinned to the
    // top of the plot: every bar ended 42% of the plot height above the
    // baseline and the tallest one poked past the 50 line. Both symptoms are
    // invisible when the peak happens to equal the ceiling exactly.
    await pumpChart(tester, [
      session(0, 9, 0, 29), // peak 29 -> ceiling 50
      session(0, 14, 0, 11),
    ]);

    double axisY(int value) => tester
        .getCenter(
          find.byWidgetPredicate(
            (widget) =>
                widget is Text &&
                widget.data == faNum(value) &&
                widget.style?.fontSize == 10,
          ),
        )
        .dy;

    final zeroY = axisY(0);
    final ceilingY = axisY(50);
    expect(zeroY, greaterThan(ceilingY), reason: 'the axis grows upward');

    final peakBar = find.byWidgetPredicate(
      (widget) =>
          widget is Tooltip && (widget.message?.contains('۹ تا ۱۰') ?? false),
    );
    expect(peakBar, findsOneWidget);
    final peakRect = tester.getRect(peakBar);

    // 29 of 50 is below the ceiling, so the tallest bar must stop short of it.
    expect(
      peakRect.top,
      greaterThan(ceilingY),
      reason: 'a 29-minute bar must not reach the 50-minute gridline',
    );

    // And it must reach down to the baseline, not hover above it. The zero
    // label is a ~10px line of text centred on the plot floor, so the bar
    // bottom lands a few pixels below its centre - never above it.
    expect(
      peakRect.bottom,
      greaterThan(zeroY - 2),
      reason: 'the bar must end on the zero line, not float above it',
    );
    expect(
      peakRect.bottom - zeroY,
      lessThan(20),
      reason: 'the bar must end on the zero line, not float above it',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('chips switch to yesterday and the average', (tester) async {
    await pumpChart(tester, [
      session(0, 9), // today: 60
      session(-1, 20, 0, 30), // yesterday: 30
    ]);

    await tester.tap(find.text('دیروز'));
    await tester.pumpAndSettle();
    expect(find.text('۳۰ دقیقه'), findsWidgets);

    // Active days = 2, so the mean day totals (60 + 30) / 2 = 45.
    await tester.tap(find.text('میانگین'));
    await tester.pumpAndSettle();
    expect(find.text('۴۵ دقیقه'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an empty day shows the empty state', (tester) async {
    await pumpChart(tester, [session(-1, 20)]);

    expect(find.text('در این بازه جلسه‌ای ثبت نشده است'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('screen readers get the page summary', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpChart(tester, [session(0, 9)]);

    final label = tester.getSemantics(find.byType(HourlyBarsChart)).label;
    expect(label, contains('ساعات مطالعه'));
    expect(label, contains('امروز'));

    semantics.dispose();
    expect(tester.takeException(), isNull);
  });
}
