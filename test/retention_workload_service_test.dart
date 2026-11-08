import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/models/due_review.dart';
import 'package:study_review_tracker/models/lesson.dart';
import 'package:study_review_tracker/services/adaptive_memory_service.dart';
import 'package:study_review_tracker/services/retention_workload_service.dart';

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
    AdaptiveIntervalSource source = AdaptiveIntervalSource.rated,
  }) {
    return DueReview(
      lesson: lesson,
      dueAt: now.add(Duration(days: intervalDays)),
      lastReviewed: now,
      reviewCount: 1,
      intervalDays: intervalDays,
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

  test('legacy items keep their interval when the target moves', () {
    final schedule = [
      item(intervalDays: 10, source: AdaptiveIntervalSource.baseInterval),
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
