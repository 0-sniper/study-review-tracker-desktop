import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/features/review/models/daily_plan.dart';
import 'package:study_review_tracker/features/review/models/due_review.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/features/review/widgets/daily_plan_sheet.dart';

void main() {
  final now = DateTime(2026, 11, 6, 12);
  const lesson = Lesson(
    lessonId: 1,
    name: 'ریاضی',
    createdAt: '2026-01-01T00:00:00Z',
  );
  final review = DueReview(
    lesson: lesson,
    dueAt: now.subtract(const Duration(days: 2)),
    reviewCount: 1,
    sessionId: 10,
  );
  final plan = DailyPlan(
    items: [
      DailyPlanItem(
        lessonId: 1,
        lessonName: 'ریاضی',
        dueAt: review.dueAt,
        isOverdue: true,
        reason: '۲ روز عقب‌افتاده',
        estimatedMinutes: 10,
        review: review,
      ),
    ],
    totalMinutes: 10,
    tone: DailyPlanTone.normal,
  );

  Widget host(Widget child, {double width = 320}) => MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: Center(
                child: SizedBox(width: width, child: child),
              ),
            ),
          ),
        ),
      );

  testWidgets('the plan line stays inside its row at doubled text',
      (tester) async {
    await tester.pumpWidget(
      host(DailyPlanLine(plan: plan, onTap: () {})),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('برنامهٔ امروز'), findsOneWidget);
  });

  testWidgets('the plan line has one Persian accessibility label',
      (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      host(DailyPlanLine(plan: plan, onTap: () {})),
    );
    await tester.pump();

    expect(
      find.bySemanticsLabel(RegExp('برنامهٔ امروز')),
      findsOneWidget,
    );
    final node = tester.getSemantics(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            (widget.properties.label ?? '').startsWith('برنامهٔ امروز'),
      ),
    );
    expect(
      node.getSemanticsData().hasAction(SemanticsAction.tap),
      isTrue,
    );
    handle.dispose();
  });

  testWidgets('the sheet renders, scrolls, and starts the first review',
      (tester) async {
    DueReview? started;
    await tester.pumpWidget(
      host(
        DailyPlanSheet(
          plan: plan,
          onStartReview: (value) => started = value,
          onSelectLesson: (_) {},
        ),
        width: 520,
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('برنامهٔ امروز'), findsOneWidget);
    final startButton = find.text('شروع اولین مرور');
    expect(startButton, findsOneWidget);

    final texts = tester.widgetList<Text>(find.byType(Text));
    for (final text in texts) {
      final data = text.data;
      if (data == null) continue;
      expect(
        RegExp(r'[0-9]').hasMatch(data),
        isFalse,
        reason: 'Latin digit leaked into: $data',
      );
    }

    await tester.ensureVisible(startButton);
    await tester.tap(startButton);
    await tester.pump();

    expect(started, same(review));
  });

  testWidgets('the sheet names the reviews the cap left out', (tester) async {
    final truncated = DailyPlan(
      items: plan.items,
      totalMinutes: 10,
      tone: DailyPlanTone.normal,
      // Four due today, one listed: the cap must not end the list silently.
      dueReviewCount: 4,
    );
    await tester.pumpWidget(
      host(
        DailyPlanSheet(
          plan: truncated,
          onStartReview: (_) {},
          onSelectLesson: (_) {},
        ),
        width: 520,
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(
      find.textContaining('۳ مرور دیگر امروز سررسید است'),
      findsOneWidget,
    );
  });

  testWidgets('the fallback sheet offers the recommended lesson',
      (tester) async {
    const fallbackPlan = DailyPlan(
      items: [],
      totalMinutes: 15,
      tone: DailyPlanTone.light,
      fallbackLessonId: 2,
      fallbackLessonName: 'فیزیک',
      fallbackReason: 'کمترین حافظه',
    );
    int? selected;
    await tester.pumpWidget(
      host(
        DailyPlanSheet(
          plan: fallbackPlan,
          onStartReview: (_) {},
          onSelectLesson: (value) => selected = value,
        ),
        width: 520,
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    final selectButton = find.text('انتخاب درس پیشنهادی');
    expect(selectButton, findsOneWidget);
    expect(find.textContaining('بار امروز سبک است'), findsOneWidget);

    await tester.ensureVisible(selectButton);
    await tester.tap(selectButton);
    await tester.pump();

    expect(selected, 2);
  });
}
