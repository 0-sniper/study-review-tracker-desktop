import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/exceptions.dart';
import '../data/review_repository.dart';
import '../models/lesson.dart';
import '../utils/time_utils.dart';

/// Owns the single in-progress review session, including pauses. Only active
/// study time is persisted, so a break never inflates the recorded statistics.
class ActiveReviewViewModel extends ChangeNotifier {
  ActiveReviewViewModel({required this.reviewRepository});

  final ReviewRepository reviewRepository;

  Lesson? _lesson;
  DateTime? _sessionStartedAt;
  DateTime? _activeSegmentStartedAt;
  Duration _accumulated = Duration.zero;
  Timer? _ticker;
  final ValueNotifier<bool> _interactionLocked = ValueNotifier(false);
  bool _isPaused = false;
  String _sessionTitle = '';

  Lesson? get lesson => _lesson;
  String get sessionTitle => _sessionTitle;
  bool get isRunning =>
      _lesson != null && (_activeSegmentStartedAt != null || _isPaused);
  bool get isPaused => isRunning && _isPaused;

  /// Changes only when lesson switching should be locked or unlocked, unlike
  /// the per-second timer notifications used by the active-review display.
  ValueListenable<bool> get interactionLocked => _interactionLocked;

  Duration get elapsed {
    final activeSegment = _activeSegmentStartedAt;
    if (activeSegment == null) return _accumulated;
    return _accumulated + DateTime.now().difference(activeSegment);
  }

  /// The sidebar should disable lesson switching while a session exists, even
  /// when that session is paused.
  void setLesson(Lesson? lesson) {
    if (isRunning) return;
    _lesson = lesson;
    notifyListeners();
  }

  void start({String? title}) {
    if (_lesson == null || isRunning) return;
    final now = DateTime.now();
    _sessionTitle = title?.trim() ?? '';
    _sessionStartedAt = now;
    _activeSegmentStartedAt = now;
    _accumulated = Duration.zero;
    _isPaused = false;
    _interactionLocked.value = true;
    _startTicker();
    notifyListeners();
  }

  void pause() {
    final activeSegment = _activeSegmentStartedAt;
    if (!isRunning || activeSegment == null) return;
    _accumulated += DateTime.now().difference(activeSegment);
    _activeSegmentStartedAt = null;
    _isPaused = true;
    _ticker?.cancel();
    _ticker = null;
    notifyListeners();
  }

  void resume() {
    if (!isPaused) return;
    _activeSegmentStartedAt = DateTime.now();
    _isPaused = false;
    _startTicker();
    notifyListeners();
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(
      const Duration(seconds: 1),
      (_) => notifyListeners(),
    );
  }

  void cancel() {
    _ticker?.cancel();
    _ticker = null;
    _lesson = null;
    _sessionStartedAt = null;
    _activeSegmentStartedAt = null;
    _accumulated = Duration.zero;
    _isPaused = false;
    _sessionTitle = '';
    _interactionLocked.value = false;
    notifyListeners();
  }

  /// Saves the session. Paused time is excluded from [elapsed], while the
  /// original session start remains useful as the history timestamp.
  Future<String?> stop() async {
    if (!isRunning || _lesson == null || _sessionStartedAt == null) return null;

    final activeSegment = _activeSegmentStartedAt;
    final endedAt = DateTime.now();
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
    final sessionTitle = _sessionTitle;
    final startedAt = _sessionStartedAt!;

    _ticker?.cancel();
    _ticker = null;
    _lesson = null;
    _sessionStartedAt = null;
    _activeSegmentStartedAt = null;
    _accumulated = Duration.zero;
    _isPaused = false;
    _sessionTitle = '';
    _interactionLocked.value = false;
    notifyListeners();

    try {
      await reviewRepository.create(
        lessonId!,
        startedAt,
        endedAt,
        activeDuration: activeDuration,
        notes: sessionTitle.isEmpty ? null : sessionTitle,
      );
      return null;
    } on ValidationException catch (e) {
      return e.message;
    } on RepositoryException catch (e) {
      return e.message;
    } catch (e) {
      return 'ثبت مرور با خطای غیرمنتظره روبه‌رو شد: $e';
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _interactionLocked.dispose();
    super.dispose();
  }
}
