/// One completed review of a single lesson.
class ReviewSession {
  final int? sessionId;
  final int lessonId;
  final String startTime; // ISO-8601
  final String endTime; // ISO-8601
  final int durationSeconds;
  final String? notes;
  final String createdAt;
  final String? lessonName; // populated when joined with lessons

  const ReviewSession({
    this.sessionId,
    required this.lessonId,
    required this.startTime,
    required this.endTime,
    required this.durationSeconds,
    this.notes,
    required this.createdAt,
    this.lessonName,
  });

  factory ReviewSession.fromMap(Map<String, Object?> map) {
    return ReviewSession(
      sessionId: map['session_id'] as int?,
      lessonId: map['lesson_id'] as int,
      startTime: map['start_time'] as String,
      endTime: map['end_time'] as String,
      durationSeconds: map['duration_seconds'] as int,
      notes: map['notes'] as String?,
      createdAt: map['created_at'] as String,
      lessonName: map['lesson_name'] as String?,
    );
  }
}
