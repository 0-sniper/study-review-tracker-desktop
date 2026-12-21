import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/formatting/fa_format.dart';

import '../../../shared/data/exceptions.dart';
import '../data/review_repository.dart';
import '../../../shared/models/lesson.dart';
import '../../../shared/models/review_session.dart';
import '../services/active_review_draft_service.dart';
import '../services/session_goal_preference_service.dart';
import '../../../shared/utils/time_utils.dart';

/// Owns the single in-progress review session, including pauses. Only active
/// study time is persisted, so a break never inflates the recorded statistics.
class ActiveReviewViewModel extends ChangeNotifier {
  ActiveReviewViewModel({
    required this.reviewRepository,
    DateTime Function()? clock,
    ActiveReviewDraftService? draftService,
    SessionGoalPreferenceService? sessionGoalService,
    this.onSessionStarted,
    this.onSessionCompleted,
  })  : clock = clock ?? DateTime.now,
        _drafts = draftService ?? const ActiveReviewDraftService(),
        _sessionGoalPreferences =
            sessionGoalService ?? const SessionGoalPreferenceService();

  final ReviewRepository reviewRepository;

  /// Called with the lesson id once a session starts. Used by the local
  /// recommendation log to move a shown suggestion to started.
  final void Function(int lessonId)? onSessionStarted;

  /// Called with the lesson id once a session row is saved. Used by the local
  /// recommendation log to move a started suggestion to completed.
  final void Function(int lessonId)? onSessionCompleted;

  /// Wall-clock source, injectable so tests advance time without real delays.
  /// Production passes nothing and gets [DateTime.now].
  final DateTime Function() clock;
  final ActiveReviewDraftService _drafts;
  final SessionGoalPreferenceService _sessionGoalPreferences;

  DateTime _now() => clock();

  Lesson? _lesson;
  DateTime? _sessionStartedAt;
  DateTime? _activeSegmentStartedAt;
  Duration _accumulated = Duration.zero;
  Duration _sessionGoal = const Duration(
    minutes: SessionGoalPreferenceService.defaultMinutes,
  );
  Timer? _ticker;
  Timer? _autosaveTimer;
  final ValueNotifier<bool> _interactionLocked = ValueNotifier(false);

  /// The live elapsed time, published separately from [notifyListeners] so a
  /// tick repaints only the timer readout.
  ///
  /// The review tab wraps its whole subtree in a ListenableBuilder on this
  /// view model, so notifying every second rebuilt the 232px gradient timer
  /// circle, both box shadows, the review-plan panel, the daily-goal card, and
  /// the title field once per second - to change one string. Session *state*
  /// changes (start/pause/resume/stop/save) still notify listeners, because
  /// those do change which controls are shown.
  final ValueNotifier<Duration> _elapsedNotifier = ValueNotifier(Duration.zero);
  bool _isPaused = false;
  bool _countsAsReview = false;
  bool _saving = false;
  String _sessionTitle = '';
  bool _disposed = false;

  // Identity of the most recently saved session. Deliberately NOT reset by
  // [_clearSession]: the caller shows the optional quality dialog after the
  // session is gone from the UI, and needs to know which row to rate.
  int? _lastSavedSessionId;
  bool _lastSavedCountsAsReview = false;

  // Queue item a timed session was launched from. The new row continues the
  // chain on its own link, so the source debt must be settled when the
  // session saves - otherwise both rows stay flagged and the chain forks.
  // Cleared on cancel (nothing was recorded); consumed once after a save.
  int? _timedSourceSessionId;

  Lesson? get lesson => _lesson;
  String get sessionTitle => _sessionTitle;
  bool get countsAsReview => _countsAsReview;
  bool get isSaving => _saving;
  bool get isRunning =>
      _lesson != null && (_activeSegmentStartedAt != null || _isPaused);
  bool get isPaused => isRunning && _isPaused;

  /// The row saved by the most recent successful [stop], so the caller can
  /// attach the optional post-session rating to the right session.
  int? get lastSavedSessionId => _lastSavedSessionId;

  /// Whether that row was flagged for the review queue - only flagged rows
  /// feed the plan, so only those are worth asking about.
  bool get lastSavedCountsAsReview => _lastSavedCountsAsReview;

  /// Reads and clears the last-saved marker, so exactly one stop (per save)
  /// can trigger the rating prompt and a later failed stop can never re-rate
  /// the previous session.
  (int?, bool) takeLastSavedSession() {
    final id = _lastSavedSessionId;
    final flagged = _lastSavedCountsAsReview;
    _lastSavedSessionId = null;
    _lastSavedCountsAsReview = false;
    return (id, flagged);
  }

  /// Reads and clears the timed-source marker, so exactly one save per timed
  /// session can settle its queue debt.
  int? takeTimedSourceSessionId() {
    final id = _timedSourceSessionId;
    _timedSourceSessionId = null;
    return id;
  }

  /// Changes only when lesson switching should be locked or unlocked, unlike
  /// the per-second timer notifications used by the active-review display.
  ValueListenable<bool> get interactionLocked => _interactionLocked;

  /// Ticks once a second while a session is running. Subscribe to this from
  /// the timer readout instead of listening to the whole view model.
  ValueListenable<Duration> get elapsedListenable => _elapsedNotifier;

  Duration get elapsed {
    final activeSegment = _activeSegmentStartedAt;
    if (activeSegment == null) return _accumulated;
    return _accumulated + _now().difference(activeSegment);
  }

  /// Wall-clock start of the current session, for the timer's caption.
  DateTime? get sessionStartedAt => _sessionStartedAt;

  /// The target duration of the session, picked before or during it. Unlike
  /// the elapsed time this survives a stop/cancel: it is a preference for
  /// the next session, not a property of the recorded row.
  Duration get sessionGoal => _sessionGoal;

  /// Reads the persisted target once at startup. A failure keeps the default
  /// 25-minute goal.
  Future<void> loadSessionGoal() async {
    final minutes = await _sessionGoalPreferences.loadMinutes();
    if (_disposed) return;
    final next = Duration(minutes: minutes);
    if (next == _sessionGoal) return;
    _sessionGoal = next;
    _safeNotifyListeners();
  }

  /// Persists and publishes a new target. Never starts, pauses, or stops the
  /// session: it only changes what the timer measures progress against.
  Future<String?> setSessionGoalMinutes(int minutes) async {
    if (minutes < SessionGoalPreferenceService.minimumMinutes ||
        minutes > SessionGoalPreferenceService.maximumMinutes) {
      return 'هدف جلسه باید بین '
          '${faNum(SessionGoalPreferenceService.minimumMinutes)} و '
          '${faNum(SessionGoalPreferenceService.maximumMinutes)} دقیقه باشد.';
    }
    try {
      await _sessionGoalPreferences.saveMinutes(minutes);
      if (_disposed) return null;
      _sessionGoal = Duration(minutes: minutes);
      _safeNotifyListeners();
      return null;
    } catch (e) {
      return 'ذخیرهٔ هدف جلسه ناموفق بود: $e';
    }
  }

  /// The sidebar should disable lesson switching while a session exists, even
  /// when that session is paused.
  void setLesson(Lesson? lesson) {
    if (_disposed || isRunning) return;
    _lesson = lesson;
    _safeNotifyListeners();
  }

  void start({
    String? title,
    bool countsAsReview = false,
    int? sourceSessionId,
  }) {
    if (_disposed || _lesson == null || isRunning) return;
    final now = _now();
    _sessionTitle = title?.trim() ?? '';
    _countsAsReview = countsAsReview;
    _timedSourceSessionId = sourceSessionId;
    _sessionStartedAt = now;
    _activeSegmentStartedAt = now;
    _accumulated = Duration.zero;
    _isPaused = false;
    _elapsedNotifier.value = Duration.zero;
    _interactionLocked.value = true;
    _startTicker();
    _startAutosave();
    _writeDraft();
    _safeNotifyListeners();
    final lessonId = _lesson?.lessonId;
    if (lessonId != null) onSessionStarted?.call(lessonId);
  }

  /// Rebuilds the in-memory timer from a persisted draft. Never writes a
  /// database row, so the session is counted exactly once - on the later
  /// [stop]. Always restores paused: time the app was dead must not inflate
  /// the session, and the user resumes explicitly.
  void restoreFromDraft(ActiveReviewDraft draft, Lesson lesson) {
    if (_disposed || isRunning) return;
    _lesson = lesson;
    _sessionTitle = draft.title;
    _countsAsReview = draft.countsAsReview;
    _timedSourceSessionId = draft.sourceSessionId;
    _sessionStartedAt = draft.sessionStartedAt;
    final seconds = draft.activeSecondsAtSave.clamp(0, 1 << 31);
    _accumulated = Duration(seconds: seconds);
    _activeSegmentStartedAt = null;
    _isPaused = true;
    _elapsedNotifier.value = _accumulated;
    _interactionLocked.value = true;
    _startAutosave();
    _writeDraft();
    _safeNotifyListeners();
  }

  Future<void> clearDraft() => _drafts.clear();

  void pause() {
    final activeSegment = _activeSegmentStartedAt;
    if (_disposed || _saving || !isRunning || activeSegment == null) return;
    // A backward wall-clock jump (NTP/sleep) makes the difference negative.
    // Time already accumulated before the jump was measured and must not be
    // eaten by it, so a negative segment counts as zero.
    final segment = _now().difference(activeSegment);
    if (!segment.isNegative) _accumulated += segment;
    _activeSegmentStartedAt = null;
    _isPaused = true;
    _ticker?.cancel();
    _ticker = null;
    _elapsedNotifier.value = _accumulated;
    _writeDraft();
    _safeNotifyListeners();
  }

  void resume() {
    if (_disposed || _saving || !isPaused) return;
    _activeSegmentStartedAt = _now();
    _isPaused = false;
    _startTicker();
    _writeDraft();
    _safeNotifyListeners();
  }

  void _startTicker() {
    _ticker?.cancel();
    _elapsedNotifier.value = elapsed;
    _ticker = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _elapsedNotifier.value = elapsed,
    );
  }

  void cancel() {
    if (_saving) return;
    _timedSourceSessionId = null;
    _stopAutosave();
    _clearSession();
    // Best-effort: a discarded session must not be offered for recovery.
    unawaited(_drafts.clear());
  }

  /// Saves the session. Paused time is excluded from [elapsed], while the
  /// original session start remains useful as the history timestamp.
  ///
  /// The session is persisted **before** the in-memory state is cleared, so a
  /// failed insert leaves the timer intact and the user can retry instead of
  /// losing the study time. [_saving] makes concurrent stops (the overlay
  /// window and the in-page button can both fire) a no-op.
  Future<String?> stop() async {
    if (_saving) return null;
    if (!isRunning || _lesson == null || _sessionStartedAt == null) return null;

    final activeSegment = _activeSegmentStartedAt;
    final startedAt = _sessionStartedAt!;
    final now = _now();
    final segment =
        activeSegment == null ? Duration.zero : now.difference(activeSegment);
    final measuredActiveDuration =
        _accumulated + (segment.isNegative ? Duration.zero : segment);
    // A backward clock jump can put `now` at or before the session start. The
    // wall-clock range is then unusable as an upper bound, and sending `now` as
    // the end would make the repository refuse the save ("the end must be after
    // the start") until the clock caught up. Keep the time actually measured
    // and derive an end from it instead.
    final clockMovedBehindStart = !now.isAfter(startedAt);
    final activeDuration = clockMovedBehindStart
        ? measuredActiveDuration
        : reconcileActiveDuration(
            activeDuration: measuredActiveDuration,
            wallClockDuration: now.difference(startedAt),
          );
    final endedAt = clockMovedBehindStart ? startedAt.add(activeDuration) : now;
    final lessonId = _lesson!.lessonId;
    if (lessonId == null) {
      return 'این درس هنوز ذخیره نشده است؛ مرور ثبت نشد.';
    }
    final sessionTitle = _sessionTitle;
    final countsAsReview = _countsAsReview;

    // Freeze the timer while saving so the displayed elapsed time matches
    // what is being persisted, but keep the session alive (and therefore
    // recoverable) until the insert succeeds.
    _saving = true;
    _ticker?.cancel();
    _ticker = null;
    _accumulated = activeDuration;
    _activeSegmentStartedAt = null;
    _isPaused = true;
    _elapsedNotifier.value = activeDuration;
    _safeNotifyListeners();

    try {
      final saved = await reviewRepository.create(
        lessonId,
        startedAt,
        endedAt,
        activeDuration: activeDuration,
        countsAsReview: countsAsReview,
        // A timer launched from a queue item records a queue review; a timer
        // started from the recorder is not one, flagged or not. The source id
        // keeps the badge on that item's own chain.
        fromQueue: _timedSourceSessionId != null,
        sourceSessionId: _timedSourceSessionId,
        notes: sessionTitle.isEmpty ? null : sessionTitle,
        // The timer is the only path that measures a sitting, so it is the
        // only one that may claim [`SessionSource.timed`].
        source: SessionSource.timed,
      );
      _lastSavedSessionId = saved.sessionId;
      _lastSavedCountsAsReview = countsAsReview;
      _stopAutosave();
      _clearSession();
      // The row now exists exactly once; the draft must not be offered again.
      unawaited(_drafts.clear());
      onSessionCompleted?.call(lessonId);
      return null;
    } on ValidationException catch (e) {
      _restoreAfterFailedSave();
      return e.message;
    } on RepositoryException catch (e) {
      _restoreAfterFailedSave();
      return e.message;
    } catch (e) {
      _restoreAfterFailedSave();
      return 'ثبت مرور با خطای غیرمنتظره روبه‌رو شد: $e';
    } finally {
      _saving = false;
    }
  }

  void _clearSession() {
    _ticker?.cancel();
    _ticker = null;
    _stopAutosave();
    _lesson = null;
    _sessionStartedAt = null;
    _activeSegmentStartedAt = null;
    _accumulated = Duration.zero;
    _isPaused = false;
    _sessionTitle = '';
    _countsAsReview = false;
    // Writing a disposed ValueNotifier throws, so after dispose only the
    // plain fields reset and nobody is notified - nobody listens anymore.
    if (_disposed) return;
    _elapsedNotifier.value = Duration.zero;
    _interactionLocked.value = false;
    _safeNotifyListeners();
  }

  /// A best-effort snapshot every 30s while a session exists, so killing the
  /// app loses at most half a minute instead of the whole session.
  void _startAutosave() {
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _writeDraft(),
    );
  }

  void _stopAutosave() {
    _autosaveTimer?.cancel();
    _autosaveTimer = null;
  }

  void _writeDraft() => unawaited(saveDraftNow());

  /// Writes the draft immediately instead of waiting for the next autosave.
  /// The window-close guard calls it so a close between ticks cannot drop the
  /// seconds studied since the last write.
  Future<void> saveDraftNow() async {
    final lessonId = _lesson?.lessonId;
    final startedAt = _sessionStartedAt;
    if (_disposed || lessonId == null || startedAt == null) return;
    final draft = ActiveReviewDraft(
      lessonId: lessonId,
      title: _sessionTitle,
      countsAsReview: _countsAsReview,
      sourceSessionId: _timedSourceSessionId,
      sessionStartedAt: startedAt,
      accumulatedSeconds: _accumulated.inSeconds,
      isPaused: _isPaused,
      activeSegmentStartedAt: _activeSegmentStartedAt,
      draftSavedAt: _now(),
    );
    await _drafts.save(draft);
  }

  /// Leaves the session on screen in a paused state so the user can retry the
  /// save instead of silently losing the recorded time.
  void _restoreAfterFailedSave() {
    _isPaused = true;
    _activeSegmentStartedAt = null;
    _safeNotifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _ticker?.cancel();
    _autosaveTimer?.cancel();
    _elapsedNotifier.dispose();
    _interactionLocked.dispose();
    super.dispose();
  }

  /// `stop()` awaits the database while the screen can be torn down; notifying
  /// a disposed ChangeNotifier throws, same class of race AppViewModel guards.
  void _safeNotifyListeners() {
    if (_disposed) return;
    notifyListeners();
  }
}
