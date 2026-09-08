import 'package:flutter/foundation.dart';

import '../data/exceptions.dart';
import '../data/lesson_repository.dart';
import '../data/review_repository.dart';
import '../models/due_review.dart';
import '../models/lesson.dart';
import '../models/review_session.dart';
import '../models/statistics.dart';
import '../services/analytics_service.dart';
import '../services/daily_goal_service.dart';
import '../services/import_service.dart';
import '../services/review_schedule_preferences_service.dart';
import '../services/review_schedule_service.dart';
import '../services/statistics_service.dart';

/// The app-wide ViewModel: owns lessons, per-lesson stats, overall
/// statistics, and review history. A single refresh() reloads everything
/// together, so every tab stays in sync after any mutation - simpler than
/// coordinating several small ViewModels for an app this size.
class AppViewModel extends ChangeNotifier {
  AppViewModel({required this.lessonRepository, required this.reviewRepository})
      : statisticsService =
            StatisticsService(lessonRepository, reviewRepository),
        importService = ImportService(lessonRepository, reviewRepository);

  final LessonRepository lessonRepository;
  final ReviewRepository reviewRepository;
  final StatisticsService statisticsService;
  final AnalyticsService analyticsService = AnalyticsService();
  final DailyGoalService dailyGoalService = const DailyGoalService();
  final ReviewScheduleService reviewScheduleService =
      const ReviewScheduleService();
  final ReviewSchedulePreferencesService reviewSchedulePreferencesService =
      const ReviewSchedulePreferencesService();
  final ImportService importService;

  bool isLoading = true;
  String? loadError;

  List<Lesson> lessons = [];
  Map<int, LessonStats> statsByLessonId = {};
  int? selectedLessonId;

  OverallStats? overallStats;

  /// Oldest-first, last 28 days, for the activity heatmap and (as a
  /// trailing 7-day slice) the trend chart.
  List<DailyActivity> dailyActivity = [];
  AnalyticsInsights? analyticsInsights;
  List<DueReview> dueReviews = [];
  List<DueReview> scheduledReviews = [];
  List<int> reviewIntervalsDays = List<int>.from(
    ReviewSchedulePreferencesService.defaultIntervalsDays,
  );
  int dailyGoalMinutes = DailyGoalService.defaultMinutes;

  List<ReviewSession> historySessions = [];
  int? historyFilterLessonId;

  bool _disposed = false;
  int _refreshToken = 0;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// [refresh] is started fire-and-forget from several places (initState, the
  /// overlay command channel, mutation handlers), so it can still be in flight
  /// when the screen is torn down. Notifying a disposed ChangeNotifier throws.
  void _safeNotifyListeners() {
    if (_disposed) return;
    notifyListeners();
  }

  Lesson? get selectedLesson {
    final id = selectedLessonId;
    if (id == null) return null;
    for (final lesson in lessons) {
      if (lesson.lessonId == id) return lesson;
    }
    return null;
  }

  Future<void> refresh() async {
    // Concurrent refreshes would race on the field assignments below and a
    // slower one could overwrite fresher data, so only the newest wins.
    final token = ++_refreshToken;
    isLoading = true;
    _safeNotifyListeners();

    try {
      // Load every independent data source in parallel. lessons and
      // per-lesson stats are loaded once here and handed to
      // StatisticsService, which would otherwise re-run both - and
      // getPerLessonStats is a full scan of review_sessions.
      final filterLessonId = historyFilterLessonId;
      final results = await Future.wait([
        lessonRepository.getAll(),
        reviewRepository.getPerLessonStats(),
        reviewRepository.getAll(),
        reviewRepository.getDailyActivity(days: 28),
        dailyGoalService.loadMinutes(),
        reviewSchedulePreferencesService.loadIntervals(),
      ]);
      if (_disposed || token != _refreshToken) return;

      final loadedLessons = results[0] as List<Lesson>;
      final loadedPerLesson = results[1] as List<LessonStats>;
      final allSessions = results[2] as List<ReviewSession>;

      final loadedStats = await statisticsService.getOverallStats(
        perLesson: loadedPerLesson,
        lessons: loadedLessons,
      );
      if (_disposed || token != _refreshToken) return;

      lessons = loadedLessons;
      statsByLessonId = {
        for (final s in loadedPerLesson) s.lessonId: s,
      };
      overallStats = loadedStats;
      // The unfiltered history is already loaded, so filtering in memory
      // avoids a second full read of review_sessions.
      historySessions = filterLessonId == null
          ? allSessions
          : allSessions
              .where((session) => session.lessonId == filterLessonId)
              .toList();
      dailyActivity = results[3] as List<DailyActivity>;
      analyticsInsights = analyticsService.calculateInsights(
        sessions: allSessions,
        dailyActivity: dailyActivity,
        overallStats: loadedStats,
      );
      dailyGoalMinutes = results[4] as int;
      reviewIntervalsDays = reviewSchedulePreferencesService.sanitize(
        results[5] as List<int>,
      );
      scheduledReviews = reviewScheduleService.buildSchedule(
        lessons: lessons,
        sessions: allSessions,
        intervalsDays: reviewIntervalsDays,
      );
      dueReviews = scheduledReviews
          .where((review) => !review.dueAt.isAfter(DateTime.now()))
          .toList();

      if (selectedLessonId == null && lessons.isNotEmpty) {
        selectedLessonId = lessons.first.lessonId;
      } else if (selectedLessonId != null &&
          !lessons.any((l) => l.lessonId == selectedLessonId)) {
        selectedLessonId = lessons.isNotEmpty ? lessons.first.lessonId : null;
      }

      loadError = null;
    } catch (e) {
      if (_disposed || token != _refreshToken) return;
      loadError = 'بارگیری داده‌ها انجام نشد: $e';
    } finally {
      if (!_disposed && token == _refreshToken) {
        isLoading = false;
        _safeNotifyListeners();
      }
    }
  }

  void selectLesson(int? lessonId) {
    selectedLessonId = lessonId;
    _safeNotifyListeners();
  }

  Future<void> setReviewIntervals(List<int> intervalsDays) async {
    final safeIntervals = reviewSchedulePreferencesService.sanitize(
      intervalsDays,
    );
    await reviewSchedulePreferencesService.saveIntervals(safeIntervals);
    reviewIntervalsDays = safeIntervals;
    final allSessions = await reviewRepository.getAll();
    scheduledReviews = reviewScheduleService.buildSchedule(
      lessons: lessons,
      sessions: allSessions,
      intervalsDays: reviewIntervalsDays,
    );
    dueReviews = scheduledReviews
        .where((review) => !review.dueAt.isAfter(DateTime.now()))
        .toList();
    _safeNotifyListeners();
  }

  Future<void> setDailyGoalMinutes(int minutes) async {
    await dailyGoalService.saveMinutes(minutes);
    dailyGoalMinutes = minutes.clamp(
      DailyGoalService.minimumMinutes,
      DailyGoalService.maximumMinutes,
    );
    _safeNotifyListeners();
  }

  Future<void> setHistoryFilter(int? lessonId) async {
    historyFilterLessonId = lessonId;
    historySessions = await reviewRepository.getAll(lessonId: lessonId);
    _safeNotifyListeners();
  }

  /// Opens a file picker and imports the selected CSV, refreshing on
  /// success. Returns null if the user cancelled the picker. Throws
  /// ValidationException/RepositoryException on failure - callers catch
  /// these directly, same as the export actions already do.
  Future<ImportResult?> importCsv() async {
    final result = await importService.pickAndImportCsv();
    if (result != null) {
      await refresh();
    }
    return result;
  }

  /// Imports already-read CSV text with no file picker - used by
  /// auto-sync, which reads the file itself from a watched folder. Same
  /// merge-by-name and skip-duplicate-session guarantees as [importCsv],
  /// so it's always safe to call again on a file that hasn't changed.
  Future<ImportResult> importCsvContent(String csvText) async {
    final result = await importService.importCsv(csvText);
    await refresh();
    return result;
  }

  // Each mutation below returns null on success or a user-presentable error
  // message on failure, so widgets can show it directly with no try/catch.

  Future<String?> addLesson(
    String name,
    String? category,
    String? description,
  ) =>
      _guard(() async {
        await lessonRepository.create(name, category, description);
        await refresh();
      });

  Future<String?> updateLesson(
    int lessonId,
    String name,
    String? category,
    String? description,
  ) =>
      _guard(() async {
        await lessonRepository.update(lessonId, name, category, description);
        await refresh();
      });

  Future<String?> archiveLesson(int lessonId) => _guard(() async {
        await lessonRepository.setArchived(lessonId, true);
        await refresh();
      });

  Future<String?> deleteLesson(int lessonId) => _guard(() async {
        await lessonRepository.delete(lessonId);
        await refresh();
      });

  Future<String?> updateReviewSession(
    int sessionId,
    int lessonId,
    DateTime start,
    DateTime end, {
    required int durationSeconds,
    String? title,
  }) =>
      _guard(() async {
        await reviewRepository.update(
          sessionId,
          lessonId,
          start,
          end,
          durationSeconds: durationSeconds,
          notes: title?.trim().isEmpty ?? true ? null : title!.trim(),
        );
        await refresh();
      });

  Future<String?> deleteReviewSession(int sessionId) => _guard(() async {
        await reviewRepository.delete(sessionId);
        await refresh();
      });

  Future<String?> addManualReview(
    int lessonId,
    DateTime start,
    DateTime end, {
    String? notes,
  }) =>
      _guard(() async {
        await reviewRepository.create(
          lessonId,
          start,
          end,
          countsAsReview: false,
          notes: notes,
        );
        await refresh();
      });

  Future<String?> _guard(Future<void> Function() action) async {
    try {
      await action();
      return null;
    } on ValidationException catch (e) {
      return e.message;
    } on RepositoryException catch (e) {
      return e.message;
    } catch (e) {
      return 'انجام این کار با خطای غیرمنتظره روبه‌رو شد: $e';
    }
  }
}
