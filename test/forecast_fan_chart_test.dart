import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/models/statistics.dart';
import 'package:study_review_tracker/widgets/forecast_fan_chart.dart';

/// The forecast fan: Persian header, scenario chips that own the readout,
/// and a screen-reader summary of history + projections.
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

  Future<void> pumpChart(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SizedBox(
              width: 600,
              child: ForecastFanChart(days: sampleDays()),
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

  testWidgets('header shows the mean scenario by default', (tester) async {
    await pumpChart(tester);

    // 30+45+20+60+40+55+35 = 285 cumulative; mean pace 285/7;
    // mean target at the 3-day horizon = 285 + 285/7*3 = 407 minutes.
    expect(find.text('پیش‌بینی روند مطالعه'), findsOneWidget);
    expect(find.textContaining('موردانتظار'), findsWidgets);
    expect(find.text('۴۰۷ دقیقه'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping a scenario chip hands it the header', (tester) async {
    await pumpChart(tester);

    await tester.tap(find.text('خوش‌بینانه'));
    await tester.pump();

    // Best day is 60 minutes: 285 + 60*3 = 465. It shows twice: once in
    // the header, once in the hot-target tooltip card (mirrors beUI).
    expect(find.text('۴۶۵ دقیقه'), findsWidgets);
    expect(
      find.text('سناریوی خوش‌بینانه تا ۳ روز آینده'),
      findsOneWidget,
    );

    // Tapping the active chip hands the header back to the mean.
    await tester.tap(find.text('خوش‌بینانه'));
    await tester.pump();
    expect(find.text('۴۰۷ دقیقه'), findsOneWidget);
    expect(tester.takeException(), isNull);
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
