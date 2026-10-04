import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/models/range_stats.dart';
import 'package:study_review_tracker/widgets/common/stat_sparkline.dart';
import 'package:study_review_tracker/widgets/stats/lesson_detail_sheet.dart';

/// The lesson drill-down and the shared micro-chart it is built on.
void main() {
  const lesson = LessonRangeStats(
    lessonId: 3,
    name: 'زیست‌شناسی',
    totalSeconds: 7200,
    reviewCount: 6,
    lastReviewed: null,
  );

  Future<void> pumpSheet(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => LessonDetailSheet.show(
                context,
                lesson: lesson,
                dailyMinutes: [0, 30, 60, 0, 90, 45, 0],
                peakHour: 9,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  group('StatSparkline', () {
    test('one outlier does not flatten the rest', () {
      // 74 ordinary days plus one monster day: the scale sits at the 95th
      // percentile so the ordinary shape keeps its height.
      final values = [for (var i = 0; i < 74; i++) 20.0, 600.0];
      expect(sparklineScaleTop(values), 20.0);
    });

    test('small series keep their max', () {
      expect(sparklineScaleTop([1, 4, 2, 8]), 8.0);
    });

    test('all zeros fall back to 1', () {
      expect(sparklineScaleTop([0, 0]), 1.0);
      expect(sparklineScaleTop([]), 1.0);
    });

    testWidgets('paints an area, a line and the latest point', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 200,
              child: StatSparkline(values: [1, 4, 2, 8]),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(CustomPaint), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('survives empty and single-value series', (tester) async {
      const series = <List<double>>[
        [],
        [0],
        [5],
      ];
      for (final values in series) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 200,
                child: StatSparkline(values: values),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'values: $values');
      }
    });
  });

  group('LessonDetailSheet', () {
    testWidgets('opens with the lesson, its sparkline and its facts', (
      tester,
    ) async {
      await pumpSheet(tester);

      expect(find.text('زیست‌شناسی'), findsOneWidget);
      expect(find.byType(StatSparkline), findsOneWidget);
      expect(find.byType(LessonDetailSheet), findsOneWidget);
      // 2 hours, 6 reviews, 20 min average.
      expect(find.textContaining('۲س'), findsWidgets);
      expect(find.text('۶'), findsOneWidget);
      // Scope sentence: the numbers belong to the active window.
      expect(find.textContaining('در این بازه'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('states the peak hour and the last review', (tester) async {
      await pumpSheet(tester);

      expect(find.textContaining('بیشترین مطالعه ساعت ۰۹:۰۰'), findsOneWidget);
      expect(find.textContaining('هنوز مروری ثبت نشده'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a lesson with no peak hour says so instead of 00:00', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => LessonDetailSheet.show(
                  context,
                  lesson: lesson,
                  dailyMinutes: const [],
                  peakHour: null,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('ساعت اوج مشخص نیست'), findsOneWidget);
      expect(find.text('هنوز مروری ثبت نشده'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('CountUpText', () {
    testWidgets('animates to its value and settles', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CountUpText(value: 100, style: TextStyle(fontSize: 20)),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));

      expect(find.text('۱۰۰'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders the final value immediately under reduced motion', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            home: Scaffold(
              body: CountUpText(value: 42, style: TextStyle(fontSize: 20)),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('۴۲'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a zero value does not animate', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CountUpText(value: 0, style: TextStyle(fontSize: 20)),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('۰'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
