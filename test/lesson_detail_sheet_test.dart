import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';
import 'package:study_review_tracker/features/statistics/models/range_stats.dart';
import 'package:study_review_tracker/features/statistics/services/analytics_service.dart';
import 'package:study_review_tracker/features/statistics/services/completion_predictor.dart';
import 'package:study_review_tracker/shared/widgets/common/stat_sparkline.dart';
import 'package:study_review_tracker/features/statistics/widgets/lesson_detail_sheet.dart';

/// The lesson drill-down and the shared micro-chart it is built on.
void main() {
  const lesson = LessonRangeStats(
    lessonId: 3,
    name: 'زیست‌شناسی',
    totalSeconds: 7200,
    reviewCount: 6,
    lastReviewed: null,
  );

  // A long-running lesson with a long name: the values are the ones that
  // have to survive a narrow window and doubled type without being cut.
  const heavyLesson = LessonRangeStats(
    lessonId: 7,
    name: 'زیست‌شناسی سلولی و مولکولی پیشرفته',
    totalSeconds: 360000,
    reviewCount: 640,
    lastReviewed: null,
  );

  Future<void> mountSheet(
    WidgetTester tester, {
    int? currentRound,
    RoundTimeline? roundTimeline,
    Map<int, RoundTimeline> roundTimelines = const {},
    int targetRounds = 0,
    DateTime? now,
    LessonMemory? memory,
  }) async {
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
                currentRound: currentRound,
                roundTimeline: roundTimeline,
                roundTimelines: roundTimelines,
                targetRounds: targetRounds,
                now: now,
                memory: memory,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> pumpSheet(
    WidgetTester tester, {
    int? currentRound,
    RoundTimeline? roundTimeline,
    Map<int, RoundTimeline> roundTimelines = const {},
    int targetRounds = 0,
    DateTime? now,
    LessonMemory? memory,
  }) async {
    await mountSheet(
      tester,
      currentRound: currentRound,
      roundTimeline: roundTimeline,
      roundTimelines: roundTimelines,
      targetRounds: targetRounds,
      now: now,
      memory: memory,
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  /// Every string the sheet currently paints, in tree order.
  List<String> shownTexts(WidgetTester tester) => tester
      .widgetList<Text>(find.byType(Text))
      .map((text) => text.data)
      .whereType<String>()
      .toList();

  for (final scenario in [
    (scale: 1.0, width: 320.0),
    (scale: 1.5, width: 320.0),
    (scale: 2.0, width: 320.0),
  ]) {
    testWidgets(
      'the difficulty row holds at ${(scenario.scale * 100).round()}% text '
      'scaling on ${scenario.width.round()}dp',
      (tester) async {
        tester.view.physicalSize = Size(scenario.width, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = scenario.scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: LessonDetailSheet(
                lesson: heavyLesson,
                dailyMinutes: [0, 30, 60, 0, 90, 45, 0],
                peakHour: 9,
                memory: LessonMemory(lapses: 3, difficulty: 9.6),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));

        expect(tester.takeException(), isNull);

        // Every number the row prints has to be the whole number: an
        // ellipsis here hides a measurement, not decoration.
        for (final value in [
          faDuration(heavyLesson.totalSeconds),
          faNum(heavyLesson.reviewCount),
          faDuration(heavyLesson.averageSeconds),
        ]) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.text(value).first,
          );
          expect(
            paragraph.didExceedMaxLines,
            isFalse,
            reason: '«$value» was cut off',
          );
        }

        final note = find.text(faDifficultyNote(9.6));
        expect(note, findsOneWidget);
        final printed = tester.widget<Text>(note).data!;
        // The 4.7/4.8 rules survive the scaler too.
        expect(printed, contains('٫'));
        expect(RegExp('[0-9]').hasMatch(printed), isFalse);
      },
    );
  }

  testWidgets('the sheet prints the difficulty the model produced', (
    tester,
  ) async {
    await pumpSheet(
      tester,
      memory: const LessonMemory(lapses: 3, difficulty: 9.6),
    );

    final texts = shownTexts(tester);
    // The same sentence the struggling card prints, from the one owner.
    expect(texts, contains(faDifficultyNote(9.6)));
    expect(
      texts.where((text) => text.contains('سختی مدل')).length,
      1,
    );
    expect(RegExp('[0-9]').hasMatch(texts.join(' ')), isFalse);
  });

  testWidgets('a lesson the replay never reached is told so, not zeroed', (
    tester,
  ) async {
    await pumpSheet(tester);

    final texts = shownTexts(tester);
    expect(texts, contains(noMemoryText));
    expect(texts.where((text) => text.contains('سختی مدل')), isEmpty);
  });

  testWidgets('a number arrives whole inside 300ms', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: CountUpText(value: 4200, style: TextStyle()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // The dashboard's numbers share the app's 300ms vocabulary: past the
    // budget the tile shows the final value, not a number still climbing
    // under the reader.
    expect(find.text(faNum(4200)), findsOneWidget);
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('the sheet route lands inside 300ms and its facts hold still', (
    tester,
  ) async {
    await mountSheet(tester);
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final route =
        ModalRoute.of(tester.element(find.byType(LessonDetailSheet)))!;
    expect(route.animation!.isCompleted, isTrue);
    final atBudget = shownTexts(tester);
    await tester.pumpAndSettle();
    expect(shownTexts(tester), atBudget);
    expect(tester.takeException(), isNull);
  });

  /// The sheet's own budget: how long it keeps asking for frames after the
  /// tap, measured without a button ripple muddying the count.
  testWidgets('the sheet settles inside 300ms with its real content', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => LessonDetailSheet.show(
                  context,
                  lesson: lesson,
                  dailyMinutes: const [0, 30, 60, 0, 90, 45, 0],
                  peakHour: 9,
                ),
              );
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    await tester.pump();
    var settleMs = -1;
    for (var t = 16; t <= 1000; t += 16) {
      await tester.pump(const Duration(milliseconds: 16));
      if (!tester.binding.hasScheduledFrame &&
          tester.binding.transientCallbackCount == 0) {
        settleMs = t;
        break;
      }
    }
    expect(settleMs, lessThanOrEqualTo(300));
    final route =
        ModalRoute.of(tester.element(find.byType(LessonDetailSheet)))!;
    expect(route.animation!.isCompleted, isTrue);
    expect(route.transitionDuration, const Duration(milliseconds: 240));
    final atBudget = shownTexts(tester);
    // Nothing in the reveal keeps moving: the facts stay exactly as they
    // landed, one frame later.
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
    expect(shownTexts(tester), atBudget);
    expect(tester.takeException(), isNull);
  });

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

    testWidgets('states the pooled round timing with its 90% interval', (
      tester,
    ) async {
      await pumpSheet(
        tester,
        currentRound: 2,
        roundTimeline: const RoundTimeline(
          fromRound: 2,
          deaths: 6,
          censored: 3,
          medianDays: 4.3,
          lowDays: 2.1,
          highDays: 8.7,
        ),
      );

      // The lesson's own position, then the pool's answer: the median and
      // the interval, all in Persian digits.
      expect(find.textContaining('آخرین دور مرور: ۲'), findsOneWidget);
      expect(find.textContaining('حدود ۴ روز'), findsOneWidget);
      expect(find.textContaining('۹۰٪ موارد: ۲ تا ۹ روز'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a thin pool keeps its silence instead of a guess', (
      tester,
    ) async {
      await pumpSheet(
        tester,
        currentRound: 1,
        roundTimeline: const RoundTimeline(
          fromRound: 1,
          deaths: 2,
          censored: 0,
          medianDays: null,
          lowDays: null,
          highDays: null,
        ),
      );

      expect(find.textContaining('آخرین دور مرور: ۱'), findsOneWidget);
      expect(
        find.textContaining('هنوز فاصلهٔ قابل اعتمادی ثبت نشده'),
        findsOneWidget,
      );
      // And it never invents a number.
      expect(find.textContaining('حدود'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a lesson outside the chains leaves both facts out', (
      tester,
    ) async {
      await pumpSheet(tester);

      // No round record, no round question - the sheet keeps its original
      // shape (the scheduling copy belongs to the review tab).
      expect(find.textContaining('آخرین دور مرور'), findsNothing);
      expect(find.textContaining('فاصلهٔ معمول'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('states the predicted completion date', (
      tester,
    ) async {
      RoundTimeline step(int round, double median) => RoundTimeline(
            fromRound: round,
            deaths: 5,
            censored: 0,
            medianDays: median,
            lowDays: null,
            highDays: null,
          );

      await pumpSheet(
        tester,
        currentRound: 1,
        roundTimelines: {1: step(1, 3), 2: step(2, 4)},
        targetRounds: 3,
        now: DateTime(2026, 10, 23, 18),
      );

      // 3 + 4 days after 1405/08/01 (2026-10-23) is 1405/08/08. The date is
      // its own RTL run, so the label and the date are matched separately.
      expect(find.textContaining('تاریخ تقریبی اتمام'), findsOneWidget);
      expect(find.textContaining('۱۴۰۵/۰۸/۰۸'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the completion row survives doubled text scaling', (
      tester,
    ) async {
      // The row is a plain fact line, so it must wrap rather than clip when
      // Windows text scaling is doubled - the page's measured-height rule.
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await pumpSheet(
        tester,
        currentRound: 1,
        roundTimelines: {
          1: const RoundTimeline(
            fromRound: 1,
            deaths: 5,
            censored: 0,
            medianDays: 3,
            lowDays: null,
            highDays: null,
          ),
        },
        targetRounds: 2,
        now: DateTime(2026, 10, 23, 18),
      );

      expect(find.textContaining('تاریخ تقریبی اتمام'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a missing step leaves the completion date out', (
      tester,
    ) async {
      await pumpSheet(
        tester,
        currentRound: 1,
        roundTimelines: {
          1: const RoundTimeline(
            fromRound: 1,
            deaths: 5,
            censored: 0,
            medianDays: 3,
            lowDays: null,
            highDays: null,
          ),
        },
        targetRounds: 3,
        now: DateTime(2026, 10, 23, 18),
      );

      // Round 1 has a curve, round 2 does not - no half-summed date.
      expect(find.textContaining('تاریخ تقریبی اتمام'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a lesson already at its configured round has no date', (
      tester,
    ) async {
      await pumpSheet(
        tester,
        currentRound: 3,
        roundTimelines: {
          1: const RoundTimeline(
            fromRound: 1,
            deaths: 5,
            censored: 0,
            medianDays: 3,
            lowDays: null,
            highDays: null,
          ),
        },
        targetRounds: 3,
        now: DateTime(2026, 10, 23, 18),
      );

      expect(find.textContaining('تاریخ تقریبی اتمام'), findsNothing);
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
