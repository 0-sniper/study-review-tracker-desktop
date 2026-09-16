/// The minimum a session contributes to the analytics pass.
///
/// Analytics needs every session's lesson and start time, but not its notes,
/// sync id, or timestamps. Loading full [ReviewSession] objects for the whole
/// table on every refresh was the single largest allocation in the app, so the
/// repository projects two columns into this instead.
class SessionDigest {
  const SessionDigest({required this.lessonId, required this.startedAt});

  final int lessonId;

  /// Local time, already converted - the analytics buckets are local.
  final DateTime startedAt;
}
