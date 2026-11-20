import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/data/app_database.dart';
import 'package:study_review_tracker/data/lesson_repository.dart';
import 'package:study_review_tracker/data/review_repository.dart';
import 'package:study_review_tracker/models/lesson.dart';
import 'package:study_review_tracker/services/session_goal_preference_service.dart';
import 'package:study_review_tracker/view_models/active_review_view_model.dart';

void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late Lesson lesson;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    lesson = await LessonRepository(appDatabase.db).create('ریاضی', null, null);
  });

  tearDown(() async {
    await appDatabase.close();
  });

  ActiveReviewViewModel newViewModel() {
    final viewModel = ActiveReviewViewModel(
      reviewRepository: ReviewRepository(appDatabase.db),
    );
    addTearDown(viewModel.dispose);
    return viewModel;
  }

  test('starts at the default and loads the last chosen goal', () async {
    await const SessionGoalPreferenceService().saveMinutes(50);
    final viewModel = newViewModel();

    expect(viewModel.sessionGoal, const Duration(minutes: 25));

    await viewModel.loadSessionGoal();

    expect(viewModel.sessionGoal, const Duration(minutes: 50));
  });

  test('a new choice is persisted and survives a restart', () async {
    final first = newViewModel();
    expect(await first.setSessionGoalMinutes(15), isNull);
    expect(first.sessionGoal, const Duration(minutes: 15));

    final second = newViewModel();
    await second.loadSessionGoal();
    expect(second.sessionGoal, const Duration(minutes: 15));
  });

  test(
    'values outside the supported range are refused without a change',
    () async {
      final viewModel = newViewModel();

      expect(await viewModel.setSessionGoalMinutes(0), isNotNull);
      expect(await viewModel.setSessionGoalMinutes(601), isNotNull);
      expect(viewModel.sessionGoal, const Duration(minutes: 25));
      expect(
        await const SessionGoalPreferenceService().loadMinutes(),
        SessionGoalPreferenceService.defaultMinutes,
      );
    },
  );

  test('changing the goal never starts, pauses or stops the session', () async {
    final viewModel = newViewModel();
    viewModel
      ..setLesson(lesson)
      ..start();

    expect(viewModel.isRunning, isTrue);
    expect(await viewModel.setSessionGoalMinutes(15), isNull);

    expect(viewModel.isRunning, isTrue);
    expect(viewModel.isPaused, isFalse);
    expect(viewModel.sessionGoal, const Duration(minutes: 15));

    viewModel.cancel();
  });
}
