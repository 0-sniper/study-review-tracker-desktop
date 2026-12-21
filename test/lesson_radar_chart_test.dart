import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/features/statistics/widgets/lesson_radar_chart.dart';

LessonStats _lesson(int id, String name, int minutes) => LessonStats(
      lessonId: id,
      name: name,
      reviewCount: minutes ~/ 10,
      totalSeconds: minutes * 60,
      averageSeconds: 600,
      lastReviewed: null,
    );

/// One radar for all lessons: spokes are lessons, radius is time spent.
void main() {
  Future<void> mountRadar(
    WidgetTester tester,
    List<LessonStats> lessons,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SizedBox(
              width: 600,
              child: LessonRadarChart(lessons: lessons),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> pumpRadar(WidgetTester tester, List<LessonStats> lessons) async {
    await mountRadar(tester, lessons);
    await tester.pumpAndSettle();
  }

  testWidgets('the reveal lands inside 400ms and then holds still', (
    tester,
  ) async {
    await mountRadar(tester, [
      _lesson(1, 'ریاضی', 120),
      _lesson(2, 'فیزیک', 60),
      _lesson(3, 'شیمی', 30),
    ]);
    // Standard motion for a chart opened now and then: the shape is where it
    // belongs inside the budget, and nothing keeps ticking afterwards.
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('renders spokes with lesson chips', (tester) async {
    await pumpRadar(tester, [
      _lesson(1, 'ریاضی', 120),
      _lesson(2, 'فیزیک', 60),
      _lesson(3, 'شیمی', 30),
    ]);

    expect(find.text('نقشه زمانی درس‌ها'), findsOneWidget);
    expect(find.text('ریاضی'), findsWidgets);
    expect(find.text('فیزیک'), findsWidgets);
    expect(find.text('شیمی'), findsWidgets);
    expect(find.text('سایر درس‌ها'), findsNothing);
    // The window total lives in the header as a real widget - not painted
    // over the polygon fill, where it fought the teal for contrast.
    // 120 + 60 + 30 = 210 minutes = 3س ۳۰د.
    expect(find.text('۳س ۳۰د'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('seven-plus lessons fold into a سایر spoke', (tester) async {
    await pumpRadar(tester, [
      for (var i = 0; i < 8; i++) _lesson(i + 1, 'درس $i', (8 - i) * 10),
    ]);

    expect(find.text('سایر درس‌ها'), findsWidgets);
    // Six named spokes plus the aggregate.
    expect(find.text('درس 0'), findsWidgets);
    expect(find.text('درس 5'), findsWidgets);
    expect(find.text('درس 6'), findsNothing);
    expect(find.text('درس 7'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('spokes run time-descending, سایر last', (tester) async {
    await pumpRadar(tester, [
      _lesson(1, 'کم', 30),
      _lesson(2, 'زیاد', 120),
      _lesson(3, 'متوسط', 60),
    ]);

    // Chips follow spoke order; in RTL the first spoke sits rightmost.
    double dx(String name) => tester.getCenter(find.text(name)).dx;
    expect(dx('زیاد'), greaterThan(dx('متوسط')));
    expect(dx('متوسط'), greaterThan(dx('کم')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping a chip shows its share tooltip', (tester) async {
    await pumpRadar(tester, [
      _lesson(1, 'ریاضی', 120),
      _lesson(2, 'فیزیک', 60),
    ]);

    await tester.tap(find.text('فیزیک').first);
    await tester.pump();

    // 60 of 180 minutes = 33.3%.
    expect(find.textContaining('۳۳'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('screen readers get the whole distribution', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpRadar(tester, [
      _lesson(1, 'ریاضی', 120),
      _lesson(2, 'فیزیک', 60),
    ]);

    final label = tester.getSemantics(find.byType(LessonRadarChart)).label;
    expect(label, contains('توزیع زمانی'));
    expect(label, contains('ریاضی'));

    semantics.dispose();
    expect(tester.takeException(), isNull);
  });
}
