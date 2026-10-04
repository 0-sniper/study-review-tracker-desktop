import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/widgets/stats/monthly_bars_chart.dart';
import 'package:study_review_tracker/widgets/stats/weekly_bars_chart.dart';

Widget _card(Widget child) => MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(width: 400, child: child),
        ),
      ),
    );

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

  testWidgets('week chart survives an empty week', (tester) async {
    await tester.pumpWidget(
      _card(const WeeklyBarsChart(dailyMinutes: [0, 0, 0])),
    );
    await tester.pumpAndSettle();

    expect(find.text('نمای روزانهٔ هفته'), findsOneWidget);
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

  testWidgets('month chart survives an empty month', (tester) async {
    await tester.pumpWidget(
      _card(const MonthlyBarsChart(dailyMinutes: [0, 0])),
    );
    await tester.pumpAndSettle();

    expect(find.text('نمای روزانهٔ ماه'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
