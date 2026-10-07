import 'package:flutter/foundation.dart';

import '../data/exceptions.dart';
import '../data/lesson_repository.dart';
import '../data/review_repository.dart';
import '../models/due_review.dart';
import '../models/lesson.dart';
import '../models/review_session.dart';
import '../models/session_digest.dart';
import '../models/statistics.dart';
import '../services/adaptive_memory_service.dart';
import '../services/analytics_service.dart';
import '../services/daily_goal_service.dart';
import '../services/fsrs.dart';
import '../services/smart_recommender.dart';
import '../services/import_service.dart';
import '../services/review_schedule_preferences_service.dart';
import '../services/review_schedule_service.dart';
import '../services/statistics_service.dart';

/// The app-wide ViewModel: owns lessons, per-lesson stats, overall statistics,
/// the review plan, and one page of review history.
///
/// A single `refresh()` used to reload everything - including every session row
/// in the database - after every mutation, so saving one session cost a full
/// table scan plus an object per row plus an analytics pass over all of them.
/// The reload is now split: [refreshAggregates] for the figures and the plan,
/// [refreshHistory] for the visible page. Callers that changed only one of the
/// two reload only that one.
class AppViewModel extends ChangeNotifier {
  AppViewModel({
    required this.lessonRepository,
    required this.reviewRepository,
    DateTime Function()? clock,
  })  : clock = clock ?? DateTime.now,
        statisticsService =
            StatisticsService(lessonRepository, reviewRepository),
        importService = ImportService(lessonRepository, reviewRepository);

  /// Wall-clock source, injectable so tests freeze "today" instead of racing
  /// midnight. Production passes nothing and gets [DateTime.now].
  final DateTime Function() clock;

  DateTime _now() => clock();

  /// Rows fetched per history page. Large enough that most users never page,
  /// small enough that the table stays cheap to build.
  static const int historyPageSize = 100;

  /// Wall-clock minutes credited for one queue check-off ("انجام شد").
  /// The tick records a real flagged session so the next review is scheduled
  /// from the configured intervals; 15 minutes keeps it visible in the
  /// study/review split without dwarfing timed sessions.
  static const int quickReviewMinutes = 15;

  final LessonRepository lessonRepository;
  final ReviewRepository reviewRepository;
  final StatisticsService statisticsService;
  final AnalyticsService analyticsService = AnalyticsService();
  final DailyGoalService dailyGoalService = const DailyGoalService();

  /// Shared FSRS config: one canonical instance drives both the review queue
  /// (via [reviewScheduleService]) and the analytics insights, so the plan
  /// and the recommendations can never disagree about memory state.
  final FSRS fsrs = const FSRS();
  final ReviewScheduleService reviewScheduleService =
      const ReviewScheduleService(
    adaptiveMemoryService: AdaptiveMemoryService(fsrs: FSRS()),
  );

  /// Ranking persona for smart recommendations. Balanced until a settings UI
  /// lets the user pick their own.
  StudyPersona studyPersona = StudyPersona.balanced;
  final ReviewSchedulePreferencesService reviewSchedulePreferencesService =
      const ReviewSchedulePreferencesService();
  final ImportService importService;

  bool isLoading = true;
  bool isHistoryLoading = false;
  String? loadError;

  List<Lesson> lessons = [];
  Map<int, LessonStats> statsByLessonId = {};
  int? selectedLessonId;

  OverallStats? overallStats;

  /// Oldest-first, last 90 days. The statistics dashboard scopes this to the
  /// window the reader picks (the heatmap slices the last 28 days out) and
  /// compares the current month against the one before it.
  List<DailyActivity> dailyActivity = [];
  AnalyticsInsights? analyticsInsights;

  /// Every session's lesson, local start, and duration - kept (not just
  /// consumed by the insights pass) so the hourly chart can bucket in
  /// memory without another database query.
  List<SessionDigest> sessionDigests = [];
  List<DueReview> dueReviews = [];
  List<DueReview> scheduledReviews = [];
  List<int> reviewIntervalsDays = List<int>.from(
    ReviewSchedulePreferencesService.defaultIntervalsDays,
  );
  int dailyGoalMinutes = DailyGoalService.defaultMinutes;

  // --- History (paged, filtered, sorted in SQL) ---

  List<ReviewSession> historySessions = [];
  int historyTotal = 0;
  int historyPage = 0;
  int? historyFilterLessonId;
  String historyQuery = '';
  DateTime? historyFrom;
  DateTime? historyTo;
  SessionSort historySort = SessionSort.startTime;
  bool historyAscending = false;

  int get historyPageCount {
    if (historyTotal <= 0) return 1;
    return ((historyTotal - 1) ~/ historyPageSize) + 1;
  }

  bool get hasHistoryFilters =>
      historyFilterLessonId != null ||
      historyQuery.trim().isNotEmpty ||
      historyFrom != null ||
      historyTo != null;

  bool _disposed = false;
  int _aggregateToken = 0;
  int _historyToken = 0;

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

  /// Everything. Startup, import, and applied sync only.
  Future<void> refresh() async {
    await Future.wait([refreshAggregates(), refreshHistory()]);
  }

  /// Lessons, statistics, the heatmap, insights, and the review plan - but not
  /// the history page.
  Future<void> refreshAggregates() async {
    // Concurrent refreshes would race on the field assignments below and a
    // slower one could overwrite fresher data, so only the newest wins.
    final token = ++_aggregateToken;
    isLoading = true;
    _safeNotifyListeners();

    try {
      // Every independent source in parallel. Note what is *not* here any
      // more: a full `getAll()` of the session table. The plan needs only
      // flagged sessions and analytics needs only a lightweight digest per
      // session, not the full row.
      final results = await Future.wait([
        lessonRepository.getAll(),
        reviewRepository.getPerLessonStats(),
        // 90 days, not 28: the statistics dashboard can be scoped to a
        // 3-month window and the month-to-date comparison needs a full
        // month behind it. One indexed query either way - the heatmap
        // slices the last 28 days back out.
        //
        // `now` is passed so the buckets follow this view model's clock
        // rather than DateTime.now(). Without it the "today" column would
        // come from the wall clock while every other figure in the same
        // refresh came from [clock] - a split brain on the one boundary the
        // whole page is built around.
        reviewRepository.getDailyActivity(days: 90, now: _now()),
        reviewRepository.getFlaggedSessions(),
        reviewRepository.getSessionDigests(),
        dailyGoalService.loadMinutes(),
        reviewSchedulePreferencesService.loadIntervals(),
      ]);
      if (_disposed || token != _aggregateToken) return;

      final loadedLessons = results[0] as List<Lesson>;
      final loadedPerLesson = results[1] as List<LessonStats>;
      final loadedActivity = results[2] as List<DailyActivity>;
      final flaggedSessions = results[3] as List<ReviewSession>;
      final digests = results[4] as List<SessionDigest>;

      final loadedStats = await statisticsService.getOverallStats(
        perLesson: loadedPerLesson,
        lessons: loadedLessons,
        now: _now(),
      );
      if (_disposed || token != _aggregateToken) return;

      lessons = loadedLessons;
      statsByLessonId = {
        for (final stats in loadedPerLesson) stats.lessonId: stats,
      };
      overallStats = loadedStats;
      dailyActivity = loadedActivity;
      sessionDigests = digests;
      dailyGoalMinutes = results[5] as int;
      reviewIntervalsDays = reviewSchedulePreferencesService.sanitize(
        results[6] as List<int>,
      );
      analyticsInsights = analyticsService.calculateInsights(
        sessions: digests,
        dailyActivity: loadedActivity,
        overallStats: loadedStats,
        lessons: loadedLessons,
        now: _now(),
        baseIntervalsDays: reviewIntervalsDays,
        fsrs: fsrs,
        adaptiveMemory: AdaptiveMemoryService(fsrs: fsrs),
        // The same graded sessions the review queue schedules from: without
        // them the retention estimate cannot use FSRS.
        ratedSessions: flaggedSessions,
        persona: studyPersona,
        dailyGoalMinutes: dailyGoalMinutes,
      );
      _rebuildSchedule(flaggedSessions);

      if (selectedLessonId == null && lessons.isNotEmpty) {
        selectedLessonId = lessons.first.lessonId;
      } else if (selectedLessonId != null &&
          !lessons.any((lesson) => lesson.lessonId == selectedLessonId)) {
        selectedLessonId = lessons.isNotEmpty ? lessons.first.lessonId : null;
      }

      loadError = null;
    } catch (e) {
      if (_disposed || token != _aggregateToken) return;
      loadError = 'بارگیری داده‌ها انجام نشد: $e';
    } finally {
      if (!_disposed && token == _aggregateToken) {
        isLoading = false;
        _safeNotifyListeners();
      }
    }
  }

  /// Reloads only the visible history page and its total count.
  Future<void> refreshHistory() async {
    final token = ++_historyToken;
    isHistoryLoading = true;
    _safeNotifyListeners();

    try {
      final total = await reviewRepository.countSessions(
        lessonId: historyFilterLessonId,
        query: historyQuery,
        from: historyFrom,
        to: historyTo,
      );
      if (_disposed || token != _historyToken) return;

      // A filter change can leave the current page past the end of the result
      // set; clamp before fetching rather than showing an empty page.
      final pageCount = total <= 0 ? 1 : ((total - 1) ~/ historyPageSize) + 1;
      final page = historyPage.clamp(0, pageCount - 1);

      final sessions = await reviewRepository.getPage(
        limit: historyPageSize,
        offset: page * historyPageSize,
        lessonId: historyFilterLessonId,
        query: historyQuery,
        from: historyFrom,
        to: historyTo,
        sort: historySort,
        ascending: historyAscending,
      );
      if (_disposed || token != _historyToken) return;

      historyTotal = total;
      historyPage = page;
      historySessions = sessions;
      loadError = null;
    } catch (e) {
      if (_disposed || token != _historyToken) return;
      loadError = 'بارگیری تاریخچه انجام نشد: $e';
    } finally {
      if (!_disposed && token == _historyToken) {
        isHistoryLoading = false;
        _safeNotifyListeners();
      }
    }
  }

  void _rebuildSchedule(List<ReviewSession> flaggedSessions) {
    scheduledReviews = reviewScheduleService.buildSchedule(
      lessons: lessons,
      sessions: flaggedSessions,
      intervalsDays: reviewIntervalsDays,
    );
    // Single overdue predicate - dueItems owns the boundary definition.
    dueReviews = reviewScheduleService.dueItems(
      schedule: scheduledReviews,
      now: _now(),
    );
  }

  void selectLesson(int? lessonId) {
    selectedLessonId = lessonId;
    _safeNotifyListeners();
  }

  /// Returns null on success so preference IO failures (SharedPreferences)
  /// surface as a message instead of an unhandled dialog future.
  Future<String?> setReviewIntervals(List<int> intervalsDays) async {
    try {
      final safeIntervals = reviewSchedulePreferencesService.sanitize(
        intervalsDays,
      );
      await reviewSchedulePreferencesService.saveIntervals(safeIntervals);
      reviewIntervalsDays = safeIntervals;
      _rebuildSchedule(await reviewRepository.getFlaggedSessions());
      _safeNotifyListeners();
      return null;
    } catch (e) {
      return 'ذخیرهٔ برنامهٔ مرور ناموفق بود: $e';
    }
  }

  /// Same contract as [setReviewIntervals].
  Future<String?> setDailyGoalMinutes(int minutes) async {
    try {
      await dailyGoalService.saveMinutes(minutes);
      dailyGoalMinutes = minutes.clamp(
        DailyGoalService.minimumMinutes,
        DailyGoalService.maximumMinutes,
      );
      _safeNotifyListeners();
      return null;
    } catch (e) {
      return 'ذخیرهٔ هدف روزانه ناموفق بود: $e';
    }
  }

  // --- History controls. Each resets to the first page, because staying on
  // page 7 of a result set the user just narrowed is never what they meant. ---

  Future<void> setHistoryFilter(int? lessonId) async {
    historyFilterLessonId = lessonId;
    historyPage = 0;
    await refreshHistory();
  }

  Future<void> setHistoryQuery(String query) async {
    if (query == historyQuery) return;
    historyQuery = query;
    historyPage = 0;
    await refreshHistory();
  }

  Future<void> setHistoryDateRange(DateTime? from, DateTime? to) async {
    historyFrom = from;
    historyTo = to;
    historyPage = 0;
    await refreshHistory();
  }

  Future<void> setHistorySort(SessionSort sort, bool ascending) async {
    historySort = sort;
    historyAscending = ascending;
    historyPage = 0;
    await refreshHistory();
  }

  Future<void> setHistoryPage(int page) async {
    final clamped = page.clamp(0, historyPageCount - 1);
    if (clamped == historyPage) return;
    historyPage = clamped;
    await refreshHistory();
  }

  Future<void> clearHistoryFilters() async {
    historyFilterLessonId = null;
    historyQuery = '';
    historyFrom = null;
    historyTo = null;
    historyPage = 0;
    await refreshHistory();
  }

  /// Opens a file picker and imports the selected CSV, refreshing on success.
  /// Returns null if the user cancelled the picker. Throws
  /// ValidationException/RepositoryException on failure - callers catch these
  /// directly, same as the export actions already do.
  Future<ImportResult?> importCsv({bool countsAsReview = false}) async {
    final result = await importService.pickAndImportCsv(
      countsAsReview: countsAsReview,
    );
    if (result != null) {
      await refresh();
    }
    return result;
  }

  /// Imports already-read CSV text with no file picker - used by auto-sync,
  /// which reads the file itself from a watched folder. Same merge-by-name and
  /// skip-duplicate-session guarantees as [importCsv], so it is always safe to
  /// call again on a file that has not changed.
  Future<ImportResult> importCsvContent(String csvText) async {
    final result = await importService.importCsv(csvText);
    await refresh();
    return result;
  }

  // Each mutation below returns null on success or a user-presentable error
  // message on failure, so widgets can show it directly with no try/catch.

  /// Records or clears the post-session self-rating and rebuilds the review
  /// plan so the lesson's next interval reflects it immediately.
  Future<String?> rateReview(int sessionId, int? quality) => _guard(() async {
        await reviewRepository.setQuality(sessionId, quality);
        await refreshAggregates();
      });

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
    bool? countsAsReview,
  }) =>
      _guard(() async {
        await reviewRepository.update(
          sessionId,
          lessonId,
          start,
          end,
          durationSeconds: durationSeconds,
          notes: title?.trim().isEmpty ?? true ? null : title!.trim(),
          countsAsReview: countsAsReview,
        );
        await refresh();
      });

  Future<String?> deleteReviewSession(int sessionId) => _guard(() async {
        await reviewRepository.delete(sessionId);
        await refresh();
      });

  /// Removes one lesson's row from the review queue WITHOUT deleting its
  /// history: unflags the anchor session so the plan drops the item while
  /// the row stays in history and statistics. This is what the queue's
  /// "remove" menu means - unlike [deleteReviewSession], which erases.
  Future<String?> removeQueuedReview(int sessionId) => _guard(() async {
        await reviewRepository.setCountsAsReview(
          [sessionId],
          countsAsReview: false,
        );
        await refresh();
      });

  Future<String?> addManualReview(
    int lessonId,
    DateTime start,
    DateTime end, {
    String? notes,
    bool countsAsReview = false,
  }) =>
      _guard(() async {
        await reviewRepository.create(
          lessonId,
          start,
          end,
          countsAsReview: countsAsReview,
          notes: notes,
        );
        await refresh();
      });

  /// Bulk action behind the history table's selection mode. This is how
  /// imported history and rows the v5/v7 migrations reset ever reach the
  /// review plan.
  Future<String?> markSessionsAsReview(
    Iterable<int> sessionIds, {
    required bool countsAsReview,
  }) =>
      _guard(() async {
        await reviewRepository.setCountsAsReview(
          sessionIds,
          countsAsReview: countsAsReview,
        );
        await refresh();
      });

  /// Checks off one due queue item ("انجام شد"): settles that exact debt and
  /// opens the next chain link. The new flagged session carries round
  /// r+1 - never a positional guess - so the next item always follows the
  /// configured schedule (a round-1 review checked off schedules round 2,
  /// not whatever the lesson's total count happens to be).
  ///
  /// Both writes happen in one repository transaction: create-then-unflag
  /// can neither duplicate (both flagged) nor lose (neither flagged) the
  /// item, no matter how the taps interleave.
  ///
  /// Returns the new session id for undo; [undoCompleteQueuedReview] deletes
  /// it again and re-flags the source session.
  Future<({String? error, int? completedSessionId})> completeQueuedReview(
    DueReview review,
  ) async {
    final lessonId = review.lesson.lessonId;
    if (lessonId == null) {
      return (error: 'درس این مرور مشخص نیست.', completedSessionId: null);
    }
    final sourceId = review.sessionId;
    if (sourceId == null) {
      return (error: 'مرور موردنظر پیدا نشد.', completedSessionId: null);
    }
    try {
      final end = _now().toUtc();
      final created = await reviewRepository.recordCompletion(
        lessonId: lessonId,
        startTime: end.subtract(
          const Duration(minutes: quickReviewMinutes),
        ),
        endTime: end,
        durationSeconds: quickReviewMinutes * 60,
        nextRound: review.reviewCount + 1,
        sourceSessionId: sourceId,
        notes:
            review.title?.trim().isEmpty ?? true ? null : review.title!.trim(),
      );
      await refresh();
      return (error: null, completedSessionId: created.sessionId);
    } on ValidationException catch (e) {
      return (error: e.message, completedSessionId: null);
    } on RepositoryException catch (e) {
      return (error: e.message, completedSessionId: null);
    } catch (e) {
      return (
        error: 'انجام این کار با خطای غیرمنتظره روبه‌رو شد: $e',
        completedSessionId: null,
      );
    }
  }

  /// Reverts [completeQueuedReview] atomically: tombstones the recorded
  /// session and re-flags the source, restoring the exact pre-tap chain
  /// state (same round, same due date). Without a source (a row recorded
  /// outside the queue) it simply deletes the recorded session.
  Future<String?> undoCompleteQueuedReview({
    required int completedSessionId,
    required int? sourceSessionId,
  }) =>
      _guard(() async {
        if (sourceSessionId == null) {
          await reviewRepository.delete(completedSessionId);
        } else {
          await reviewRepository.revertCompletion(
            completedSessionId: completedSessionId,
            sourceSessionId: sourceSessionId,
          );
        }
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
