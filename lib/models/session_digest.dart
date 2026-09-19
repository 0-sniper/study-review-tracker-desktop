/// The minimum a session contributes to the analytics pass.
///
/// Analytics needs every session's lesson, start time, and duration, but not
/// its notes, sync id, or timestamps. Loading full [ReviewSession] objects
/// for the whole table on every refresh was the single largest allocation in
/// the app, so the repository projects three columns into this instead.
class SessionDigest {
  const SessionDigest({
    required this.lessonId,
    required this.startedAt,
    this.durationSeconds = 0,
  });

  final int lessonId;

  /// Local time, already converted - the analytics buckets are local.
  final DateTime startedAt;

  /// Defaults to 0 rather than being required so existing call sites that
  /// only ever needed lessonId/startedAt (peak-hour, streak, retention) do
  /// not have to supply a value they do not use. The cross-lesson time
  /// balance calculation is the one consumer that actually reads it.
  final int durationSeconds;
}
