/// One completed review of a single lesson.
class ReviewSession {
  final int? sessionId;
  final String? syncId;
  final int lessonId;
  final String startTime;
  final String endTime;
  final int durationSeconds;
  final bool countsAsReview;

  /// Optional post-session self-rating recorded by the review queue's
  /// quality dialog: 0 = forgot, 1 = normal, 2 = easy. Null for unrated
  /// sessions - including every row recorded before this field existed, so
  /// the column can be added without a data backfill.
  final int? quality;

  /// The review round of this session within its lesson (1-based). Only
  /// flagged sessions carry a round: it is the chain link - completing a
  /// round-k item records round k+1, so the next interval always follows
  /// the configured schedule instead of jumping positionally. Null for
  /// plain study sessions and rows predating the column (backfilled for
  /// flagged rows on upgrade).
  final int? reviewRound;

  /// 1-based number of this session's own review within its queue chain; null
  /// for rows that were merely *recorded* (recorder, manual entry, import, an
  /// older client), even when they are flagged for the queue. Each queue
  /// completion continues the badge of the exact item it settled, so two
  /// sessions of one lesson can both start at 1. This is the only proof of
  /// "born as a queue review": [reviewRound] cannot serve, because the
  /// recorder also assigns a round to a flagged session. History shows its
  /// badge from this field alone.
  final int? queueReviewNo;
  final String? notes;
  final String createdAt;
  final String? updatedAt;
  final String? deletedAt;
  final String? lessonName;

  /// Where this row came from, when the row itself can say: a timed session
  /// the learner actually sat through ([SessionSource.timed]) or a queue
  /// check-off settled with the synthetic quick-review credit
  /// ([SessionSource.quick]). Null for every row recorded before v11 and for
  /// paths that do not name a source, so the column stays additive with no
  /// backfill.
  ///
  /// This is provenance, not a grading signal: a quick check-off carries no
  /// recall grade, so every replay already leaves it out of the memory model
  /// (`quality == null`). The field exists so the app can stop treating the
  /// fifteen credited minutes as evidence of a measured session, and so a
  /// future cost model can price the two kinds differently.
  final SessionSource? source;

  const ReviewSession({
    this.sessionId,
    this.syncId,
    required this.lessonId,
    required this.startTime,
    required this.endTime,
    required this.durationSeconds,
    this.countsAsReview = false,
    this.quality,
    this.reviewRound,
    this.queueReviewNo,
    this.notes,
    this.source,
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
      quality: map['quality'] as int?,
      reviewRound: map['review_round'] as int?,
      queueReviewNo: map['queue_review_no'] as int?,
      notes: map['notes'] as String?,
      source: SessionSource.fromDb(map['source'] as String?),
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String?,
      deletedAt: map['deleted_at'] as String?,
      lessonName: map['lesson_name'] as String?,
    );
  }
}

/// How a recorded session came to exist - provenance the row keeps so the app
/// can tell a measured session from a queue tick.
///
/// Stored as text (`'timed'` / `'quick'`) rather than an index: a stored index
/// would silently change meaning if a value were ever inserted before it, and
/// an unknown stored string reads as null (unknown) instead of claiming one of
/// the two.
enum SessionSource {
  /// A session the learner actually sat through with the timer running.
  timed('timed'),

  /// A queue check-off ("انجام شد"), settled for the synthetic
  /// [AppViewModel.quickReviewMinutes] credit rather than a measured sitting.
  quick('quick');

  const SessionSource(this.dbValue);

  /// The value persisted in `review_sessions.source`.
  final String dbValue;

  /// Parses a stored value; anything unrecognised is unknown (null) rather
  /// than a guess between the two kinds.
  static SessionSource? fromDb(String? value) {
    if (value == null) return null;
    for (final source in SessionSource.values) {
      if (source.dbValue == value) return source;
    }
    return null;
  }
}
