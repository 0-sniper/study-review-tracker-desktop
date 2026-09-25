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
    expect(
      service.buildQueue(lessons: [newLesson], sessions: const [], now: now),
      isEmpty,
    );
  });

  test('creates one titled next-review item for each checked session', () {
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

    final queue = service.buildQueue(
      lessons: [physics],
      sessions: [electrostatics, coulomb],
      intervalsDays: [1, 3, 7],
      now: now,
    );

    expect(queue, hasLength(1));
    expect(queue.single.sessionId, 101);
    expect(queue.single.title, 'الکترواستاتیک');
    expect(queue.single.lesson.name, 'فیزیک');
    expect(queue.single.dueAt, now.subtract(const Duration(days: 1)));
  });

  test(
    'keeps future next-review items in the plan and skips unchecked sessions',
    () {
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
        intervalsDays: [1, 3, 7],
      );

      expect(plan, hasLength(2));
      expect(plan.map((item) => item.sessionId), [201, 202]);
      expect(plan[0].dueAt, now.subtract(const Duration(days: 1)));
      expect(plan[1].dueAt, now.add(const Duration(days: 3)));
      expect(plan[1].title, 'خازن‌ها');

      final due = service.buildQueue(
        lessons: [physics],
        sessions: [sessionOne, sessionTwo, unchecked],
        intervalsDays: [1, 3, 7],
        now: now,
      );
      expect(due.map((item) => item.sessionId), [201]);
    },
  );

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
    expect(
      service.buildQueue(lessons: [topic], sessions: [orphan], now: now),
      isEmpty,
    );
  });

  test('uses the final configured interval for later sessions', () {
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
      intervalsDays: [1, 3, 7, 14, 30],
    );

    expect(plan, hasLength(12));
    expect(plan.last.sessionId, 311);
    expect(plan.last.dueAt, now.add(const Duration(days: 1)));
  });

  group('adaptive intervals', () {
    test('doubles the interval with each successive review of a lesson', () {
      final now = DateTime.utc(2026, 8, 28, 12);
      final topic = lesson(
        id: 1,
        name: 'زیست‌شناسی',
        createdAt: now.subtract(const Duration(days: 60)),
      );
      // Four checked sessions, 3/2/1/0 days before "now".
      final completedAtByIndex = [
        for (var i = 0; i < 4; i++) now.subtract(Duration(days: 3 - i)),
      ];
      final sessions = [
        for (var i = 0; i < 4; i++)
          session(
            id: 400 + i,
            lessonId: 1,
            completedAt: completedAtByIndex[i],
            title: 'جلسه $i',
          ),
      ];

      // The fixed intervalsDays list is passed too, to prove it is ignored
      // entirely in adaptive mode, not merely overridden after the fact.
      final plan = service.buildSchedule(
        lessons: [topic],
        sessions: sessions,
        intervalsDays: [999],
        useAdaptiveIntervals: true,
      );

      expect(plan, hasLength(4));
      // Review 1 -> +7d, review 2 -> +14d, review 3 -> +28d, review 4 -> +56d.
      // buildSchedule sorts by dueAt, and these four are already ascending in
      // that order, so plan[i] lines up with completedAtByIndex[i].
      expect(
        plan[0].dueAt,
        completedAtByIndex[0].add(const Duration(days: 7)),
      );
      expect(
        plan[1].dueAt,
        completedAtByIndex[1].add(const Duration(days: 14)),
      );
      expect(
        plan[2].dueAt,
        completedAtByIndex[2].add(const Duration(days: 28)),
      );
      expect(
        plan[3].dueAt,
        completedAtByIndex[3].add(const Duration(days: 56)),
      );
    });

    test('caps the adaptive interval instead of growing without bound', () {
      final now = DateTime.utc(2026, 8, 28, 12);
      final topic = lesson(
        id: 1,
        name: 'ریاضی',
        createdAt: now.subtract(const Duration(days: 400)),
      );
      final completedAtByIndex = [
        for (var i = 0; i < 8; i++) now.subtract(Duration(days: 200 - i * 20)),
      ];
      final sessions = [
        for (var i = 0; i < 8; i++)
          session(
            id: 500 + i,
            lessonId: 1,
            completedAt: completedAtByIndex[i],
            title: 'جلسه $i',
          ),
      ];

      final plan = service.buildSchedule(
        lessons: [topic],
        sessions: sessions,
        intervalsDays: [7, 14, 45],
        useAdaptiveIntervals: true,
      );

      expect(plan, hasLength(8));
      // Review 6 would be 7*2^5=224 days uncapped; the cap holds it at 180,
      // same as every later review.
      expect(
        plan[5].dueAt,
        completedAtByIndex[5].add(const Duration(days: 180)),
      );
      expect(
        plan[6].dueAt,
        completedAtByIndex[6].add(const Duration(days: 180)),
      );
      expect(
        plan[7].dueAt,
        completedAtByIndex[7].add(const Duration(days: 180)),
      );
    });

    test(
      'previewAdaptiveIntervals matches what buildSchedule actually uses',
      () {
        expect(service.previewAdaptiveIntervals(count: 5), [
          7,
          14,
          28,
          56,
          112,
        ]);
      },
    );

    test('still skips checklist rows with no saved session in adaptive mode',
        () {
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
        useAdaptiveIntervals: true,
      );

      expect(plan, isEmpty);
    });
  });
}
