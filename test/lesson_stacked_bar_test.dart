import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/models/range_stats.dart';
import 'package:study_review_tracker/widgets/stats/lesson_stacked_bar.dart';

LessonRangeStats _lesson(
  int id,
  String name,
  int minutes, {
  DateTime? last,
}) =>
    LessonRangeStats(
      lessonId: id,
      name: name,
      totalSeconds: minutes * 60,
      reviewCount: minutes ~/ 10,
      lastReviewed: last,
    );

/// The radar replacement: one 100% RTL bar, busiest first, with the numbers
/// available as text for screen readers.
void main() {
  Future<void> pumpBar(WidgetTester tester, List<LessonRangeStats> lessons) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SizedBox(
              width: 600,
              child: LessonStackedBar(lessons: lessons),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('renders busiest-first shares in RTL order', (tester) async {
    await pumpBar(tester, [
      _lesson(1, 'کم', 30),
      _lesson(2, 'زیاد', 120),
      _lesson(3, 'متوسط', 60),
    ]);

    expect(find.textContaining('زیاد'), findsWidgets);
    expect(find.textContaining('متوسط'), findsWidgets);
    expect(find.textContaining('کم'), findsWidgets);
    // Shares of 210 minutes: 57%, 29%, 14%.
    expect(find.textContaining('۵۷٪'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an empty window states so calmly', (tester) async {
    await pumpBar(tester, const []);

    expect(find.text('هنوز زمانی ثبت نشده است'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('screen readers get the whole distribution', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpBar(tester, [
      _lesson(1, 'ریاضی', 120),
      _lesson(2, 'فیزیک', 60),
    ]);

    final label = tester.getSemantics(find.byType(LessonStackedBar)).label;
    expect(label, contains('توزیع زمانی'));
    expect(label, contains('ریاضی'));

    semantics.dispose();
    expect(tester.takeException(), isNull);
  });
}
