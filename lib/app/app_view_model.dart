import 'package:flutter/foundation.dart';

import '../core/logging/app_logger.dart';
import '../core/text/fa_search.dart';
import '../shared/data/exceptions.dart';
import '../features/lessons/data/lesson_repository.dart';
import '../features/review/data/review_repository.dart';
import '../features/review/models/daily_plan.dart';
import '../features/review/models/due_review.dart';
import '../shared/models/lesson.dart';
import '../shared/models/review_session.dart';
import '../shared/models/session_digest.dart';
import '../shared/models/statistics.dart';
import '../features/review/services/adaptive_memory_service.dart';
import '../features/statistics/services/analytics_service.dart';
import '../features/review/services/daily_goal_service.dart';
import '../features/review/services/daily_plan_service.dart';
import '../features/review/services/fsrs.dart';
import '../features/review/services/fsrs_optimizer.dart';
import '../features/statistics/services/smart_recommender.dart';
import '../features/settings/services/study_persona_preference_service.dart';
import '../features/data_management/services/import_service.dart';
import '../features/review/services/queue_risk_order.dart';
import '../features/review/services/review_schedule_preferences_service.dart';
import '../features/review/services/review_schedule_service.dart';
import '../features/statistics/services/statistics_service.dart';
import '../features/statistics/models/recommendation_acceptance.dart';
import '../features/statistics/services/recommendation_event_service.dart';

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
    this.fsrsOptimizer = const FsrsOptimizer(),
  })  : clock = clock ?? DateTime.now,
        statisticsService =
            StatisticsService(lessonRepository, reviewRepository),
        importService = ImportService(lessonRepository, reviewRepository),
        recommendationEventService = RecommendationEventService(
          db: reviewRepository.db,
          clock: clock,
        );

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
  final DailyPlanService dailyPlanService = const DailyPlanService();

  /// The local recommendation-event log: records shown/started/completed/
  /// dismissed lifecycles and reports acceptance against shown exposures.
  final RecommendationEventService recommendationEventService;

  /// Lessons whose top suggestion the learner dismissed today. Loaded with
  /// each aggregates refresh and updated by [dismissRecommendation], so the
  /// top pick and the daily-plan fallback stay hidden for the local day.
  Set<int> dismissedRecommendationLessonIds = const <int>{};

  /// Per-lesson `[0, 1]` dismiss penalties from the local recommendation log,
  /// loaded before each insights pass and handed to the smart recommender.
  /// Empty while logging is off, so an opt-out also stops the ranking from
  /// reading the old rows.
  Map<int, double> recommendationFeedbackPenalties = const <int, double>{};

  /// Shared FSRS config: one canonical instance drives both the review queue
  /// (via [reviewScheduleService]) and the analytics insights, so the plan
  /// and the recommendations can never disagree about memory state.
  ///
  /// Rebuilt from [memoryCalibration] when the user's own graded reviews
  /// justify personal parameters; the published FSRS defaults otherwise.
  FSRS get fsrs => _fsrs;
  FSRS _fsrs = const FSRS();

  /// Lessons whose own history earned its own fitted curve, keyed by lesson
  /// id - the same map the installed [reviewScheduleService] runs. Every
  /// consumer that replays memory state (analytics, the recommender, the
  /// queue) reads this one map, so a lesson cannot run one model in the plan
  /// and another in the "at risk" answer.
  Map<int, FSRS> get fsrsByLesson => _fsrsByLesson;
  Map<int, FSRS> _fsrsByLesson = const {};

  /// Whether any memory model the user's own history verified is running:
  /// the aggregate fit, or at least one lesson's own curve. The review
  /// queue's in-class risk order is gated on this - a lesson that owns a
  /// verified curve already schedules from it, so the order may trust the
  /// same map even when the pooled history did not clear the gate.
  bool get hasPersonalizedMemory =>
      (memoryCalibration?.personalized ?? false) || _fsrsByLesson.isNotEmpty;

  ReviewScheduleService get reviewScheduleService => _reviewScheduleService;
  ReviewScheduleService _reviewScheduleService = const ReviewScheduleService(
    adaptiveMemoryService: AdaptiveMemoryService(fsrs: FSRS()),
  );

  /// Fits the memory model to this user's own recorded grades - see
  /// [FsrsOptimizer]. Pure and deterministic, so where it runs does not
  /// change what it returns; the refresh runs it off the UI isolate via
  /// [fitMemoryModelOffThread].
  ///
  /// The default is the product activation floor. The seam exists so a test
  /// can observe the per-lesson installation below that floor with a lower
  /// gate; production never passes anything else.
  final FsrsOptimizer fsrsOptimizer;

  /// The latest calibration attempt: what the scheduler and the analytics
  /// pass are running on, and the evidence for it (or the reason the
  /// published parameters were kept). Null until the first aggregates load
  /// completes.
  FsrsCalibration? memoryCalibration;

  /// The graded history [memoryCalibration] was fitted to, as the exact
  /// signature of [gradedHistorySignature]. A `String`, not a hash: a
  /// colliding hash would silently keep a stale fit.
  String? _calibrationSignature;

  /// Ranking persona for smart recommendations. Loaded from the persisted
  /// preference on every aggregates refresh (the choice survives restarts)
  /// and changeable by hand from the three-dot menu - the measurement of the
  /// same page ([StudyArchetype]) shows its behaviour-reading as a hint
  /// there, but never overrides this choice on its own. (`StudyArchetype`
  /// is documented where it is served, from `study_archetype_service.dart`.)
  StudyPersona studyPersona = StudyPersona.balanced;
  final ReviewSchedulePreferencesService reviewSchedulePreferencesService =
      const ReviewSchedulePreferencesService();
  final StudyPersonaPreferenceService studyPersonaPreferenceService =
      const StudyPersonaPreferenceService();
  final ImportService importService;

  bool isLoading = true;
  bool isHistoryLoading = false;
  String? loadError;

  /// Active lessons: the sidebar, the queue and the daily plan read this.
  List<Lesson> lessons = [];

  /// Archived lessons. They are hidden from the active lists but keep their
  /// history, so the statistics page needs them to attribute the sessions it
  /// already counts in its window totals.
  List<Lesson> archivedLessons = [];
  Map<int, LessonStats> statsByLessonId = {};
  int? selectedLessonId;

  OverallStats? overallStats;

  /// Oldest-first, last 90 days. The statistics dashboard scopes this to the
  /// window the reader picks (the heatmap slices the last 28 days out) and
  /// compares the current month against the one before it.
  List<DailyActivity> dailyActivity = [];
  AnalyticsInsights? analyticsInsights;

  /// Today's composed plan: the due queue budgeted against the daily goal,
  /// with the burnout/anomaly tone and the smart-recommendation fallback.
  DailyPlan? dailyPlan;

  /// Every session's lesson, local start, and duration - kept (not just
  /// consumed by the insights pass) so the hourly chart can bucket in
  /// memory without another database query.
  List<SessionDigest> sessionDigests = [];

  /// The graded (flagged) sessions the last aggregates refresh consumed,
  /// kept so the statistics tab can answer per-lesson round questions
  /// (Kaplan-Meier completion timing) from the same rows without another
  /// query. Replaced on every refresh and used only for reading, so holding
  /// them costs no more than the fetch the refresh already did.
  List<ReviewSession> recentFlaggedSessions = [];
  List<DueReview> dueReviews = [];
  List<DueReview> scheduledReviews = [];

  /// The ranking's per-lesson forgetting score from the last insights pass,
  /// reused by the queue's in-class order ([riskOrderSchedule]) so the page's
  /// "at risk" answer and the queue order are one computation. Empty until
  /// the first aggregates load (or when the pass produced nothing), which is
  /// also the silent state for the reorder.
  Map<int, double> _forgettingRiskByLesson = const {};

  /// The same per-lesson scores [riskOrderSchedule] sorts by, so a card can
  /// say why it sits where it does without recomputing anything.
  Map<int, double> get forgettingRiskByLesson => _forgettingRiskByLesson;
  List<int> reviewIntervalsDays = List<int>.from(
    ReviewSchedulePreferencesService.defaultIntervalsDays,
  );

  /// The recall probability the queue's FSRS interval projection aims for.
  /// Loaded with the other preferences and passed into the one
  /// [ReviewScheduleService] owner. It does not move the recommender's fixed
  /// 0.35/0.60 at-risk thresholds: those answer "when is a lesson at risk",
  /// not "when is it due".
  double targetRetention =
      ReviewSchedulePreferencesService.defaultTargetRetention;

  /// Bumped whenever [setTargetRetention] commits a user choice. A refresh
  /// that read the preference before that commit must not write the stale
  /// value back over it.
  int _targetRetentionRevision = 0;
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
      normalizeFaSearch(historyQuery.trim()).isNotEmpty ||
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
    // The saved target is read concurrently with the user's ability to change
    // it; remember which choice was current when this read started.
    final targetRevision = _targetRetentionRevision;
    final stopwatch = Stopwatch()..start();
    isLoading = true;
    _safeNotifyListeners();

    try {
      // Every independent source in parallel. Note what is *not* here any
      // more: a full `getAll()` of the session table. The plan needs only
      // flagged sessions and analytics needs only a lightweight digest per
      // session, not the full row.
      final results = await Future.wait([
        // Archived rows included: they keep their sessions, and the statistics
        // page attributes those sessions to a lesson name.
        lessonRepository.getAll(includeArchived: true),
        // Archived lessons keep their history, so their sessions belong in
        // the lifetime totals the page prints; only the active lists (sidebar,
        // queue, plan) leave them out.
        reviewRepository.getPerLessonStats(includeArchived: true),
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
        reviewSchedulePreferencesService.loadTargetRetention(),
        studyPersonaPreferenceService.load(),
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

      lessons = <Lesson>[];
      archivedLessons = <Lesson>[];
      for (final lesson in loadedLessons) {
        (lesson.isArchived ? archivedLessons : lessons).add(lesson);
      }
      statsByLessonId = {
        for (final stats in loadedPerLesson) stats.lessonId: stats,
      };
      overallStats = loadedStats;
      dailyActivity = loadedActivity;
      sessionDigests = digests;
      recentFlaggedSessions = flaggedSessions;
      dailyGoalMinutes = results[5] as int;
      reviewIntervalsDays = reviewSchedulePreferencesService.sanitize(
        results[6] as List<int>,
      );
      // A target the user changed while this refresh was in flight wins over
      // the value this refresh read before that change.
      if (targetRevision == _targetRetentionRevision) {
        targetRetention = reviewSchedulePreferencesService
            .sanitizeTargetRetention(results[7] as double);
      }
      // Before the insights pass below reads it, so the ranking it prints
      // from this refresh is already the saved choice.
      studyPersona = results[8] as StudyPersona;
      // The memory model is refit before anything reads it: the insights
      // pass below and the plan rebuilt after it must run on the same
      // parameters, or the warnings and the due dates would disagree. The
      // fit itself runs on a background isolate, so the awaits around it keep
      // that ordering without blocking a frame.
      await _calibrateMemoryModel(flaggedSessions, token);
      if (_disposed || token != _aggregateToken) return;
      // The local feedback is read before the insights pass, so the ranking
      // of this refresh already accounts for recent dismissals.
      recommendationFeedbackPenalties =
          await recommendationEventService.dismissalPenalties(now: _now());
      if (_disposed || token != _aggregateToken) return;
      _recomputeInsights();
      dismissedRecommendationLessonIds =
          await recommendationEventService.dismissedLessonIdsOn(_now());
      if (_disposed || token != _aggregateToken) return;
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
        AppLogger.instance.info(
          'Refresh: aggregates in ${stopwatch.elapsedMilliseconds}ms',
        );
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

  /// Refits the memory model when the graded history changed, off the UI
  /// isolate.
  ///
  /// Keyed rather than run on every load: a refit is a search over sixteen
  /// parameters, and its answer depends on nothing but the recorded grades.
  /// The key is [gradedHistorySignature] - the graded history compared
  /// exactly, not through a hash that could collide and leave a fit from a
  /// history the user has already changed in place.
  ///
  /// The fit is CPU-bound: at the 600-review cap the optimizer allows it
  /// costs ~0.42 s (measured - `dart run tool/fsrs_calibration_backtest.dart
  /// bench`), which is ~25 frames of frozen window when it runs inline on the
  /// UI isolate. [fitMemoryModelOffThread] moves the identical computation to
  /// a background isolate.
  ///
  /// [token] is the aggregate token of the refresh that asked: a refresh
  /// superseded while the isolate ran must not install parameters computed
  /// from a history the newer refresh has already moved past.
  Future<void> _calibrateMemoryModel(
    List<ReviewSession> flaggedSessions,
    int token,
  ) async {
    final signature = gradedHistorySignature(flaggedSessions);
    if (signature == _calibrationSignature) {
      // The fitted models did not change, but the retention target the queue
      // projects with may have: rebuild the one service so the chip, the
      // preferences and the due dates cannot disagree after a warm refresh.
      _reviewScheduleService = _buildReviewScheduleService();
      return;
    }

    final lessonModels = await fitMemoryModelOffThread(
      flaggedSessions,
      optimizer: fsrsOptimizer,
    );
    if (_disposed || token != _aggregateToken) return;

    _calibrationSignature = signature;
    memoryCalibration = lessonModels.global;
    _fsrs = FSRS(lessonModels.global.parameters);
    _fsrsByLesson = {
      for (final entry in lessonModels.ownedByLesson.entries)
        entry.key: FSRS(entry.value),
    };
    _reviewScheduleService = _buildReviewScheduleService();
  }

  /// The one construction point for the queue's memory service. The target
  /// retention must reach the same service that carries the fitted models,
  /// or changing the preset would leave the queue on the old target while the
  /// recommender already quotes the new interval.
  ReviewScheduleService _buildReviewScheduleService() => ReviewScheduleService(
        adaptiveMemoryService: AdaptiveMemoryService(
          fsrs: _fsrs,
          // Lessons whose own history passed the optimizer's gates run only
          // what that lesson's graded chain fitted; every other lesson runs
          // the aggregate fit exactly as before.
          fsrsByLesson: _fsrsByLesson,
          targetRetention: targetRetention,
        ),
      );

  void _rebuildSchedule(List<ReviewSession> flaggedSessions) {
    final plan = reviewScheduleService.buildSchedule(
      lessons: lessons,
      sessions: flaggedSessions,
      intervalsDays: reviewIntervalsDays,
    );
    // The plan's dueAt order is the product decision (overdue first); the
    // reorder only breaks ties inside a due class, and only when the memory
    // model is this user's own - an uncalibrated or tiny queue keeps the
    // plan untouched (`riskOrderSchedule` returns null).
    scheduledReviews = riskOrderSchedule(
          schedule: plan,
          forgettingRiskByLesson: _forgettingRiskByLesson,
          calibrated: hasPersonalizedMemory,
          now: _now(),
        ) ??
        plan;
    // Single overdue predicate - dueItems owns the boundary definition.
    dueReviews = reviewScheduleService.dueItems(
      schedule: scheduledReviews,
      now: _now(),
    );
    _rebuildDailyPlan();
  }

  void _rebuildDailyPlan() {
    dailyPlan = dailyPlanService.build(
      dueReviews: scheduledReviews,
      insights: analyticsInsights,
      dailyGoalMinutes: dailyGoalMinutes,
      now: _now(),
      excludedLessonIds: dismissedRecommendationLessonIds,
    );
  }

  /// Records that the top suggestion for [lessonId] was displayed today.
  Future<void> recordRecommendationShown({
    required int lessonId,
    required int rank,
    required String reason,
  }) =>
      recommendationEventService.recordShown(
        lessonId: lessonId,
        rank: rank,
        reason: reason,
        persona: studyPersona.name,
      );

  /// Records a started review session; the service ignores lessons without an
  /// open shown exposure today.
  Future<void> recordRecommendationStarted(int lessonId) =>
      recommendationEventService.recordStarted(lessonId);

  /// Records a saved session; the service ignores lessons that had not
  /// started from a shown exposure today.
  Future<void> recordRecommendationCompleted(int lessonId) =>
      recommendationEventService.recordCompleted(lessonId);

  /// Dismisses the top suggestion for the rest of the local day: logs the
  /// outcome when logging is on, hides it from the statistics pick and the
  /// daily-plan fallback, and republishes the page.
  Future<void> dismissRecommendation(int lessonId) async {
    await recommendationEventService.recordDismissed(lessonId);
    final penalties =
        await recommendationEventService.dismissalPenalties(now: _now());
    if (_disposed) return;
    recommendationFeedbackPenalties = penalties;
    if (overallStats != null) _recomputeInsights();
    dismissedRecommendationLessonIds = {
      ...dismissedRecommendationLessonIds,
      lessonId,
    };
    _rebuildDailyPlan();
    _safeNotifyListeners();
  }

  Future<bool> loadRecommendationLoggingEnabled() =>
      recommendationEventService.loadEnabled();

  /// Same contract as [setReviewIntervals]: null on success, the Persian
  /// failure message otherwise.
  Future<String?> setRecommendationLoggingEnabled(bool enabled) async {
    try {
      await recommendationEventService.setEnabled(enabled);
      // Turning logging off stops the ranking from reading the old rows too;
      // turning it on lets the saved rows affect the ranking again.
      final penalties =
          await recommendationEventService.dismissalPenalties(now: _now());
      if (!_disposed) {
        recommendationFeedbackPenalties = penalties;
        if (overallStats != null) {
          _recomputeInsights();
          _rebuildDailyPlan();
          _safeNotifyListeners();
        }
      }
      return null;
    } catch (e) {
      return 'ذخیرهٔ تنظیم ثبت پیشنهادها ناموفق بود: $e';
    }
  }

  Future<RecommendationAcceptance> loadRecommendationAcceptance() =>
      recommendationEventService.acceptance();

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

  /// Persists a retention preset and rebuilds both the risk map and the
  /// queue: the target changes the interval the recommender reads, so the
  /// insights pass has to run before the plan is reordered.
  ///
  /// The fallible reads happen before anything is committed: a failed
  /// flag-list query leaves the preference, the field, the queue service and
  /// the chip all on the old target, and reports the error. Same contract as
  /// [setReviewIntervals]: null on success, the Persian failure message
  /// otherwise.
  Future<String?> setTargetRetention(double retention) async {
    try {
      final safeRetention =
          reviewSchedulePreferencesService.sanitizeTargetRetention(retention);
      final flaggedSessions = await reviewRepository.getFlaggedSessions();
      await reviewSchedulePreferencesService.saveTargetRetention(safeRetention);
      targetRetention = safeRetention;
      _targetRetentionRevision += 1;
      _reviewScheduleService = _buildReviewScheduleService();
      if (overallStats != null) _recomputeInsights();
      _rebuildSchedule(flaggedSessions);
      _safeNotifyListeners();
      return null;
    } catch (e) {
      return 'ذخیرهٔ هدف نگهداشت ناموفق بود: $e';
    }
  }

  /// Recommputes only the insights pass, from the state the last successful
  /// aggregates refresh left - never a database query. Called after every
  /// refresh (one owner of the parameter list, so a new signal cannot drift
  /// between "on refresh" and "on persona change") and from the persona
  /// setter below.
  void _recomputeInsights() {
    // The queue's risk order reads the next two fields; the schedule rebuild
    // runs right after this pass, so the two always speak from one refresh.
    _forgettingRiskByLesson = SmartRecommender(
      fsrs: fsrs,
      fsrsByLesson: _fsrsByLesson,
      adaptiveMemory: AdaptiveMemoryService(
        fsrs: fsrs,
        fsrsByLesson: _fsrsByLesson,
        targetRetention: targetRetention,
      ),
    ).forgettingRiskByLesson(
      lessons: lessons,
      sessions: sessionDigests,
      baseIntervalsDays: reviewIntervalsDays,
      ratedSessions: recentFlaggedSessions,
      now: _now(),
    );
    analyticsInsights = analyticsService.calculateInsights(
      sessions: sessionDigests,
      dailyActivity: dailyActivity,
      overallStats: overallStats!,
      lessons: lessons,
      now: _now(),
      baseIntervalsDays: reviewIntervalsDays,
      fsrs: fsrs,
      fsrsByLesson: _fsrsByLesson,
      adaptiveMemory: AdaptiveMemoryService(
        fsrs: fsrs,
        fsrsByLesson: _fsrsByLesson,
        targetRetention: targetRetention,
      ),
      // The same graded sessions the review queue schedules from: without
      // them the retention estimate cannot use FSRS.
      ratedSessions: recentFlaggedSessions,
      persona: studyPersona,
      dailyGoalMinutes: dailyGoalMinutes,
      feedbackPenalties: recommendationFeedbackPenalties,
    );
  }

  /// Priority of the smart "what to study next" ranking, chosen by hand from
  /// the menu and persisted like the other preferences. Only the ranking is
  /// recomputed afterwards - the schedule and the statistics read nothing
  /// from this choice while it changes.
  ///
  /// Same contract as [setReviewIntervals] / [setDailyGoalMinutes]: null on
  /// success, the Persian failure message otherwise.
  Future<String?> setStudyPersona(StudyPersona persona) async {
    try {
      await studyPersonaPreferenceService.save(persona);
      studyPersona = persona;
      if (overallStats != null) {
        _recomputeInsights();
        _rebuildDailyPlan();
      }
      _safeNotifyListeners();
      return null;
    } catch (e) {
      return 'ذخیرهٔ پیش‌تنظیم ناموفق بود: $e';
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
      _rebuildDailyPlan();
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

  /// Brings an archived lesson back into the active lists. Archiving used to
  /// be a one-way door: the lesson left every screen, and only restoring the
  /// JSON backup returned it.
  Future<String?> restoreLesson(int lessonId) => _guard(() async {
        await lessonRepository.setArchived(lessonId, false);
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
        // Fifteen credited minutes that nobody sat through: marked as such so
        // the app never presents them as a measured session.
        source: SessionSource.quick,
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

/// The refit's off-thread half: the same pure, deterministic fit on a
/// background isolate, returning exactly what the synchronous call returns.
/// Visible so a test can check the two paths agree on one history.
///
/// A short-lived isolate (`compute` -> `Isolate.run`) is the right shape: the
/// Flutter guidance is to move anything longer than a frame gap off the main
/// isolate, this fit is measured at ~0.4 s, and long-lived workers only pay
/// off for repeated computation - a refit runs only when the graded history
/// changes, and the measured round trip hides the spawn inside the fit.
@visibleForTesting
Future<FsrsLessonModels> fitMemoryModelOffThread(
  List<ReviewSession> gradedSessions, {
  FsrsOptimizer optimizer = const FsrsOptimizer(),
}) =>
    compute(
      _calibrateInIsolate,
      (sessions: gradedSessions, optimizer: optimizer),
    );

/// One isolate pass produces both levels at once - the aggregate fit every
/// pre-lesson-fitting consumer used, and the lessons whose own history /// passed the same gates - so the app never installs a lesson model from a
/// different history than the aggregate fit above it.
FsrsLessonModels _calibrateInIsolate(
  ({List<ReviewSession> sessions, FsrsOptimizer optimizer}) input,
) =>
    input.optimizer.calibrateByLesson(gradedSessions: input.sessions);

/// Exact digest of the graded history: every graded session's start instant,
/// lesson and grade, sorted and joined - a value, not a hash.
///
/// The cache key has to be injective in everything the fit reads. It used to
/// be a 32-bit fold (`Object.hash` over a running `31 * hash + field`), which
/// two different histories can share; the cache would then skip the refit and
/// the app would keep scheduling from a model fitted to a history the user
/// has since re-rated. An exact string makes that collision impossible by
/// construction. The cost is a few kilobytes held for one refresh (600
/// reviews x ~30 chars), against a refit measured in hundreds of
/// milliseconds.
@visibleForTesting
String gradedHistorySignature(List<ReviewSession> sessions) {
  final entries = <String>[];
  for (final session in sessions) {
    final quality = session.quality;
    if (quality == null || quality < 0 || quality > 3) continue;
    // endTime included: the fit replays completion-to-completion gaps
    // ([fsrsGapDays]), so editing a duration must change the key.
    entries.add(
      '${session.startTime}|${session.endTime}|${session.lessonId}|$quality',
    );
  }
  entries.sort();
  return '${entries.length}|${entries.join(';')}';
}
