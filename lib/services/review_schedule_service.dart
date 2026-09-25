import 'dart:math' as math;

import '../models/due_review.dart';
import '../models/lesson.dart';
import '../models/review_session.dart';

/// Builds an inspectable spaced-review plan from recorded sessions.
class ReviewScheduleService {
  const ReviewScheduleService();

  // --- Adaptive interval model (opt-in, off by default) ---
  //
  // The fixed schedule applies the same admin-configured interval list to
  // every lesson, in the same order, forever. Adaptive mode instead grows
  // each lesson's own interval geometrically with its own review count.
  //
  // interval(n) = firstIntervalDays * growthFactor^(n-1), rounded and capped.
  //
  // The exact numbers are deliberately not dressed up as a precise memory
  // model. Education-research guides on spacing and retrieval practice (see
  // CHANGELOG) are explicit that the exact gap between reviews matters far
  // less than the fact that a growing gap exists at all - so this uses a
  // plain geometric sequence rather than a "days until X% retention"
  // formula, and the in-app copy says so rather than implying more
  // precision than the research supports. Review count and review timing
  // are also the only signals this app has - there is no per-review
  // recall-quality rating like SM-2/Anki collect - which is a second reason
  // not to overfit a fancier curve to data this thin.
  //
  // firstIntervalDays matches defaultIntervalsDays' own first entry (see
  // ReviewSchedulePreferencesService) so the very next review after turning
  // adaptive mode on does not jump far in either direction; growth from
  // there is faster than the fixed defaults on purpose - a lesson that keeps
  // getting reviewed should earn longer breathing room quickly rather than
  // sitting at one admin-configured ceiling forever once it runs out of
  // configured steps.
  static const int _adaptiveFirstIntervalDays = 7;
  static const double _adaptiveGrowthFactor = 2.0;
  static const int _adaptiveMaxIntervalDays = 180;

  /// The interval, in days, before the review numbered [reviewNumber] (1 for
  /// the first checked session of a lesson, 2 for the second, ...) becomes
  /// due again.
  int _adaptiveIntervalDays(int reviewNumber) {
    final raw = _adaptiveFirstIntervalDays *
        math.pow(_adaptiveGrowthFactor, reviewNumber - 1);
    return raw.round().clamp(1, _adaptiveMaxIntervalDays);
  }

  /// The first [count] adaptive intervals, for showing the user what
  /// adaptive mode actually does before they turn it on - a plain sentence
  /// describing "grows automatically" is not something anyone can verify.
  List<int> previewAdaptiveIntervals({int count = 4}) {
    return [for (var n = 1; n <= count; n++) _adaptiveIntervalDays(n)];
  }

  /// Builds one next-review item for every checked recorded session.
  ///
  /// This is intentionally session-level, not lesson-level: the product
  /// requirement is to show every explicitly selected review session for the
  /// selected lesson, preserving its original title and allowing that exact
  /// session to be removed from the plan. An unchecked session and a lesson
  /// with no checked sessions must not create a queue item.
  ///
  /// Each item keeps the source session title and ID, so the queue can open or
  /// remove the exact session rather than collapsing a lesson into one row.
  ///
  /// [useAdaptiveIntervals] switches every lesson from [intervalsDays] (the
  /// same fixed list for everyone) to the geometric model above, keyed off
  /// each session's own position in its lesson's review history.
  List<DueReview> buildSchedule({
    required List<Lesson> lessons,
    required List<ReviewSession> sessions,
    required List<int> intervalsDays,
    bool useAdaptiveIntervals = false,
  }) {
    final safeIntervals = intervalsDays.isEmpty ? <int>[1] : intervalsDays;
    final lessonsById = {
      for (final lesson in lessons)
        if (lesson.lessonId != null) lesson.lessonId!: lesson,
    };
    final sessionsByLesson = <int, List<ReviewSession>>{};
    for (final session in sessions) {
      if (!session.countsAsReview) continue;
      if (session.sessionId == null) continue;
      if (!lessonsById.containsKey(session.lessonId)) continue;
      sessionsByLesson.putIfAbsent(session.lessonId, () => []).add(session);
    }

    final plan = <DueReview>[];
    for (final entry in sessionsByLesson.entries) {
      final lesson = lessonsById[entry.key]!;
      final ordered = [...entry.value]
        ..sort((a, b) => a.endTime.compareTo(b.endTime));
      for (var index = 0; index < ordered.length; index++) {
        final session = ordered[index];
        final completedAt = DateTime.tryParse(session.endTime);
        if (completedAt == null) continue;
        final interval = useAdaptiveIntervals
            ? _adaptiveIntervalDays(index + 1)
            : safeIntervals[index.clamp(0, safeIntervals.length - 1)];
        plan.add(
          DueReview(
            lesson: lesson,
            dueAt: completedAt.add(Duration(days: interval)),
            sessionId: session.sessionId,
            title: session.notes,
            lastReviewed: completedAt,
            reviewCount: index + 1,
          ),
        );
      }
    }

    plan.sort((a, b) => a.dueAt.compareTo(b.dueAt));
    return plan;
  }

  /// Preserves the existing due-only API for other callers.
  List<DueReview> buildQueue({
    required List<Lesson> lessons,
    required List<ReviewSession> sessions,
    List<int> intervalsDays = const [1, 3, 7, 14, 30],
    bool useAdaptiveIntervals = false,
    DateTime? now,
  }) {
    final referenceTime = now ?? DateTime.now();
    return buildSchedule(
      lessons: lessons,
      sessions: sessions,
      intervalsDays: intervalsDays,
      useAdaptiveIntervals: useAdaptiveIntervals,
    ).where((review) => !review.dueAt.isAfter(referenceTime)).toList();
  }
}
