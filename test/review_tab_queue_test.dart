import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/features/review/models/daily_plan.dart';
import 'package:study_review_tracker/features/review/models/due_review.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/features/review/services/adaptive_memory_service.dart';
import 'package:study_review_tracker/features/review/services/review_schedule_service.dart';
import 'package:study_review_tracker/features/review/view_models/active_review_view_model.dart';
import 'package:study_review_tracker/features/review/widgets/review_tab.dart';

/// The queue is the app's core loop: an overdue debt stays visible beside
/// newer items, shows its interval and overdue age, and checking it off
/// hands the exact row (not a position) to the completion callback.
void main() {
  sqfliteFfiInit();

  String? selectedRetentionLabel(WidgetTester tester) {
    final selected = tester
        .widgetList<ChoiceChip>(find.byType(ChoiceChip))
        .where((chip) => chip.selected)
        .toList();
    if (selected.length != 1) return null;
    return (selected.single.label as Text).data;
  }

  late AppDatabase appDatabase;
  late Lesson lesson;
  late List<DueReview> plan;

  setUp(() async {
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    final lessons = LessonRepository(appDatabase.db);
    final reviews = ReviewRepository(appDatabase.db);
    lesson = await lessons.create('زیست‌شناسی', null, null);
    final lessonId = lesson.lessonId!;

    // Round 1, 20 days ago: 7-day seed -> 13 days overdue.
    final oldStart = DateTime.now().subtract(const Duration(days: 20));
    await reviews.create(
      lessonId,
      oldStart,
      oldStart.add(const Duration(minutes: 20)),
      countsAsReview: true,
    );
    // Round 2, yesterday: still upcoming.
    final newStart = DateTime.now().subtract(const Duration(days: 1));
    await reviews.create(
      lessonId,
      newStart,
      newStart.add(const Duration(minutes: 20)),
      countsAsReview: true,
    );

    plan = const ReviewScheduleService().buildSchedule(
      lessons: [lesson],
      sessions: await reviews.getFlaggedSessions(),
      intervalsDays: [7, 14, 45],
    );
    expect(plan, hasLength(2));
  });

  tearDown(() async {
    await appDatabase.close();
  });

  Future<void> pumpQueue(
    WidgetTester tester, {
    required void Function(DueReview review) onCompleted,
    void Function(int completedSessionId, int? sourceSessionId)? onUndone,
    DailyPlan? dailyPlan,
    List<DueReview>? scheduledReviews,
    Map<int, double> riskByLesson = const {},
    double targetRetention = 0.90,
    Future<String?> Function(double)? onTargetRetentionChanged,
    Future<String?> Function(List<int>)? onIntervalsChanged,
  }) async {
    final active = ActiveReviewViewModel(
      reviewRepository: ReviewRepository(appDatabase.db),
    );
    addTearDown(active.dispose);

    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    DueReview? completed;
    var liveTargetRetention = targetRetention;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => ReviewTab(
              viewModel: active,
              selectedLesson: lesson,
              scheduledReviews: scheduledReviews ?? plan,
              dailyPlan: dailyPlan,
              riskByLesson: riskByLesson,
              onDueReviewSelected: (_) {},
              onDueReviewStarted: (_) {},
              onReviewCompleted: (review) async {
                completed = review;
                onCompleted(review);
                return (error: null, completedSessionId: 99);
              },
              onReviewCompletionUndone: ({
                required completedSessionId,
                required sourceSessionId,
              }) async {
                onUndone?.call(completedSessionId, sourceSessionId);
                return null;
              },
              reviewIntervalsDays: const [7, 14, 45],
              onReviewIntervalsChanged: onIntervalsChanged ?? (_) async => null,
              targetRetention: liveTargetRetention,
              onTargetRetentionChanged: (value) async {
                final error = await (onTargetRetentionChanged ??
                    (_) async => null)(value);
                if (error == null) {
                  setState(() => liveTargetRetention = value);
                }
                return error;
              },
              dailyGoalMinutes: 30,
              onDailyGoalChanged: (_) async => null,
              overallStats: null,
              onStopped: () async {},
              onReviewDeleted: (_) async => null,
              onManualEntry: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(completed, isNull);
  }

  testWidgets('an overdue debt stays visible with its interval and age',
      (tester) async {
    await pumpQueue(tester, onCompleted: (_) {});

    // The overdue bucket is active by default and names the old debt.
    expect(find.text('عقب‌افتاده'), findsWidgets);
    expect(find.textContaining('فاصله'), findsWidgets);
    expect(find.textContaining('روز تأخیر'), findsOneWidget);

    // The newer item waits under its own tab instead of replacing the debt.
    await tester.ensureVisible(find.text('بعدی'));
    await tester.tap(find.text('بعدی'));
    await tester.pump();
    expect(find.textContaining('روز تأخیر'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the settings offer four retention presets and save the pick',
      (tester) async {
    double? changed;
    await pumpQueue(
      tester,
      onCompleted: (_) {},
      onTargetRetentionChanged: (value) async {
        changed = value;
        return null;
      },
    );

    await tester.ensureVisible(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.tap(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.pumpAndSettle();

    expect(find.text('هدف نگهداشت'), findsOneWidget);
    for (final label in ['۸۰٪', '۸۵٪', '۹۰٪', '۹۵٪']) {
      expect(find.text(label), findsOneWidget);
    }

    // The current target (90%) is the selected chip.
    expect(selectedRetentionLabel(tester), '۹۰٪');

    await tester.ensureVisible(find.text('۸۰٪'));
    await tester.tap(find.text('۸۰٪'));
    await tester.pumpAndSettle();

    expect(changed, 0.80);
    // A successful save moves the selection, so the chips and the saved
    // target cannot disagree.
    expect(selectedRetentionLabel(tester), '۸۰٪');
    expect(find.text('هدف نگهداشت با موفقیت ذخیره شد.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'the retention slider previews workload and saves a continuous target',
      (tester) async {
    double? changed;
    await pumpQueue(
      tester,
      onCompleted: (_) {},
      onTargetRetentionChanged: (value) async {
        changed = value;
        return null;
      },
    );

    await tester.ensureVisible(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.tap(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.pumpAndSettle();

    final sliderFinder = find.byType(Slider);
    expect(sliderFinder, findsOneWidget);
    expect(find.textContaining('مرور در روز'), findsWidgets);

    final initial = tester.widget<Slider>(sliderFinder);
    expect(initial.value, closeTo(0.90, 1e-9));
    initial.onChanged!(0.75);
    await tester.pump();

    expect(tester.widget<Slider>(sliderFinder).value, closeTo(0.75, 1e-9));
    expect(find.text('هدف: ۷۵٪'), findsOneWidget);

    tester.widget<Slider>(sliderFinder).onChangeEnd!(0.75);
    await tester.pumpAndSettle();

    expect(changed, 0.75);
    // A value between presets is legitimate now: no chip claims it, while
    // the target label and the saved preference both carry the exact value.
    expect(selectedRetentionLabel(tester), isNull);
    expect(find.text('هدف نگهداشت با موفقیت ذخیره شد.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the workload readout shows the delta and the fixed load',
      (tester) async {
    final now = DateTime.now();
    final rated = DueReview(
      lesson: lesson,
      dueAt: now.add(const Duration(days: 10)),
      lastReviewed: now,
      reviewCount: 1,
      intervalDays: 10,
      unclampedIntervalDays: 10,
      baseIntervalDays: 7,
      intervalSource: AdaptiveIntervalSource.rated,
    );
    final fixed = DueReview(
      lesson: lesson,
      dueAt: now.add(const Duration(days: 3)),
      lastReviewed: now,
      reviewCount: 1,
      intervalDays: 3,
      intervalSource: AdaptiveIntervalSource.baseInterval,
    );

    await pumpQueue(
      tester,
      onCompleted: (_) {},
      scheduledReviews: [rated, fixed],
    );
    await tester.ensureVisible(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.tap(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.pumpAndSettle();

    // At rest the readout already says which part of the load cannot move.
    expect(find.text('۱ مرور با فاصلهٔ پایه ثابت می‌ماند'), findsOneWidget);
    expect(find.textContaining('از هدف فعلی'), findsNothing);

    tester.widget<Slider>(find.byType(Slider)).onChanged!(0.95);
    await tester.pump();

    // The rated 10-day item moves to ~5 days; the fixed 3-day item stays.
    expect(find.text('۱ مرور بیشتر از هدف فعلی'), findsOneWidget);
    expect(find.text('۱ مرور با فاصلهٔ پایه ثابت می‌ماند'), findsOneWidget);

    tester.widget<Slider>(find.byType(Slider)).onChanged!(0.80);
    await tester.pump();

    // A moved target that cannot change the count says so instead of
    // leaving the user to wonder whether the preview is broken.
    expect(
      find.text('تغییر هدف شمار مرور این بازه را عوض نمی‌کند.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing the settings discards an unsaved retention preview',
      (tester) async {
    await pumpQueue(tester, onCompleted: (_) {});

    await tester.ensureVisible(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.tap(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.pumpAndSettle();

    final sliderFinder = find.byType(Slider);
    tester.widget<Slider>(sliderFinder).onChanged!(0.75);
    await tester.pump();
    expect(tester.widget<Slider>(sliderFinder).value, closeTo(0.75, 1e-9));

    await tester.ensureVisible(find.byTooltip('بستن تنظیمات مرور'));
    await tester.tap(find.byTooltip('بستن تنظیمات مرور'));
    await tester.pump();
    await tester.ensureVisible(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.tap(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.pumpAndSettle();

    // The preview was never saved; reopening must show the stored 90%, not
    // leave the slider claiming an unsaved 75%.
    expect(
      tester.widget<Slider>(find.byType(Slider)).value,
      closeTo(0.90, 1e-9),
    );
    expect(find.text('هدف: ۹۰٪'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed save keeps the old retention chip and shows the error',
      (tester) async {
    await pumpQueue(
      tester,
      onCompleted: (_) {},
      onTargetRetentionChanged: (value) async =>
          'ذخیرهٔ هدف نگهداشت ناموفق بود',
    );

    await tester.ensureVisible(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.tap(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.pumpAndSettle();
    expect(selectedRetentionLabel(tester), '۹۰٪');

    await tester.ensureVisible(find.text('۸۰٪'));
    await tester.tap(find.text('۸۰٪'));
    await tester.pumpAndSettle();

    // The preference is the source of truth: a refused save must not leave
    // the chip claiming a target the service never stored.
    expect(selectedRetentionLabel(tester), '۹۰٪');
    expect(find.text('ذخیرهٔ هدف نگهداشت ناموفق بود'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('checking off hands the exact row to the callback',
      (tester) async {
    DueReview? completed;
    int? undoneCompleted;
    int? undoneSource;
    await pumpQueue(
      tester,
      onCompleted: (review) => completed = review,
      onUndone: (completedSessionId, sourceSessionId) {
        undoneCompleted = completedSessionId;
        undoneSource = sourceSessionId;
      },
    );

    // The checkbox is directly hittable: no scrolling needed (past
    // attempts scrolled it out of view instead).
    final checkbox = find.byType(Checkbox).first;
    await tester.tap(checkbox);
    // The success snackbar slides in over ~250ms; settle so its undo action
    // is hittable instead of mid-animation below the fold.
    await tester.pumpAndSettle();

    // Round 1's session id - not a position, not the newer row.
    expect(completed?.sessionId, plan.first.sessionId);
    expect(completed?.reviewCount, 1);
    expect(find.textContaining('مرور ثبت شد'), findsOneWidget);

    // Undo offers the recorded id paired with the settled source.
    await tester.tap(find.text('بازگردانی'));
    await tester.pump();
    expect(undoneCompleted, 99);
    expect(undoneSource, plan.first.sessionId);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the daily plan line opens the plan sheet', (tester) async {
    final first = plan.first;
    final dailyPlan = DailyPlan(
      items: [
        DailyPlanItem(
          lessonId: lesson.lessonId!,
          lessonName: lesson.name,
          dueAt: first.dueAt,
          isOverdue: true,
          reason: '۱ روز عقب‌افتاده',
          estimatedMinutes: 10,
          review: first,
        ),
      ],
      totalMinutes: 10,
      tone: DailyPlanTone.normal,
    );
    await pumpQueue(tester, onCompleted: (_) {}, dailyPlan: dailyPlan);

    final line = find.textContaining('برنامهٔ امروز');
    expect(line, findsOneWidget);
    await tester.tap(line);
    await tester.pumpAndSettle();

    expect(find.text('شروع اولین مرور'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the empty queue offers the fallback lesson', (tester) async {
    final dailyPlan = DailyPlan(
      items: const [],
      totalMinutes: 15,
      tone: DailyPlanTone.normal,
      fallbackLessonId: lesson.lessonId,
      fallbackLessonName: lesson.name,
    );
    await pumpQueue(
      tester,
      onCompleted: (_) {},
      dailyPlan: dailyPlan,
      scheduledReviews: const [],
    );

    expect(find.textContaining('امروز مروری سررسید نشده'), findsOneWidget);
    expect(find.text('انتخاب درس'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a flagged lesson says why it sits in the queue', (
    tester,
  ) async {
    await pumpQueue(
      tester,
      onCompleted: (_) {},
      riskByLesson: {lesson.lessonId!: 1.0},
    );
    await tester.pump();

    expect(find.text('در آستانهٔ فراموشی'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a moderate reading reads differently from a critical one', (
    tester,
  ) async {
    await pumpQueue(
      tester,
      onCompleted: (_) {},
      riskByLesson: {lesson.lessonId!: 0.6},
    );
    await tester.pump();

    expect(find.text('در معرض فراموشی'), findsOneWidget);
    expect(find.text('در آستانهٔ فراموشی'), findsNothing);
  });

  testWidgets('no model reading adds no label', (tester) async {
    await pumpQueue(tester, onCompleted: (_) {});
    await tester.pump();

    expect(find.text('در آستانهٔ فراموشی'), findsNothing);
    expect(find.text('در معرض فراموشی'), findsNothing);
  });

  testWidgets('the interval boxes read Persian digits', (tester) async {
    List<int>? saved;
    await pumpQueue(
      tester,
      onCompleted: (_) {},
      onIntervalsChanged: (values) async {
        saved = values;
        return null;
      },
    );
    await tester.ensureVisible(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.tap(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'مرور ۱'), '۱۱');
    await tester.enterText(find.widgetWithText(TextField, 'مرور ۲'), '۲۱');
    await tester.enterText(find.widgetWithText(TextField, 'مرور ۳'), '۳۵');
    await tester.ensureVisible(find.text('ذخیرهٔ فاصله‌ها'));
    await tester.tap(find.text('ذخیرهٔ فاصله‌ها'));
    await tester.pumpAndSettle();

    expect(saved, [11, 21, 35]);
    expect(
      find.text('هر فاصله باید عددی بین ۱ تا ۳۶۵۰ روز باشد.'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the interval boxes read Arabic-Indic digits too',
      (tester) async {
    List<int>? saved;
    await pumpQueue(
      tester,
      onCompleted: (_) {},
      onIntervalsChanged: (values) async {
        saved = values;
        return null;
      },
    );
    await tester.ensureVisible(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.tap(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'مرور ۱'), '١١');
    await tester.enterText(find.widgetWithText(TextField, 'مرور ۲'), '٢١');
    await tester.enterText(find.widgetWithText(TextField, 'مرور ۳'), '٣٥');
    await tester.ensureVisible(find.text('ذخیرهٔ فاصله‌ها'));
    await tester.tap(find.text('ذخیرهٔ فاصله‌ها'));
    await tester.pumpAndSettle();

    expect(saved, [11, 21, 35]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an unreadable interval keeps the existing message', (
    tester,
  ) async {
    List<int>? saved;
    await pumpQueue(
      tester,
      onCompleted: (_) {},
      onIntervalsChanged: (values) async {
        saved = values;
        return null;
      },
    );
    await tester.ensureVisible(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.tap(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'مرور ۱'), '۰');
    await tester.enterText(find.widgetWithText(TextField, 'مرور ۲'), 'الف');
    await tester.ensureVisible(find.text('ذخیرهٔ فاصله‌ها'));
    await tester.tap(find.text('ذخیرهٔ فاصله‌ها'));
    await tester.pumpAndSettle();

    // A zero is parsed and then refused by the range rule; a letter is not a
    // number at all. Neither may become a silent zero.
    expect(saved, isNull);
    expect(
      find.text('هر فاصله باید عددی بین ۱ تا ۳۶۵۰ روز باشد.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a new step is seeded from the Persian number already typed', (
    tester,
  ) async {
    await pumpQueue(tester, onCompleted: (_) {});
    await tester.ensureVisible(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.tap(find.byTooltip('بازکردن تنظیمات مرور'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'مرور ۳'), '۶۰');
    await tester.tap(find.byTooltip('افزودن مرحله'));
    await tester.pump();

    final added = tester.widget<TextField>(
      find.widgetWithText(TextField, 'مرور ۴'),
    );
    expect(added.controller?.text, '60');
    expect(tester.takeException(), isNull);
  });
}
