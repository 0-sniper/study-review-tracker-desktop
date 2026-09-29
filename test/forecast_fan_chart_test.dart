import 'dart:ui' as ui;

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

  testWidgets('hovering the history shows its readout', (tester) async {
    await pumpChart(tester);

    // Chart is 600 wide with no card padding: plotWidth = 486,
    // historyX(3) ≈ 175. Any y inside the 190px plot works (x-only pick).
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(175, 200));
    await mouse.moveTo(const Offset(175, 200));
    await tester.pump();

    expect(find.textContaining('انباشته'), findsOneWidget);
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
