import '../data/lesson_repository.dart';
import '../data/review_repository.dart';
import '../models/statistics.dart';

/// Composes repository queries into the aggregated statistics the UI shows.
class StatisticsService {
  StatisticsService(this._lessonRepo, this._reviewRepo);

  final LessonRepository _lessonRepo;
  final ReviewRepository _reviewRepo;

  Future<OverallStats> getOverallStats() async {
    final perLesson = await _reviewRepo.getPerLessonStats();
    final lessons = await _lessonRepo.getAll();

    var totalReviews = 0;
    var totalSeconds = 0;
    LessonStats? mostReviewed;
    for (final s in perLesson) {
      totalReviews += s.reviewCount;
      totalSeconds += s.totalSeconds;
      if (s.reviewCount > 0 && (mostReviewed == null)) {
        // perLesson is already sorted by review_count DESC, so the first
        // entry with reviews > 0 is the most-reviewed lesson.
        mostReviewed = s;
      }
    }

    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final todayEnd = todayStart.add(const Duration(days: 1));

    // Calendar week starting Monday. DateTime.weekday is 1 (Mon) - 7 (Sun).
    final weekStart = todayStart.subtract(
      Duration(days: todayStart.weekday - 1),
    );
    final weekEnd = weekStart.add(const Duration(days: 7));

    final monthStart = DateTime(now.year, now.month, 1);
    final monthEnd = now.month == 12
        ? DateTime(now.year + 1, 1, 1)
        : DateTime(now.year, now.month + 1, 1);

    // OPTIMIZATION: Parallel period queries
    final results = await Future.wait([
      _reviewRepo.getPeriodSummary('Today', todayStart, todayEnd),
      _reviewRepo.getPeriodSummary('This week', weekStart, weekEnd),
      _reviewRepo.getPeriodSummary('This month', monthStart, monthEnd),
    ]);

    return OverallStats(
      totalLessons: lessons.length,
      totalReviews: totalReviews,
      totalSeconds: totalSeconds,
      mostReviewed: mostReviewed,
      perLesson: perLesson,
      today: results[0],
      thisWeek: results[1],
      thisMonth: results[2],
    );
  }
}
