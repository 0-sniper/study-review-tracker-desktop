import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/models/session_digest.dart';
import 'package:study_review_tracker/widgets/hourly_bars_chart.dart';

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
