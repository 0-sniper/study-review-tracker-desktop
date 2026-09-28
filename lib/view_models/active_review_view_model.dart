import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/exceptions.dart';
import '../data/review_repository.dart';
import '../models/lesson.dart';
import '../utils/time_utils.dart';

/// Owns the single in-progress review session, including pauses. Only active
/// study time is persisted, so a break never inflates the recorded statistics.
class ActiveReviewViewModel extends ChangeNotifier {
  ActiveReviewViewModel({
    required this.reviewRepository,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  final ReviewRepository reviewRepository;

  /// Wall-clock source, injectable so tests advance time without real delays.
  /// Production passes nothing and gets [DateTime.now].
  final DateTime Function() clock;

  DateTime _now() => clock();

  Lesson? _lesson;
  DateTime? _sessionStartedAt;
  DateTime? _activeSegmentStartedAt;
  Duration _accumulated = Duration.zero;
  Timer? _ticker;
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
    _safeNotifyListeners();
  }

  void pause() {
    final activeSegment = _activeSegmentStartedAt;
    if (_disposed || _saving || !isRunning || activeSegment == null) return;
    // A backward wall-clock jump (NTP/sleep) makes the difference negative;
    // accumulated study time must never shrink below zero because of it.
    final segment = _now().difference(activeSegment);
    _accumulated += segment;
    if (_accumulated < Duration.zero) _accumulated = Duration.zero;
    _activeSegmentStartedAt = null;
    _isPaused = true;
    _ticker?.cancel();
    _ticker = null;
    _elapsedNotifier.value = _accumulated;
    _safeNotifyListeners();
  }

  void resume() {
    if (_disposed || _saving || !isPaused) return;
    _activeSegmentStartedAt = _now();
    _isPaused = false;
    _startTicker();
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
    _clearSession();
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
    final endedAt = _now();
    final wallClockDuration = endedAt.difference(_sessionStartedAt!);
    final measuredActiveDuration = _accumulated +
        (activeSegment == null
            ? Duration.zero
            : endedAt.difference(activeSegment));
    final activeDuration = reconcileActiveDuration(
      activeDuration: measuredActiveDuration,
      wallClockDuration: wallClockDuration,
    );
    final lessonId = _lesson!.lessonId;
    if (lessonId == null) {
      return 'این درس هنوز ذخیره نشده است؛ مرور ثبت نشد.';
    }
    final sessionTitle = _sessionTitle;
    final countsAsReview = _countsAsReview;
    final startedAt = _sessionStartedAt!;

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
        notes: sessionTitle.isEmpty ? null : sessionTitle,
      );
      _lastSavedSessionId = saved.sessionId;
      _lastSavedCountsAsReview = countsAsReview;
      _clearSession();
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
