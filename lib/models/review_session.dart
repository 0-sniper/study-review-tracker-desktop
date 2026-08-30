/// One completed review of a single lesson.
class ReviewSession {
  final int? sessionId;
  final String? syncId;
  final int lessonId;
  final String startTime;
  final String endTime;
  final int durationSeconds;
  final bool countsAsReview;
  final String? notes;
  final String createdAt;
  final String? updatedAt;
  final String? deletedAt;
  final String? lessonName;

  const ReviewSession({
    this.sessionId,
    this.syncId,
    required this.lessonId,
    required this.startTime,
    required this.endTime,
    required this.durationSeconds,
    this.countsAsReview = false,
    this.notes,
    required this.createdAt,
    this.updatedAt,
    this.deletedAt,
    this.lessonName,
  });

  factory ReviewSession.fromMap(Map<String, Object?> map) {
    return ReviewSession(
      sessionId: map['session_id'] as int?,
      syncId: map['sync_id'] as String?,
      lessonId: map['lesson_id'] as int,
      startTime: map['start_time'] as String,
      endTime: map['end_time'] as String,
      durationSeconds: map['duration_seconds'] as int,
      countsAsReview: (map['counts_as_review'] as int? ?? 0) != 0,
      notes: map['notes'] as String?,
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String?,
      deletedAt: map['deleted_at'] as String?,
      lessonName: map['lesson_name'] as String?,
    );
  }
}
