import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/features/statistics/services/statistics_service.dart';
import 'package:study_review_tracker/shared/utils/time_utils.dart';

/// The period boundaries here are what the "today / this week / this month"
/// cards report, and the week previously started on Monday in a Persian UI.
void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late LessonRepository lessons;
  late ReviewRepository reviews;
  late StatisticsService service;
  late int lessonId;

  setUp(() async {
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    lessons = LessonRepository(appDatabase.db);
    reviews = ReviewRepository(appDatabase.db);
    service = StatisticsService(lessons, reviews);
    lessonId = (await lessons.create('ریاضی', null, null)).lessonId!;
  });

  tearDown(() async {
    await appDatabase.close();
  });

  Future<void> addReview(DateTime start, {int minutes = 30}) {
    return reviews.create(
      lessonId,
      start,
      start.add(Duration(minutes: minutes)),
    );
  }

  test('the week runs Saturday to Friday', () async {
    // Wednesday 2026-08-26. The Iranian week containing it starts Saturday
    // 2026-08-22; a Monday-based week would start on 2026-08-24 and wrongly
    // exclude the Saturday and Sunday sessions.
    final wednesday = DateTime(2026, 8, 26, 12);
    expect(wednesday.weekday, DateTime.wednesday);

    await addReview(DateTime(2026, 8, 22, 10)); // Saturday - in the week
    await addReview(DateTime(2026, 8, 23, 10)); // Sunday - in the week
    await addReview(wednesday); // in the week
    await addReview(DateTime(2026, 8, 21, 10)); // Friday - previous week

    final stats = await service.getOverallStats(now: wednesday);

    expect(stats.thisWeek.reviewCount, 3);
    expect(stats.thisWeek.label, 'این هفته');
  });

  test('a Saturday belongs to the week it begins', () async {
    final saturday = DateTime(2026, 8, 29, 12);
    expect(saturday.weekday, DateTime.saturday);
    expect(startOfIranianWeek(saturday), localMidnight(saturday));

    await addReview(DateTime(2026, 8, 29, 9));
    await addReview(DateTime(2026, 8, 28, 9)); // Friday - previous week

    final stats = await service.getOverallStats(now: saturday);
    expect(stats.thisWeek.reviewCount, 1);
  });

  test('today covers local midnight to midnight', () async {
    final now = DateTime(2026, 8, 26, 12);

    await addReview(DateTime(2026, 8, 26, 0, 30)); // just after midnight
    await addReview(DateTime(2026, 8, 26, 23, 30)); // just before midnight
    await addReview(DateTime(2026, 8, 25, 23, 30)); // yesterday

    final stats = await service.getOverallStats(now: now);
    expect(stats.today.reviewCount, 2);
  });

  test('the month boundary rolls over in December', () async {
    final december = DateTime(2026, 12, 15, 12);

    await addReview(DateTime(2026, 12, 1, 9));
    await addReview(DateTime(2026, 12, 31, 22));
    await addReview(DateTime(2027, 1, 1, 1)); // next month

    final stats = await service.getOverallStats(now: december);
    expect(stats.thisMonth.reviewCount, 2);
  });

  test(
    'totals and the most-reviewed lesson come from the per-lesson data',
    () async {
      final physicsId = (await lessons.create('فیزیک', null, null)).lessonId!;
      await addReview(DateTime(2026, 8, 26, 9), minutes: 30);
      await addReview(DateTime(2026, 8, 26, 11), minutes: 30);
      await reviews.create(
        physicsId,
        DateTime(2026, 8, 26, 14),
        DateTime(2026, 8, 26, 14, 20),
      );

      final stats = await service.getOverallStats(
        now: DateTime(2026, 8, 26, 20),
      );

      expect(stats.totalLessons, 2);
      expect(stats.totalReviews, 3);
      expect(stats.totalSeconds, (30 + 30 + 20) * 60);
      expect(stats.mostReviewed?.name, 'ریاضی');
      expect(stats.averageSessionSeconds, closeTo((80 * 60) / 3, 0.01));
    },
  );

  test('supplied per-lesson data is reused rather than re-queried', () async {
    await addReview(DateTime(2026, 8, 26, 9));

    final perLesson = await reviews.getPerLessonStats();
    final allLessons = await lessons.getAll();

    // The view model already loads both; passing them in avoids repeating a
    // full scan of review_sessions on every refresh.
    final stats = await service.getOverallStats(
      perLesson: perLesson,
      lessons: allLessons,
      now: DateTime(2026, 8, 26, 20),
    );

    expect(stats.perLesson, same(perLesson));
    expect(stats.totalLessons, allLessons.length);
    expect(stats.totalReviews, 1);
  });

  test('an empty database reports zeros, not an error', () async {
    final stats = await service.getOverallStats(now: DateTime(2026, 8, 26, 12));

    expect(stats.totalReviews, 0);
    expect(stats.totalSeconds, 0);
    expect(stats.mostReviewed, isNull);
    expect(stats.averageSessionSeconds, 0);
    expect(stats.today.reviewCount, 0);
  });

  test('an archived lesson stays in the lifetime totals and the count',
      () async {
    final physicsId = (await lessons.create('فیزیک', null, null)).lessonId!;
    await addReview(DateTime(2026, 8, 26, 9), minutes: 30);
    await reviews.create(
      physicsId,
      DateTime(2026, 8, 26, 14),
      DateTime(2026, 8, 26, 14, 20),
    );
    await lessons.setArchived(physicsId, true);

    final stats = await service.getOverallStats(
      now: DateTime(2026, 8, 26, 20),
    );

    // Archiving promises "hidden from the active list, history kept", and the
    // statistics page is history: the lesson and its sessions must still be
    // here, and the count must match the rows it is summed from.
    expect(stats.totalLessons, 2);
    expect(stats.totalReviews, 2);
    expect(stats.totalSeconds, (30 + 20) * 60);
    expect(stats.perLesson, hasLength(2));
  });
}
