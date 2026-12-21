import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_review_tracker/features/review/services/active_review_draft_service.dart';

void main() {
  test('draft round-trips through a map', () {
    final draft = ActiveReviewDraft(
      lessonId: 7,
      title: 'مشتق',
      countsAsReview: true,
      sourceSessionId: 42,
      sessionStartedAt: DateTime(2026, 9, 1, 10, 0),
      accumulatedSeconds: 600,
      isPaused: false,
      activeSegmentStartedAt: DateTime(2026, 9, 1, 10, 20),
      draftSavedAt: DateTime(2026, 9, 1, 10, 25),
    );

    final restored = ActiveReviewDraft.fromMap(draft.toMap())!;

    expect(restored.lessonId, 7);
    expect(restored.title, 'مشتق');
    expect(restored.sourceSessionId, 42);
    // 600 accumulated + 300 open-segment seconds at save time.
    expect(restored.activeSecondsAtSave, 900);
  });

  test('paused draft keeps only the accumulated seconds', () {
    final draft = ActiveReviewDraft(
      lessonId: 7,
      title: '',
      countsAsReview: false,
      sourceSessionId: null,
      sessionStartedAt: DateTime(2026, 9, 1, 10, 0),
      accumulatedSeconds: 600,
      isPaused: true,
      activeSegmentStartedAt: null,
      draftSavedAt: DateTime(2026, 9, 1, 11, 0),
    );

    expect(draft.activeSecondsAtSave, 600);
  });

  test('draft persists and clears via shared preferences', () async {
    SharedPreferences.setMockInitialValues({});
    const service = ActiveReviewDraftService();
    final draft = ActiveReviewDraft(
      lessonId: 3,
      title: 't',
      countsAsReview: false,
      sourceSessionId: null,
      sessionStartedAt: DateTime(2026, 9, 2, 9),
      accumulatedSeconds: 120,
      isPaused: true,
      activeSegmentStartedAt: null,
      draftSavedAt: DateTime(2026, 9, 2, 9, 30),
    );

    await service.save(draft);
    expect((await service.load())?.lessonId, 3);

    await service.clear();
    expect(await service.load(), isNull);
  });

  test('corrupt payload loads as null instead of throwing', () {
    expect(ActiveReviewDraft.fromMap({'nope': true}), isNull);
  });
}
