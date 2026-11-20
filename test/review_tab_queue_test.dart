import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/data/app_database.dart';
import 'package:study_review_tracker/data/lesson_repository.dart';
import 'package:study_review_tracker/data/review_repository.dart';
import 'package:study_review_tracker/models/due_review.dart';
import 'package:study_review_tracker/models/lesson.dart';
import 'package:study_review_tracker/services/review_schedule_service.dart';
import 'package:study_review_tracker/view_models/active_review_view_model.dart';
import 'package:study_review_tracker/widgets/review_tab.dart';

/// The queue is the app's core loop: an overdue debt stays visible beside
/// newer items, shows its interval and overdue age, and checking it off
/// hands the exact row (not a position) to the completion callback.
void main() {
  sqfliteFfiInit();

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
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReviewTab(
            viewModel: active,
            selectedLesson: lesson,
            scheduledReviews: plan,
            onDueReviewSelected: (_) {},
            onDueReviewStarted: (_) {},
            onReviewCompleted: (review) async {
              completed = review;
              onCompleted(review);
              return (error: null, completedSessionId: 99);
            },
            onReviewCompletionUndone:
                ({
                  required completedSessionId,
                  required sourceSessionId,
                }) async {
                  onUndone?.call(completedSessionId, sourceSessionId);
                  return null;
                },
            reviewIntervalsDays: const [7, 14, 45],
            onReviewIntervalsChanged: (_) async => null,
            dailyGoalMinutes: 30,
            onDailyGoalChanged: (_) async => null,
            overallStats: null,
            onStopped: () async {},
            onReviewDeleted: (_) async => null,
            onManualEntry: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(completed, isNull);
  }

  testWidgets('an overdue debt stays visible with its interval and age', (
    tester,
  ) async {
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

  testWidgets('checking off hands the exact row to the callback', (
    tester,
  ) async {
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
}
