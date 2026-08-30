import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/data/app_database.dart';
import 'package:study_review_tracker/data/lesson_repository.dart';
import 'package:study_review_tracker/data/review_repository.dart';
import 'package:study_review_tracker/view_models/app_view_model.dart';

/// `refresh()` is fired from many places, including fire-and-forget calls in
/// initState and the overlay IPC handler, so disposal and concurrency are the
/// interesting cases here.
void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late AppViewModel viewModel;

  setUp(() async {
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    viewModel = AppViewModel(
      lessonRepository: LessonRepository(appDatabase.db),
      reviewRepository: ReviewRepository(appDatabase.db),
    );
  });

  tearDown(() async {
    await appDatabase.close();
  });

  test('refresh loads lessons, stats, history, and the schedule', () async {
    final lessonId =
        (await viewModel.lessonRepository.create('ریاضی', null, null)).lessonId!;
    final start = DateTime.now().subtract(const Duration(hours: 2));
    await viewModel.reviewRepository.create(
      lessonId,
      start,
      start.add(const Duration(minutes: 30)),
      countsAsReview: true,
    );

    await viewModel.refresh();

    expect(viewModel.isLoading, isFalse);
    expect(viewModel.loadError, isNull);
    expect(viewModel.lessons, hasLength(1));
    expect(viewModel.statsByLessonId[lessonId]?.reviewCount, 1);
    expect(viewModel.historySessions, hasLength(1));
    expect(viewModel.overallStats?.totalReviews, 1);
    expect(viewModel.dailyActivity, hasLength(28));
    expect(viewModel.analyticsInsights, isNotNull);
    expect(viewModel.scheduledReviews, hasLength(1));
    // A lesson auto-selects so the review tab is immediately usable.
    expect(viewModel.selectedLessonId, lessonId);

    viewModel.dispose();
  });

  test('refresh after dispose does not throw', () async {
    // The overlay handler and initState both start refresh() without awaiting,
    // so it can still be running when the screen is torn down. Notifying a
    // disposed ChangeNotifier throws.
    final pending = viewModel.refresh();
    viewModel.dispose();

    await expectLater(pending, completes);
  });

  test('a stale concurrent refresh does not overwrite a newer one', () async {
    await viewModel.lessonRepository.create('ریاضی', null, null);
    final first = viewModel.refresh();
    await viewModel.lessonRepository.create('فیزیک', null, null);
    final second = viewModel.refresh();

    await Future.wait([first, second]);

    // The newest refresh wins, so the lesson added in between is present.
    expect(viewModel.lessons, hasLength(2));
    expect(viewModel.isLoading, isFalse);

    viewModel.dispose();
  });

  test('the history filter selects from the already-loaded sessions', () async {
    final mathId =
        (await viewModel.lessonRepository.create('ریاضی', null, null)).lessonId!;
    final physicsId = (await viewModel.lessonRepository
            .create('فیزیک', null, null))
        .lessonId!;
    final start = DateTime.now().subtract(const Duration(hours: 3));
    await viewModel.reviewRepository.create(
      mathId,
      start,
      start.add(const Duration(minutes: 20)),
    );
    await viewModel.reviewRepository.create(
      physicsId,
      start.add(const Duration(hours: 1)),
      start.add(const Duration(hours: 1, minutes: 20)),
    );

    viewModel.historyFilterLessonId = mathId;
    await viewModel.refresh();

    expect(viewModel.historySessions, hasLength(1));
    expect(viewModel.historySessions.single.lessonId, mathId);
    // Analytics still sees the full history, not the filtered view.
    expect(viewModel.overallStats?.totalReviews, 2);

    viewModel.dispose();
  });

  test('mutations report a Persian error rather than throwing', () async {
    await viewModel.refresh();
    await viewModel.lessonRepository.create('ریاضی', null, null);

    // A duplicate name violates the unique index.
    final error = await viewModel.addLesson('ریاضی', null, null);

    expect(error, isNotNull);
    expect(error, contains('ریاضی'));

    viewModel.dispose();
  });

  test('deleting the selected lesson moves the selection', () async {
    final firstId =
        (await viewModel.lessonRepository.create('الف', null, null)).lessonId!;
    await viewModel.lessonRepository.create('ب', null, null);
    await viewModel.refresh();
    expect(viewModel.selectedLessonId, firstId);

    final error = await viewModel.deleteLesson(firstId);

    expect(error, isNull);
    expect(viewModel.lessons, hasLength(1));
    expect(viewModel.selectedLessonId, isNot(firstId));

    viewModel.dispose();
  });

  test('an empty database leaves no selection and no error', () async {
    await viewModel.refresh();

    expect(viewModel.loadError, isNull);
    expect(viewModel.lessons, isEmpty);
    expect(viewModel.selectedLessonId, isNull);
    expect(viewModel.dueReviews, isEmpty);

    viewModel.dispose();
  });
}
