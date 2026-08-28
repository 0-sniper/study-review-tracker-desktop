import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/models/lesson.dart';
import 'package:study_review_tracker/models/statistics.dart';
import 'package:study_review_tracker/services/review_schedule_service.dart';

void main() {
  const service = ReviewScheduleService();

  Lesson lesson({
    required int id,
    required String name,
    required DateTime createdAt,
  }) {
    return Lesson(
      lessonId: id,
      name: name,
      createdAt: createdAt.toUtc().toIso8601String(),
    );
  }

  LessonStats stats({
    required int lessonId,
    required String name,
    required int reviewCount,
    String? lastReviewed,
  }) {
    return LessonStats(
      lessonId: lessonId,
      name: name,
      reviewCount: reviewCount,
      totalSeconds: 0,
      averageSeconds: 0,
      lastReviewed: lastReviewed,
    );
  }

  test('queues first reviews and overdue lessons in urgency order', () {
    final now = DateTime.utc(2026, 8, 28, 12);
    final lessons = [
      lesson(
        id: 1,
        name: 'New topic',
        createdAt: now.subtract(const Duration(days: 10)),
      ),
      lesson(
        id: 2,
        name: 'One review',
        createdAt: now.subtract(const Duration(days: 20)),
      ),
      lesson(
        id: 3,
        name: 'Third review',
        createdAt: now.subtract(const Duration(days: 20)),
      ),
      lesson(
        id: 4,
        name: 'Not due yet',
        createdAt: now.subtract(const Duration(days: 20)),
      ),
    ];
    final statsByLessonId = {
      2: stats(
        lessonId: 2,
        name: 'One review',
        reviewCount: 1,
        lastReviewed: now.subtract(const Duration(days: 4)).toIso8601String(),
      ),
      3: stats(
        lessonId: 3,
        name: 'Third review',
        reviewCount: 3,
        lastReviewed: now.subtract(const Duration(days: 8)).toIso8601String(),
      ),
      4: stats(
        lessonId: 4,
        name: 'Not due yet',
        reviewCount: 2,
        lastReviewed: now.subtract(const Duration(days: 2)).toIso8601String(),
      ),
    };

    final queue = service.buildQueue(
      lessons: lessons,
      statsByLessonId: statsByLessonId,
      now: now,
    );

    expect(queue.map((review) => review.lesson.name), [
      'New topic',
      'One review',
      'Third review',
    ]);
    expect(queue.first.isFirstReview, isTrue);
    expect(queue[1].dueAt, now.subtract(const Duration(days: 3)));
    expect(queue[2].dueAt, now.subtract(const Duration(days: 1)));
  });

  test('uses custom intervals and includes future reviews in the plan', () {
    final now = DateTime.utc(2026, 8, 28, 12);
    final reviewLesson = lesson(
      id: 1,
      name: 'Custom topic',
      createdAt: now.subtract(const Duration(days: 20)),
    );
    final lastReviewed = now.subtract(const Duration(days: 2));

    final plan = service.buildSchedule(
      lessons: [reviewLesson],
      statsByLessonId: {
        1: stats(
          lessonId: 1,
          name: 'Custom topic',
          reviewCount: 1,
          lastReviewed: lastReviewed.toIso8601String(),
        ),
      },
      intervalsDays: [7, 14, 45],
    );

    expect(plan, hasLength(1));
    expect(plan.single.dueAt, lastReviewed.add(const Duration(days: 7)));
    expect(
      service.buildQueue(
        lessons: [reviewLesson],
        statsByLessonId: {
          1: stats(
            lessonId: 1,
            name: 'Custom topic',
            reviewCount: 1,
            lastReviewed: lastReviewed.toIso8601String(),
          ),
        },
        intervalsDays: [7, 14, 45],
        now: now,
      ),
      isEmpty,
    );
  });

  test('uses the 30-day interval for experienced lessons', () {
    final now = DateTime.utc(2026, 8, 28, 12);
    final experiencedLesson = lesson(
      id: 1,
      name: 'Mature topic',
      createdAt: now.subtract(const Duration(days: 100)),
    );
    final lastReviewed = now.subtract(const Duration(days: 31));

    final queue = service.buildQueue(
      lessons: [experiencedLesson],
      statsByLessonId: {
        1: stats(
          lessonId: 1,
          name: 'Mature topic',
          reviewCount: 12,
          lastReviewed: lastReviewed.toIso8601String(),
        ),
      },
      now: now,
    );

    expect(queue, hasLength(1));
    expect(queue.single.dueAt, lastReviewed.add(const Duration(days: 30)));
  });
}
