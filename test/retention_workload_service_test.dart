import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/features/review/models/due_review.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/features/review/services/adaptive_memory_service.dart';
import 'package:study_review_tracker/features/review/services/fsrs.dart';
import 'package:study_review_tracker/features/review/services/retention_workload_service.dart';

void main() {
  const service = RetentionWorkloadService();
  final now = DateTime(2026, 11, 8, 12);
  final lesson = Lesson(
    lessonId: 1,
    name: 'فیزیک',
    createdAt: now.toIso8601String(),
  );

  DueReview item({
    required int intervalDays,
    int? unclampedIntervalDays,
    int? baseIntervalDays = 7,
    AdaptiveIntervalSource source = AdaptiveIntervalSource.rated,
  }) {
    return DueReview(
      lesson: lesson,
      dueAt: now.add(Duration(days: intervalDays)),
      lastReviewed: now,
      reviewCount: 1,
      intervalDays: intervalDays,
      unclampedIntervalDays: unclampedIntervalDays ?? intervalDays,
      baseIntervalDays: baseIntervalDays,
      intervalSource: source,
    );
  }

  test('a higher target pulls a rated review into the seven-day horizon', () {
    final schedule = [item(intervalDays: 10)];

    final atNinety = service.estimate(
      schedule: schedule,
      currentRetention: 0.90,
      candidateRetention: 0.90,
      now: now,
      averageSessionMinutes: 12,
    );
    expect(atNinety.reviews, 0);
    expect(atNinety.reviewsPerDay, 0);
    expect(atNinety.minutesPerDay, 0);

    final atNinetyFive = service.estimate(
      schedule: schedule,
      currentRetention: 0.90,
      candidateRetention: 0.95,
      now: now,
      averageSessionMinutes: 12,
    );
    expect(atNinetyFive.reviews, 1);
    expect(atNinetyFive.reviewsPerDay, closeTo(1 / 7, 1e-9));
    expect(atNinetyFive.minutesPerDay, closeTo(12 / 7, 1e-9));
  });

  test('a lower target pushes the same review past the horizon', () {
    final atEighty = service.estimate(
      schedule: [item(intervalDays: 10)],
      currentRetention: 0.90,
      candidateRetention: 0.80,
      now: now,
      averageSessionMinutes: 12,
    );

    expect(atEighty.reviews, 0);
    expect(atEighty.minutesPerDay, 0);
  });

  test('a candidate projection is clamped with the scheduler bounds', () {
    // The scheduler built 28 days from a 7-day seed because the raw FSRS
    // projection was 67 days: 4x7 is the ceiling that actually holds. Lowering
    // the target stretches the raw 67 to ~160, which the scheduler clamps back
    // to 28. Scaling the already-clamped 28 would claim 67 days and hide a
    // review that the scheduler will produce inside a 30-day horizon.
    final capped = DueReview(
      lesson: lesson,
      dueAt: now.add(const Duration(days: 28)),
      lastReviewed: now,
      reviewCount: 1,
      intervalDays: 28,
      unclampedIntervalDays: 67,
      baseIntervalDays: 7,
      intervalSource: AdaptiveIntervalSource.rated,
    );

    final workload = service.estimate(
      schedule: [capped],
      currentRetention: 0.90,
      candidateRetention: 0.80,
      now: now,
      averageSessionMinutes: 10,
      horizonDays: 30,
    );

    expect(workload.reviews, 1);
  });

  test('a candidate projection below the lower bound stays at the bound', () {
    // 7-day seed -> the 0.25x floor rounds to 2 days. A raw 1-day projection
    // at a higher target shrinks to well under a day; the scheduler floors it
    // at 2, so the review is due exactly at the horizon rather than never.
    final floored = DueReview(
      lesson: lesson,
      dueAt: now.add(const Duration(days: 2)),
      lastReviewed: now,
      reviewCount: 1,
      intervalDays: 2,
      unclampedIntervalDays: 1,
      baseIntervalDays: 7,
      intervalSource: AdaptiveIntervalSource.rated,
    );

    final workload = service.estimate(
      schedule: [floored],
      currentRetention: 0.90,
      candidateRetention: 0.97,
      now: now,
      averageSessionMinutes: 10,
      horizonDays: 2,
    );

    expect(workload.reviews, 1);
  });

  test('the projection follows the model\'s own decay, not a constant', () {
    // The bug this pins: the preview used to hard-code FSRS-5's fixed 0.5
    // decay, so a 90% -> 80% move stretched a 3-day raw projection by 2.40x
    // (7 days) no matter which curve the queue actually ran. FSRS-6's default
    // decay of 0.1542 makes the same move a 3.32x stretch (10 days), which
    // falls outside a 9-day horizon. Same item, same targets, two answers -
    // and the queue's answer is the second one.
    final item = DueReview(
      lesson: lesson,
      dueAt: now.add(const Duration(days: 3)),
      lastReviewed: now,
      reviewCount: 1,
      intervalDays: 3,
      unclampedIntervalDays: 3,
      baseIntervalDays: 7,
      intervalSource: AdaptiveIntervalSource.rated,
    );

    final fsrs5 = service.estimate(
      schedule: [item],
      currentRetention: 0.90,
      candidateRetention: 0.80,
      now: now,
      averageSessionMinutes: 10,
      horizonDays: 9,
      fsrs: FSRS(FSRSParameters.legacyFsrs5()),
    );
    final fsrs6 = service.estimate(
      schedule: [item],
      currentRetention: 0.90,
      candidateRetention: 0.80,
      now: now,
      averageSessionMinutes: 10,
      horizonDays: 9,
      fsrs: const FSRS(),
    );

    expect(fsrs5.reviews, 1);
    expect(fsrs6.reviews, 0);
  });

  test('a lesson that owns a curve projects with that curve', () {
    // The students in this test share one schedule, but only the lesson with
    // its own verified FSRS-5 fit should be projected on the 0.5 decay.
    final other = Lesson(
      lessonId: 2,
      name: 'شیمی',
      createdAt: now.toIso8601String(),
    );
    DueReview forLesson(Lesson lesson) => DueReview(
          lesson: lesson,
          dueAt: now.add(const Duration(days: 3)),
          lastReviewed: now,
          reviewCount: 1,
          intervalDays: 3,
          unclampedIntervalDays: 3,
          baseIntervalDays: 7,
          intervalSource: AdaptiveIntervalSource.rated,
        );

    final workload = service.estimate(
      schedule: [forLesson(lesson), forLesson(other)],
      currentRetention: 0.90,
      candidateRetention: 0.80,
      now: now,
      averageSessionMinutes: 10,
      horizonDays: 9,
      fsrs: const FSRS(),
      fsrsByLesson: {1: FSRS(FSRSParameters.legacyFsrs5())},
    );

    // Lesson 1 runs its own 0.5-decay curve (7-day stretch, inside the
    // horizon); lesson 2 runs the aggregate FSRS-6 default (10 days, outside).
    expect(workload.reviews, 1);
  });

  test('the readout separates the current plan from the candidate', () {
    final schedule = [
      item(intervalDays: 10),
      item(
        intervalDays: 3,
        baseIntervalDays: null,
        source: AdaptiveIntervalSource.baseInterval,
      ),
    ];

    final workload = service.estimate(
      schedule: schedule,
      currentRetention: 0.90,
      candidateRetention: 0.95,
      now: now,
      averageSessionMinutes: 12,
    );

    // Only the fixed 3-day item is due at the current target; the 95% target
    // also pulls the rated 10-day item in (10 -> 5 days). The fixed item is
    // not a change the slider can make, so the delta counts one review.
    expect(workload.baselineReviews, 1);
    expect(workload.reviews, 2);
    expect(workload.reviewDelta, 1);
    expect(workload.fixedReviews, 1);
  });

  test('legacy items keep their interval when the target moves', () {
    final schedule = [
      item(
        intervalDays: 10,
        baseIntervalDays: null,
        source: AdaptiveIntervalSource.baseInterval,
      ),
    ];

    final atNinetyFive = service.estimate(
      schedule: schedule,
      currentRetention: 0.90,
      candidateRetention: 0.95,
      now: now,
      averageSessionMinutes: 12,
    );
    final atEighty = service.estimate(
      schedule: schedule,
      currentRetention: 0.90,
      candidateRetention: 0.80,
      now: now,
      averageSessionMinutes: 12,
    );

    expect(atNinetyFive.reviews, 0);
    expect(atEighty.reviews, 0);
  });

  test('the horizon keeps the review time, not just the calendar day', () {
    // Seven days from noon is next week at noon; a review due at 18:00 that
    // day is outside the 168-hour horizon, even though its calendar date is
    // the same as the horizon's date.
    final late = DueReview(
      lesson: lesson,
      dueAt: DateTime(2026, 11, 15, 18),
      lastReviewed: DateTime(2026, 11, 8, 18),
      reviewCount: 1,
      intervalDays: 7,
      intervalSource: AdaptiveIntervalSource.rated,
    );

    final workload = service.estimate(
      schedule: [late],
      currentRetention: 0.90,
      candidateRetention: 0.90,
      now: now,
      averageSessionMinutes: 10,
    );

    expect(workload.reviews, 0);
  });

  test('overdue items count toward the workload', () {
    final overdue = DueReview(
      lesson: lesson,
      dueAt: now.subtract(const Duration(days: 2)),
      lastReviewed: now.subtract(const Duration(days: 12)),
      reviewCount: 1,
      intervalDays: 10,
      intervalSource: AdaptiveIntervalSource.rated,
    );

    final workload = service.estimate(
      schedule: [overdue],
      currentRetention: 0.90,
      candidateRetention: 0.90,
      now: now,
      averageSessionMinutes: 10,
    );

    expect(workload.reviews, 1);
    expect(workload.minutesPerDay, closeTo(10 / 7, 1e-9));
  });

  test('an empty schedule has no workload', () {
    final workload = service.estimate(
      schedule: const [],
      currentRetention: 0.90,
      candidateRetention: 0.95,
      now: now,
      averageSessionMinutes: 0,
    );

    expect(workload.reviews, 0);
    expect(workload.reviewsPerDay, 0);
    expect(workload.minutesPerDay, 0);
  });
}
