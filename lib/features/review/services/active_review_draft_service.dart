import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// An unfinished review session, persisted every ~30s while a session runs.
///
/// Restoring only rebuilds the in-memory timer state - it never inserts a
/// database row - so a recovered session cannot be double-counted. The saved
/// row appears exactly once, when the user later stops the session through
/// the normal [stop] path (which also settles the timed queue source once).
class ActiveReviewDraft {
  const ActiveReviewDraft({
    required this.lessonId,
    required this.title,
    required this.countsAsReview,
    required this.sourceSessionId,
    required this.sessionStartedAt,
    required this.accumulatedSeconds,
    required this.isPaused,
    required this.activeSegmentStartedAt,
    required this.draftSavedAt,
  });

  final int lessonId;
  final String title;
  final bool countsAsReview;
  final int? sourceSessionId;
  final DateTime sessionStartedAt;
  final int accumulatedSeconds;
  final bool isPaused;
  final DateTime? activeSegmentStartedAt;
  final DateTime draftSavedAt;

  /// Active seconds as of the draft save, including the open segment.
  int get activeSecondsAtSave {
    if (isPaused || activeSegmentStartedAt == null) return accumulatedSeconds;
    final partial = draftSavedAt.difference(activeSegmentStartedAt!).inSeconds;
    return (accumulatedSeconds + partial).clamp(0, 1 << 31);
  }

  Map<String, dynamic> toMap() => {
        'lessonId': lessonId,
        'title': title,
        'countsAsReview': countsAsReview,
        'sourceSessionId': sourceSessionId,
        'sessionStartedAt': sessionStartedAt.toIso8601String(),
        'accumulatedSeconds': accumulatedSeconds,
        'isPaused': isPaused,
        'activeSegmentStartedAt': activeSegmentStartedAt?.toIso8601String(),
        'draftSavedAt': draftSavedAt.toIso8601String(),
      };

  static ActiveReviewDraft? fromMap(Map<String, dynamic> map) {
    try {
      final lessonId = map['lessonId'];
      final sessionStartedAt = DateTime.tryParse('${map['sessionStartedAt']}');
      final draftSavedAt = DateTime.tryParse('${map['draftSavedAt']}');
      if (lessonId is! int ||
          sessionStartedAt == null ||
          draftSavedAt == null) {
        return null;
      }
      final accumulated = map['accumulatedSeconds'];
      return ActiveReviewDraft(
        lessonId: lessonId,
        title: '${map['title'] ?? ''}',
        countsAsReview: map['countsAsReview'] == true,
        sourceSessionId: map['sourceSessionId'] is int
            ? map['sourceSessionId'] as int
            : null,
        sessionStartedAt: sessionStartedAt,
        accumulatedSeconds: accumulated is int
            ? accumulated
            : int.tryParse('$accumulated') ?? 0,
        isPaused: map['isPaused'] != false,
        activeSegmentStartedAt: map['activeSegmentStartedAt'] == null
            ? null
            : DateTime.tryParse('${map['activeSegmentStartedAt']}'),
        draftSavedAt: draftSavedAt,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Persists the in-progress session draft on this device only.
class ActiveReviewDraftService {
  const ActiveReviewDraftService();

  static const draftKey = 'active_review_draft_v1';

  Future<void> save(ActiveReviewDraft draft) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(draftKey, jsonEncode(draft.toMap()));
    } catch (_) {
      // Drafts are best-effort: a failed autosave must never interrupt study.
    }
  }

  Future<ActiveReviewDraft?> load() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final raw = preferences.getString(draftKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      return ActiveReviewDraft.fromMap(decoded);
    } catch (_) {
      return null;
    }
  }

  Future<void> clear() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.remove(draftKey);
    } catch (_) {
      // Best-effort, same as save.
    }
  }
}
