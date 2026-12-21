import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/core/platform/window_service.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/features/home/screens/home_screen.dart';
import 'package:study_review_tracker/features/review/services/active_review_draft_service.dart';

import 'support/home_shell_harness.dart';

/// The recovery prompt after a crash, for a draft whose lesson is no longer in
/// the active list.
///
/// Archiving a lesson hides it from that list but keeps every one of its
/// sessions - the promise the archive action makes. The prompt used to look the
/// draft's lesson up in the active list only, so a paused session on an archived
/// lesson was deleted without a word and the minutes studied were gone.
void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late LessonRepository lessons;
  late ReviewRepository reviews;

  setUp(() async {
    SharedPreferences.setMockInitialValues(const {});
    installDesktopWindowMocks();
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    lessons = LessonRepository(appDatabase.db);
    reviews = ReviewRepository(appDatabase.db);
  });

  tearDown(() async {
    WindowService.instance.confirmClose = null;
    await appDatabase.close();
  });

  /// Creates a lesson with a paused 15-minute draft, then lets the caller put
  /// the lesson into the state under test.
  Future<int> seedLessonAndDraft(String name) async {
    final lesson = await lessons.create(name, null, null);
    final lessonId = lesson.lessonId!;
    await const ActiveReviewDraftService().save(
      ActiveReviewDraft(
        lessonId: lessonId,
        title: '',
        countsAsReview: false,
        sourceSessionId: null,
        sessionStartedAt: DateTime(2026, 11, 20, 9),
        accumulatedSeconds: 900,
        isPaused: true,
        activeSegmentStartedAt: null,
        draftSavedAt: DateTime(2026, 11, 20, 9, 15),
      ),
    );
    return lessonId;
  }

  Future<void> pumpShell(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await pumpHomeShell(
      tester,
      appShell(
        Scaffold(
          body: HomeScreen(
            lessonRepository: lessons,
            reviewRepository: reviews,
            themeMode: ThemeMode.light,
            onCycleThemeMode: () {},
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('a draft on an archived lesson is offered, not discarded', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final lessonId = await seedLessonAndDraft('ریاضی');
      await lessons.setArchived(lessonId, true);
    });

    await pumpShell(tester);

    expect(find.text('بازیابی سشن ناتمام؟'), findsOneWidget);
    expect(find.textContaining('«ریاضی»'), findsOneWidget);
    // Nothing was thrown away while the question is open.
    final kept = await tester.runAsync(
      () => const ActiveReviewDraftService().load(),
    );
    expect(kept, isNotNull);
  });

  testWidgets('a draft whose lesson is deleted is dropped with a message', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final lessonId = await seedLessonAndDraft('فیزیک');
      await lessons.delete(lessonId);
    });

    await pumpShell(tester);

    expect(find.text('بازیابی سشن ناتمام؟'), findsNothing);
    expect(find.textContaining('دور انداخته شد'), findsOneWidget);
    final dropped = await tester.runAsync(
      () => const ActiveReviewDraftService().load(),
    );
    expect(dropped, isNull);
  });
}
