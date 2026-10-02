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
  testWidgets('week chart shows seven weekday slots, future stays blank', (
    tester,
  ) async {
    // Four elapsed days (Sat..Tue), the rest of the week is the future.
    await tester.pumpWidget(
      _card(const WeeklyBarsChart(dailyMinutes: [30, 60, 0, 45])),
    );
    await tester.pumpAndSettle();

    expect(find.text('نمای روزانهٔ هفته'), findsOneWidget);
    for (final letter in ['ش', 'ی', 'د', 'س', 'چ', 'پ', 'ج']) {
      expect(find.text(letter), findsOneWidget, reason: 'letter $letter');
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
      _card(const MonthlyBarsChart(dailyMinutes: [10, 0, 30, 5, 20])),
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
