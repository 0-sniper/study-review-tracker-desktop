import './review_session.dart';

/// The minimum a session contributes to the analytics pass.
///
/// Analytics needs every session's lesson, start time, and duration, plus
/// optional provenance for signals that distinguish measured sittings from
/// synthetic queue credits. It does not need notes, sync ids, or timestamps.
/// Loading full [ReviewSession] objects for the whole table on every refresh
/// was the single largest allocation in the app, so the repository projects
/// only these fields into this instead.
class SessionDigest {
  const SessionDigest({
    required this.lessonId,
    required this.startedAt,
    this.durationSeconds = 0,
    this.completedAt,
    this.countsAsReview,
    this.source,
  });

  final int lessonId;

  /// Local time, already converted - the analytics buckets are local.
  final DateTime startedAt;

  /// Defaults to 0 rather than being required so existing call sites that
  /// only ever needed lessonId/startedAt (peak-hour, streak, retention) do
  /// not have to supply a value they do not use. The cross-lesson time
  /// balance calculation is the one consumer that actually reads it.
  final int durationSeconds;

  /// Wall-clock completion instant when available from the session row. Old
  /// synthetic callers can omit it; [completionTime] then falls back to the
  /// start plus credited duration for compatibility.
  final DateTime? completedAt;

  /// Completion time for elapsed-memory calculations. Prefer the persisted
  /// wall-clock end (which includes pauses); the duration-derived fallback is
  /// only for digests that do not carry an end timestamp.
  DateTime get completionTime =>
      completedAt ?? startedAt.add(Duration(seconds: durationSeconds));

  /// Whether the session participates in the review queue. Null for synthetic
  /// digests that predate this field; callers preserve their previous behavior
  /// rather than guessing whether an unknown row was flagged.
  final bool? countsAsReview;

  /// Provenance when the stored row can identify it. Null means unknown (as
  /// with older rows), not that this was a synthetic queue credit.
  final SessionSource? source;
}
