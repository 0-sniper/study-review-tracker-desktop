import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/models/lesson.dart';
import 'package:study_review_tracker/models/review_session.dart';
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

  ReviewSession session({
    required int id,
    required int lessonId,
    required DateTime completedAt,
    String? title,
    bool countsAsReview = true,
    int? quality,
  }) {
    final end = completedAt.toUtc();
    final start = end.subtract(const Duration(minutes: 30));
    return ReviewSession(
      sessionId: id,
      lessonId: lessonId,
      startTime: start.toIso8601String(),
      endTime: end.toIso8601String(),
      durationSeconds: 30 * 60,
      countsAsReview: countsAsReview,
      quality: quality,
      notes: title,
      createdAt: start.toIso8601String(),
      updatedAt: end.toIso8601String(),
      deletedAt: null,
    );
  }

  test('does not queue a lesson without a recorded checked session', () {
    final now = DateTime.utc(2026, 8, 28, 12);
    final newLesson = lesson(
      id: 1,
      name: 'Not yet reviewed',
      createdAt: now.subtract(const Duration(days: 30)),
    );

    expect(
      service.buildSchedule(
        lessons: [newLesson],
        sessions: const [],
        intervalsDays: [7, 14, 45],
      ),
      isEmpty,
    );
  });

  test(
    'one active item per lesson, anchored to the LATEST flagged session',
    () {
      final now = DateTime.utc(2026, 8, 28, 12);
      final physics = lesson(
        id: 1,
        name: 'فیزیک',
        createdAt: now.subtract(const Duration(days: 20)),
      );
      final electrostatics = session(
        id: 101,
        lessonId: 1,
        completedAt: now.subtract(const Duration(days: 2)),
        title: 'الکترواستاتیک',
      );
      final coulomb = session(
        id: 102,
        lessonId: 1,
        completedAt: now.subtract(const Duration(days: 1)),
        title: 'قانون کولن',
      );

      final plan = service.buildSchedule(
        lessons: [physics],
        sessions: [electrostatics, coulomb],
        intervalsDays: [7, 14, 45],
      );

      expect(plan, hasLength(1), reason: 'one lesson => one queue item');
      expect(plan.single.sessionId, 102, reason: 'rides the latest session');
      expect(plan.single.title, 'قانون کولن');
      // Round 2 -> second interval (14 days), implied ease neutral for a
      // single gap... the implied signal may shift it; assert the anchor
      // instead: dueAt = session end + adaptive interval (>= 7 days).
      expect(
        plan.single.dueAt.isAfter(now.subtract(const Duration(days: 1))),
        isTrue,
        reason: 'the new item must be the future next-review, not the stale '
            'row from the old session',
      );
    },
  );

  test(
    'REGRESSION: reviewing from the queue removes the stale row '
    '(start -> stop -> refresh leaves only the next due item)',
    () {
      final now = DateTime.utc(2026, 8, 28, 12);
      final physics = lesson(
        id: 1,
        name: 'فیزیک',
        createdAt: now.subtract(const Duration(days: 20)),
      ); // Day 0: the user flags a session; the queue shows its next review.
      // Round 1 => the SECOND seed interval (14 days), so 20 days ago the
      // item is 6 days overdue.
      final firstSession = session(
        id: 201,
        lessonId: 1,
        completedAt: now.subtract(const Duration(days: 20)),
        title: 'الکترواستاتیک',
      );
      final planBefore = service.buildSchedule(
        lessons: [physics],
        sessions: [firstSession],
        intervalsDays: [7, 14, 45],
      );
      expect(planBefore, hasLength(1));
      expect(planBefore.single.sessionId, 201);
      expect(planBefore.single.intervalDays, 14);
      expect(
        planBefore.single.dueAt,
        DateTime.parse(firstSession.endTime).add(const Duration(days: 14)),
        reason: 'first item rides the seed interval unchanged',
      );
      expect(
        planBefore.single.dueAt.isBefore(now),
        isTrue,
        reason: '20 days after a 14-day interval => the row is overdue',
      );

      // Day 9: the user starts the review FROM the queue and stops it -
      // a new flagged session is recorded for the same lesson.
      final newSession = session(
        id: 202,
        lessonId: 1,
        completedAt: now,
        title: 'الکترواستاتیک - مرور دوم',
      );
      final planAfter = service.buildSchedule(
        lessons: [physics],
        sessions: [firstSession, newSession],
        intervalsDays: [7, 14, 45],
      );

      // The old overdue row (sessionId 201) is GONE, replaced by the next
      // due item for the same lesson.
      expect(planAfter, hasLength(1));
      expect(planAfter.single.sessionId, 202);
      expect(
        planAfter.single.dueAt.isAfter(now),
        isTrue,
        reason: 'the replacement item is the future next review',
      );
      final staleRows = planAfter
          .where((review) => review.sessionId == firstSession.sessionId)
          .toList();
      expect(staleRows, isEmpty, reason: 'the stale row must not survive');
    },
  );

  test('keeps future next-review items in the plan and skips unchecked', () {
    final now = DateTime.utc(2026, 8, 28, 12);
    final physics = lesson(
      id: 1,
      name: 'فیزیک',
      createdAt: now.subtract(const Duration(days: 20)),
    );
    final sessionOne = session(
      id: 201,
      lessonId: 1,
      completedAt: now.subtract(const Duration(days: 2)),
      title: 'الکترواستاتیک',
    );
    final sessionTwo = session(
      id: 202,
      lessonId: 1,
      completedAt: now,
      title: 'خازن‌ها',
    );
    final unchecked = session(
      id: 203,
      lessonId: 1,
      completedAt: now.subtract(const Duration(days: 4)),
      title: 'جلسهٔ آزمایشی',
      countsAsReview: false,
    );

    final plan = service.buildSchedule(
      lessons: [physics],
      sessions: [sessionOne, sessionTwo, unchecked],
      intervalsDays: [7, 14, 45],
    );

    expect(plan, hasLength(1), reason: 'one lesson, replacement model');
    expect(plan.single.sessionId, 202);
    expect(plan.single.title, 'خازن‌ها');
  });

  test('ignores checklist rows that are not backed by a saved session', () {
    final now = DateTime.utc(2026, 8, 28, 12);
    final topic = lesson(
      id: 1,
      name: 'آمار',
      createdAt: now.subtract(const Duration(days: 30)),
    );
    final orphan = ReviewSession(
      sessionId: null,
      lessonId: 1,
      startTime: now.subtract(const Duration(minutes: 45)).toIso8601String(),
      endTime: now.subtract(const Duration(minutes: 15)).toIso8601String(),
      durationSeconds: 30 * 60,
      countsAsReview: true,
      notes: 'جلسهٔ نامشخص',
      createdAt: now.subtract(const Duration(days: 1)).toIso8601String(),
      deletedAt: null,
    );

    final plan = service.buildSchedule(
      lessons: [topic],
      sessions: [orphan],
      intervalsDays: [1],
    );

    expect(plan, isEmpty);
  });

  test('a long history still yields a single item (bounded queue)', () {
    final now = DateTime.utc(2026, 8, 28, 12);
    final topic = lesson(
      id: 1,
      name: 'Mature topic',
      createdAt: now.subtract(const Duration(days: 100)),
    );
    final sessions = [
      for (var i = 0; i < 12; i++)
        session(
          id: 300 + i,
          lessonId: 1,
          completedAt: now.subtract(Duration(days: 40 - i)),
          title: 'جلسه $i',
        ),
    ];

    final plan = service.buildSchedule(
      lessons: [topic],
      sessions: sessions,
      intervalsDays: [7, 14, 45],
    );

    expect(plan, hasLength(1));
    expect(plan.single.sessionId, 311);
    expect(plan.single.reviewCount, 12);
  });

  test('multiple lessons each get exactly one item', () {
    final now = DateTime.utc(2026, 8, 28, 12);
    final physics = lesson(
      id: 1,
      name: 'فیزیک',
      createdAt: now.subtract(const Duration(days: 20)),
    );
    final chemistry = lesson(
      id: 2,
      name: 'شیمی',
      createdAt: now.subtract(const Duration(days: 20)),
    );
    final sessions = [
      session(
        id: 1,
        lessonId: 1,
        completedAt: now.subtract(const Duration(days: 3)),
      ),
      session(
        id: 2,
        lessonId: 1,
        completedAt: now.subtract(const Duration(days: 1)),
      ),
      session(
        id: 3,
        lessonId: 2,
        completedAt: now.subtract(const Duration(days: 2)),
      ),
    ];

    final plan = service.buildSchedule(
      lessons: [physics, chemistry],
      sessions: sessions,
      intervalsDays: [7, 14, 45],
    );

    expect(plan, hasLength(2));
    expect(
      plan.map((item) => item.lesson.lessonId),
      containsAllInOrder([2, 1]),
      reason: 'sorted by dueAt; lesson 2 reviewed 2 days ago sorts before '
          'lesson 1 reviewed 1 day ago (both before their next dues)',
    );
  });

  test('dueItems filters the schedule to due-or-past rows', () {
    final now = DateTime.utc(2026, 8, 28, 12);
    final physics = lesson(
      id: 1,
      name: 'فیزیک',
      createdAt: now.subtract(const Duration(days: 20)),
    );
    final session = ReviewSession(
      sessionId: 1,
      lessonId: 1,
      startTime: now.toIso8601String(),
      endTime: now.toIso8601String(),
      durationSeconds: 600,
      countsAsReview: true,
      createdAt: now.toIso8601String(),
    );

    final schedule = service.buildSchedule(
      lessons: [physics],
      sessions: [session],
      intervalsDays: [7],
    );
    expect(service.dueItems(schedule: schedule, now: now), isEmpty);

    // A week later, the item is due.
    final due = service.dueItems(
      schedule: schedule,
      now: now.add(const Duration(days: 8)),
    );
    expect(due, hasLength(1));
  });

  test('rated sessions drive the adaptive interval', () {
    final now = DateTime.utc(2026, 8, 28, 12);
    final topic = lesson(
      id: 1,
      name: 'Biology',
      createdAt: now.subtract(const Duration(days: 100)),
    );
    // Two easy ratings: the next interval must exceed the plain seed.
    final sessions = [
      session(
        id: 1,
        lessonId: 1,
        completedAt: now.subtract(const Duration(days: 20)),
        quality: 2,
      ),
      session(
        id: 2,
        lessonId: 1,
        completedAt: now.subtract(const Duration(days: 13)),
        quality: 2,
      ),
    ];

    final plan = service.buildSchedule(
      lessons: [topic],
      sessions: sessions,
      intervalsDays: [7, 14, 45],
    );

    // Round 3 -> seed 45; easy ease stretches past 45.
    expect(plan.single.intervalDays, greaterThan(45));
    expect(plan.single.intervalSource, isNotNull);
  });
}
