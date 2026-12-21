import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/features/review/services/adaptive_memory_service.dart';
import 'package:study_review_tracker/features/review/services/chain_rounds.dart';
import 'package:study_review_tracker/features/review/services/fsrs.dart';

/// The schedule used to ask for one interval at a time, and every call replayed
/// the lesson's whole rated history - quadratic in the lesson's length. The
/// batch call replays once. This test is the contract that the shortcut changes
/// no number: for every index, the value must equal what the per-prefix call
/// returns.
void main() {
  /// A deterministic, deliberately uneven history: gaps of 3, 9 and 21 days,
  /// missed ratings, a repeated day, and all four grades.
  List<ReviewSession> history(int lessonId, {int count = 14}) {
    final sessions = <ReviewSession>[];
    final base = DateTime.utc(2026, 1, 1, 9);
    var cursor = base;
    for (var i = 0; i < count; i++) {
      cursor = cursor.add(Duration(days: [3, 9, 21][i % 3]));
      final end = cursor;
      final start = end.subtract(Duration(minutes: 20 + i));
      sessions.add(
        ReviewSession(
          sessionId: lessonId * 1000 + i,
          lessonId: lessonId,
          startTime: start.toIso8601String(),
          endTime: end.toIso8601String(),
          durationSeconds: (20 + i) * 60,
          countsAsReview: true,
          quality: i % 5 == 3 ? null : i % 4,
          createdAt: end.toIso8601String(),
        ),
      );
    }
    return sessions;
  }

  void expectSame(
    AdaptiveInterval actual,
    AdaptiveInterval expected,
    int index,
  ) {
    expect(actual.intervalDays, expected.intervalDays, reason: 'index $index');
    expect(
      actual.easeFactor,
      closeTo(expected.easeFactor, 1e-12),
      reason: 'index $index',
    );
    expect(actual.source, expected.source, reason: 'index $index');
  }

  for (final withModel in [true, false]) {
    test(
      'batch intervals equal every per-prefix call (fsrs=$withModel)',
      () {
        final sessions = history(7);
        final rounds = assignChainRounds(sessions);
        final bases = const [7, 30, 90];
        final service = AdaptiveMemoryService(
          fsrs: withModel ? const FSRS() : null,
        );

        final batch = service.intervalsForHistory(
          flaggedSessions: sessions,
          baseIntervalsDays: bases,
          rounds: rounds,
          lessonId: 7,
        );
        expect(batch, hasLength(sessions.length));

        for (var i = 0; i < sessions.length; i++) {
          final expected = service.nextInterval(
            flaggedSessions: sessions.sublist(0, i + 1),
            baseIntervalsDays: bases,
            nextIndex: rounds[i] - 1,
            assignedRounds: rounds.sublist(0, i + 1),
            lessonId: 7,
          );
          expectSame(batch[i], expected, i);
        }
      },
    );
  }

  test('a per-lesson model is the one the batch call uses', () {
    final sessions = history(3);
    final rounds = assignChainRounds(sessions);
    const bases = [7, 14, 30];
    // A fitted-looking model, deliberately different from the defaults, so a
    // batch that silently used the global model would disagree. Built from the
    // published vector and edited in place: the hand-written nineteen-value
    // list this fixture started with went stale the moment FSRS-6 added w19 and
    // w20, and a fixture that hard-codes the parameter count breaks on every
    // engine change instead of describing a model.
    final lessonWeights = List<double>.from(const FSRSParameters().w);
    lessonWeights[2] = 5.5; // initial stability after "good"
    lessonWeights[8] = 0.55; // how fast a success grows stability
    lessonWeights[20] = 0.4; // a faster forgetting-curve decay
    final lessonModel = FSRS(FSRSParameters(w: lessonWeights));
    final service = AdaptiveMemoryService(
      fsrs: const FSRS(),
      fsrsByLesson: {3: lessonModel},
    );

    final batch = service.intervalsForHistory(
      flaggedSessions: sessions,
      baseIntervalsDays: bases,
      rounds: rounds,
      lessonId: 3,
    );
    for (var i = 0; i < sessions.length; i++) {
      final expected = service.nextInterval(
        flaggedSessions: sessions.sublist(0, i + 1),
        baseIntervalsDays: bases,
        nextIndex: rounds[i] - 1,
        assignedRounds: rounds.sublist(0, i + 1),
        lessonId: 3,
      );
      expectSame(batch[i], expected, i);
    }
  });

  test('an empty history is an empty batch', () {
    final intervals =
        const AdaptiveMemoryService(fsrs: FSRS()).intervalsForHistory(
      flaggedSessions: const [],
      baseIntervalsDays: const [7],
      rounds: const [],
    );
    expect(intervals, isEmpty);
  });
}
