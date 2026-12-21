import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/features/review/models/due_review.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/features/review/services/queue_risk_order.dart';

// The queue's risk order only ever reorders *inside* a due class: the plan's
// dueAt order (overdue first) is the product decision recorded in AGENTS.md,
// and an untrustworthy signal must leave the queue exactly as the scheduler
// built it.
void main() {
  final now = DateTime(2026, 10, 23, 12);

  Lesson lesson(int id) => Lesson(
        lessonId: id,
        name: 'درس $id',
        createdAt: '2026-01-01T00:00:00Z',
      );

  DueReview item(int lessonId, DateTime dueAt, {int round = 1}) => DueReview(
        lesson: lesson(lessonId),
        dueAt: dueAt,
        reviewCount: round,
      );

  List<int> lessonIdsOf(List<DueReview> reviews) => [
        for (final review in reviews) review.lesson.lessonId!,
      ];

  group('riskOrderSchedule', () {
    test('orders by forgetting risk inside each due class', () {
      final schedule = [
        item(1, DateTime(2026, 10, 23, 9)), // risk 0.1
        item(2, DateTime(2026, 10, 23, 9)), // risk 0.9
        item(3, DateTime(2026, 10, 23, 9)), // risk 0.5
        item(4, DateTime(2026, 10, 23, 9)), // risk 0.3
        item(5, DateTime(2026, 10, 23, 9)), // risk 0.7
        // Upcoming items do not count as due; they keep their chronological
        // positions after the due ones.
        item(6, DateTime(2026, 11, 1)),
        item(7, DateTime(2026, 11, 2)),
      ];

      final ordered = riskOrderSchedule(
        schedule: schedule,
        forgettingRiskByLesson: {1: 0.1, 2: 0.9, 3: 0.5, 4: 0.3, 5: 0.7},
        calibrated: true,
        now: now,
      );

      expect(ordered, isNotNull);
      expect(lessonIdsOf(ordered!), [2, 5, 3, 4, 1, 6, 7]);
    });

    test('a low-risk overdue item still outranks anything merely due today',
        () {
      final schedule = [
        item(1, DateTime(2026, 10, 20)), // overdue, nearly secure
        item(2, DateTime(2026, 10, 23, 9)), // due today, about to fade
        item(3, DateTime(2026, 10, 21)), // overdue
        item(4, DateTime(2026, 10, 23, 10)), // due today
        item(5, DateTime(2026, 10, 22)), // overdue
      ];

      final ordered = riskOrderSchedule(
        schedule: schedule,
        forgettingRiskByLesson: {1: 0.02, 2: 0.98, 3: 0.4, 4: 0.5, 5: 0.6},
        calibrated: true,
        now: now,
      );

      // The overdue class owns the front, risk only ordering within it; the
      // today class follows, however urgent its first item is.
      expect(lessonIdsOf(ordered!), [5, 3, 1, 2, 4]);
    });

    test('within one lesson the older debt comes first', () {
      // Same lesson id means the same score; dueAt breaks the tie, so the
      // queue keeps its overdue-debt character inside the lesson.
      final schedule = [
        item(1, DateTime(2026, 10, 23, 11)), // today, newest
        item(2, DateTime(2026, 10, 23, 8)), // today, older
        item(1, DateTime(2026, 10, 22)), // overdue
        item(2, DateTime(2026, 10, 21)), // overdue
        item(3, DateTime(2026, 10, 20)), // overdue
      ];

      final ordered = riskOrderSchedule(
        schedule: schedule,
        forgettingRiskByLesson: {1: 0.5, 2: 0.9, 3: 0.1},
        calibrated: true,
        now: now,
      );

      expect(lessonIdsOf(ordered!), [2, 1, 3, 2, 1]);
    });

    test('the upcoming list stays chronological however risky', () {
      final schedule = [
        for (var i = 1; i <= 5; i++)
          item(i, DateTime(2026, 10, 23, 9)), // due today
        item(6, DateTime(2026, 11, 9)), // far, very risky
        item(7, DateTime(2026, 11, 1)), // near, nearly secure
      ];

      final ordered = riskOrderSchedule(
        schedule: schedule,
        forgettingRiskByLesson: {
          for (var i = 1; i <= 5; i++) i: 0.1,
          6: 0.99,
          7: 0.01,
        },
        calibrated: true,
        now: now,
      );

      // Upcoming is a planning list: nearest first, risk or not.
      expect(lessonIdsOf(ordered!).sublist(5), [7, 6]);
    });

    test('an uncalibrated memory model keeps the plan order', () {
      final schedule = [
        for (var i = 1; i <= 6; i++) item(i, DateTime(2026, 10, 23, 9)),
      ];

      final ordered = riskOrderSchedule(
        schedule: schedule,
        forgettingRiskByLesson: {1: 0.1, 2: 0.9},
        calibrated: false,
        now: now,
      );

      expect(ordered, isNull);
    });

    test('a queue below five due items keeps the plan order', () {
      final schedule = [
        item(1, DateTime(2026, 10, 23, 9)),
        item(2, DateTime(2026, 10, 23, 9)),
        item(3, DateTime(2026, 10, 23, 9)),
        item(4, DateTime(2026, 10, 23, 9)),
        // Upcoming rows do not count as due candidates.
        item(5, DateTime(2026, 11, 1)),
        item(6, DateTime(2026, 11, 2)),
      ];

      final ordered = riskOrderSchedule(
        schedule: schedule,
        forgettingRiskByLesson: {1: 0.9, 2: 0.1},
        calibrated: true,
        now: now,
      );

      expect(ordered, isNull);
    });

    test('no scores at all keeps the plan order', () {
      final schedule = [
        for (var i = 1; i <= 5; i++) item(i, DateTime(2026, 10, 23, 9)),
      ];

      final ordered = riskOrderSchedule(
        schedule: schedule,
        forgettingRiskByLesson: const {},
        calibrated: true,
        now: now,
      );

      expect(ordered, isNull);
    });

    test('a lesson without a score is treated as zero risk, not dropped', () {
      final schedule = [
        item(1, DateTime(2026, 10, 23, 9)),
        item(2, DateTime(2026, 10, 23, 9)),
        item(3, DateTime(2026, 10, 23, 9)),
        item(4, DateTime(2026, 10, 23, 9)),
        item(5, DateTime(2026, 10, 23, 9)),
      ];

      final ordered = riskOrderSchedule(
        schedule: schedule,
        forgettingRiskByLesson: {2: 0.9},
        calibrated: true,
        now: now,
      );

      expect(ordered!.length, 5);
      // The scored lesson leads; everything else keeps its dueAt order.
      expect(lessonIdsOf(ordered), [2, 1, 3, 4, 5]);
    });

    test('equal scores and equal due dates keep the input order', () {
      final sameMoment = DateTime(2026, 10, 23, 9);
      final schedule = [
        for (var i = 1; i <= 5; i++) item(i, sameMoment),
      ];

      final ordered = riskOrderSchedule(
        schedule: schedule,
        forgettingRiskByLesson: {for (var i = 1; i <= 5; i++) i: 0.4},
        calibrated: true,
        now: now,
      );

      expect(lessonIdsOf(ordered!), [1, 2, 3, 4, 5]);
    });
  });
}
