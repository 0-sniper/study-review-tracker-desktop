import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';
import 'package:study_review_tracker/features/statistics/models/range_stats.dart';
import 'package:study_review_tracker/shared/theme/app_theme.dart';
import 'package:study_review_tracker/features/statistics/widgets/monthly_bars_chart.dart';
import 'package:study_review_tracker/features/statistics/widgets/weekly_bars_chart.dart';

Widget _card(Widget child, {Brightness brightness = Brightness.light}) =>
    MaterialApp(
      theme: ThemeData(brightness: brightness),
      home: Scaffold(
        body: Center(
          child: SizedBox(width: 400, child: child),
        ),
      ),
    );

/// The two stops of a day's bar fill, read off the painted container rather
/// than off a constant - the assertion is about what the row actually draws.
List<Color> _barFill(WidgetTester tester, int day) {
  final row = find.byWidgetPredicate(
    // The message is bidi-wrapped, so match the day clause inside it; the
    // trailing comma rules out «روز ۱» matching «روز ۱۰».
    (widget) =>
        widget is Tooltip &&
        (widget.message ?? '').contains('روز ${faNum(day)}،'),
  );
  expect(row, findsOneWidget, reason: 'day $day row');
  final fill = find.descendant(
    of: row,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Container &&
          widget.decoration is BoxDecoration &&
          (widget.decoration! as BoxDecoration).gradient != null,
    ),
  );
  expect(fill, findsOneWidget, reason: 'day $day filled bar');
  final decoration =
      tester.widget<Container>(fill).decoration! as BoxDecoration;
  return (decoration.gradient! as LinearGradient).colors;
}

Color _opaque(Color color) => color.withValues(alpha: 1);

void main() {
  testWidgets('week chart shows elapsed days with values, no future slots', (
    tester,
  ) async {
    // Four elapsed days (Sat..Tue): four letters, four values on the bars,
    // and nothing at all for Wed..Fri - a blank slot used to read as broken.
    await tester.pumpWidget(
      _card(const WeeklyBarsChart(dailyMinutes: [30, 60, 0, 45])),
    );
    await tester.pumpAndSettle();

    expect(find.text('نمای روزانهٔ هفته'), findsOneWidget);
    for (final letter in ['ش', 'ی', 'د', 'س']) {
      expect(find.text(letter), findsOneWidget, reason: 'letter $letter');
    }
    for (final letter in ['چ', 'پ', 'ج']) {
      expect(find.text(letter), findsNothing, reason: 'future $letter');
    }
    for (final value in ['۳۰', '۶۰', '۰', '۴۵']) {
      expect(find.text(value), findsOneWidget, reason: 'value $value');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('week chart shows its measured comparison to the prior week', (
    tester,
  ) async {
    const comparison = PeriodComparison(
      label: 'این هفته',
      currentSeconds: 3600,
      previousSeconds: 1800,
      currentReviews: 2,
      previousReviews: 2,
      dailyMinutes: [30, 30],
    );
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      _card(
        const WeeklyBarsChart(
          dailyMinutes: [30, 30],
          comparison: comparison,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('نسبت به دورهٔ قبل'), findsOneWidget);
    expect(find.textContaining('زمان ۱۰۰٪ بیشتر'), findsOneWidget);
    expect(find.textContaining('مرور بی‌تغییر'), findsOneWidget);
    expect(
      tester.getSemantics(find.byType(WeeklyBarsChart)).label,
      contains('زمان ۱۰۰٪ بیشتر'),
    );

    semantics.dispose();
    expect(tester.takeException(), isNull);
  });

  testWidgets('week chart survives an empty week', (tester) async {
    await tester.pumpWidget(
      _card(const WeeklyBarsChart(dailyMinutes: [0, 0, 0])),
    );
    await tester.pumpAndSettle();

    expect(find.text('نمای روزانهٔ هفته'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('month chart compares against the elapsed previous period', (
    tester,
  ) async {
    const comparison = PeriodComparison(
      label: 'این ماه',
      currentSeconds: 900,
      previousSeconds: 1800,
      currentReviews: 1,
      previousReviews: 2,
      dailyMinutes: [15],
    );
    await tester.pumpWidget(
      _card(
        const MonthlyBarsChart(
          dailyMinutes: [15],
          comparison: comparison,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('نسبت به دورهٔ قبل'), findsOneWidget);
    expect(find.textContaining('زمان ۵۰٪ کمتر'), findsOneWidget);
    expect(find.textContaining('مرور ۵۰٪ کمتر'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('month chart numbers every elapsed day, today in amber', (
    tester,
  ) async {
    await tester.pumpWidget(
      _card(const MonthlyBarsChart(dailyMinutes: [10, 0, 30, 7, 20])),
    );
    await tester.pumpAndSettle();

    expect(find.text('نمای روزانهٔ ماه'), findsOneWidget);
    for (var day = 1; day <= 5; day++) {
      expect(
        find.text('$day'),
        findsNothing,
        reason: 'digits must be Persian, not $day',
      );
    }
    expect(find.text('۱'), findsOneWidget);
    expect(find.text('۵'), findsOneWidget);
    // Each bar carries its own value at its filled end: without an axis the
    // lengths alone say nothing absolute.
    expect(find.text('۳۰'), findsOneWidget);
    expect(find.text('۷'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('month bars wear their own royal blue, and today keeps amber', (
    tester,
  ) async {
    await tester.pumpWidget(
      _card(const MonthlyBarsChart(dailyMinutes: [10, 20, 30, 7, 20])),
    );
    await tester.pumpAndSettle();

    // The month chart draws the month blue - its own data hue, deliberately
    // unlike the page's teal. A teal unification attempt made the user say
    // the blue "was better", so it is pinned here on purpose; see AGENTS.md.
    for (final colors in [_barFill(tester, 1), _barFill(tester, 3)]) {
      expect(_opaque(colors.first), ChartColors.monthBlue);
      expect(_opaque(colors.last), ChartColors.monthBlue);
    }

    // "Right now" stays amber, in the bar and in its day number.
    final today = _barFill(tester, 5);
    expect(_opaque(today.first), ChartColors.amber);
    expect(_opaque(today.last), ChartColors.amber);

    // At night the bars swap to the sky blue so they stay legible on dark.
    await tester.pumpWidget(
      _card(
        const MonthlyBarsChart(dailyMinutes: [10, 20, 30, 7, 20]),
        brightness: Brightness.dark,
      ),
    );
    await tester.pumpAndSettle();
    final dark = _barFill(tester, 3);
    expect(_opaque(dark.first), ChartColors.monthBlueDark);
    expect(_opaque(dark.last), ChartColors.monthBlueDark);
  });

  testWidgets('month chart survives an empty month', (tester) async {
    await tester.pumpWidget(
      _card(const MonthlyBarsChart(dailyMinutes: [0, 0])),
    );
    await tester.pumpAndSettle();

    expect(find.text('نمای روزانهٔ ماه'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
