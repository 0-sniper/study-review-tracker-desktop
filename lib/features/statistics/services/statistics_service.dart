import '../../lessons/data/lesson_repository.dart';
import '../../review/data/review_repository.dart';
import '../../../shared/models/lesson.dart';
import '../../../shared/models/statistics.dart';
import '../../../shared/utils/time_utils.dart';

/// Composes repository queries into the aggregated statistics the UI shows.
class StatisticsService {
  StatisticsService(this._lessonRepo, this._reviewRepo);

  final LessonRepository _lessonRepo;
  final ReviewRepository _reviewRepo;

  /// [perLesson] and [lessons] can be supplied by a caller that already loaded
  /// them, which avoids re-running the per-lesson aggregate - a full scan of
  /// review_sessions - twice per refresh.
  Future<OverallStats> getOverallStats({
    List<LessonStats>? perLesson,
    List<Lesson>? lessons,
    DateTime? now,
  }) async {
    final resolvedPerLesson =
        perLesson ?? await _reviewRepo.getPerLessonStats(includeArchived: true);
    final resolvedLessons =
        lessons ?? await _lessonRepo.getAll(includeArchived: true);
    // Count every lesson that either still exists or contributes a per-lesson
    // row. Archived lessons keep their sessions in the totals below, so
    // counting only the active list made the lesson figure - and the page's
    // empty state - disagree with the numbers printed beside it, and let a
    // single archived lesson hide the whole page.
    final countedLessonIds = <int>{
      for (final stats in resolvedPerLesson) stats.lessonId,
      for (final lesson in resolvedLessons)
        if (lesson.lessonId != null) lesson.lessonId!,
    };

    var totalReviews = 0;
    var totalSeconds = 0;
    var reviewSeconds = 0;
    LessonStats? mostReviewed;
    for (final s in resolvedPerLesson) {
      totalReviews += s.reviewCount;
      totalSeconds += s.totalSeconds;
      reviewSeconds += s.reviewSeconds;
      if (s.reviewCount > 0 && (mostReviewed == null)) {
        // perLesson is already sorted by review_count DESC, so the first
        // entry with reviews > 0 is the most-reviewed lesson.
        mostReviewed = s;
      }
    }

    final reference = now ?? DateTime.now();
    final todayStart = localMidnight(reference);
    final todayEnd = addLocalDays(todayStart, 1);

    // The UI is Persian/Iranian, where the calendar week starts on Saturday.
    final weekStart = startOfIranianWeek(todayStart);
    final weekEnd = addLocalDays(weekStart, 7);

    final monthStart = DateTime(reference.year, reference.month, 1);
    final monthEnd = DateTime(reference.year, reference.month + 1, 1);

    // OPTIMIZATION: Parallel period queries
    final results = await Future.wait([
      _reviewRepo.getPeriodSummary('امروز', todayStart, todayEnd),
      _reviewRepo.getPeriodSummary('این هفته', weekStart, weekEnd),
      _reviewRepo.getPeriodSummary('این ماه', monthStart, monthEnd),
    ]);

    return OverallStats(
      totalLessons: countedLessonIds.length,
      totalReviews: totalReviews,
      totalSeconds: totalSeconds,
      reviewSeconds: reviewSeconds,
      mostReviewed: mostReviewed,
      perLesson: resolvedPerLesson,
      today: results[0],
      thisWeek: results[1],
      thisMonth: results[2],
    );
  }
}
