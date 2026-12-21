import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/features/review/services/adaptive_memory_service.dart';
import 'package:study_review_tracker/features/review/services/fsrs.dart';
import 'package:study_review_tracker/features/review/services/review_schedule_service.dart';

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
    int? reviewRound,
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
      reviewRound: reviewRound,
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

  test('every flagged session keeps its own item on its own round', () {
    final now = DateTime.utc(2026, 8, 28, 12);
    final physics = lesson(
      id: 1,
      name: 'فیزیک',
      createdAt: now.subtract(const Duration(days: 20)),
    );
    final first = session(
      id: 101,
      lessonId: 1,
      completedAt: now.subtract(const Duration(days: 8)),
      title: 'الکترواستاتیک',
      reviewRound: 1,
    );
    final second = session(
      id: 102,
      lessonId: 1,
      completedAt: now.subtract(const Duration(days: 1)),
      title: 'قانون کولن',
      reviewRound: 2,
    );

    final plan = service.buildSchedule(
      lessons: [physics],
      sessions: [first, second],
      intervalsDays: [7, 14, 45],
    );

    // No collapse: the old debt stays beside the new item. The 7-day gap
    // matches round 1's seed exactly, so the implied ease is neutral.
    expect(plan, hasLength(2));
    expect(plan[0].sessionId, 101);
    expect(plan[0].reviewCount, 1);
    expect(plan[0].intervalDays, 7);
    expect(plan[1].sessionId, 102);
    expect(plan[1].reviewCount, 2);
    expect(plan[1].intervalDays, 14);
    expect(plan[1].title, 'قانون کولن');
  });

  test(
    'REGRESSION: an old overdue debt survives newer reviews '
    '(session 553 stays until it is checked off)',
    () {
      final now = DateTime.utc(2026, 9, 27, 12);
      final biology = lesson(
        id: 2,
        name: 'زیست',
        createdAt: now.subtract(const Duration(days: 60)),
      );
      final old = session(
        id: 553,
        lessonId: 2,
        completedAt: now.subtract(const Duration(days: 16)),
        title: 'اول-رنا نوکلوتید',
        reviewRound: 1,
      );
      final recent = session(
        id: 592,
        lessonId: 2,
        completedAt: now.subtract(const Duration(days: 1)),
        title: 'مرور تازه',
        reviewRound: 2,
      );

      final plan = service.buildSchedule(
        lessons: [biology],
        sessions: [old, recent],
        intervalsDays: [7, 14, 45],
      );

      expect(plan, hasLength(2));
      final stale = plan.firstWhere((item) => item.sessionId == 553);
      expect(stale.dueAt.isBefore(now), isTrue, reason: 'still overdue');
      expect(
        plan.any((item) => item.sessionId == 592),
        isTrue,
        reason: 'the new item coexists, it does not replace',
      );
    },
  );

  test('round-less synced rows continue the chain instead of queuing at null',
      () {
    final now = DateTime.utc(2026, 8, 28, 12);
    final topic = lesson(
      id: 1,
      name: 'شیمی',
      createdAt: now.subtract(const Duration(days: 60)),
    );
    final sessions = [
      session(
        id: 1,
        lessonId: 1,
        completedAt: now.subtract(const Duration(days: 30)),
        reviewRound: 1,
      ),
      session(
        id: 2,
        lessonId: 1,
        completedAt: now.subtract(const Duration(days: 20)),
        reviewRound: 2,
      ),
      // Synced from an older client: no round of its own.
      session(
        id: 3,
        lessonId: 1,
        completedAt: now.subtract(const Duration(days: 2)),
      ),
    ];

    final plan = service.buildSchedule(
      lessons: [topic],
      sessions: sessions,
      intervalsDays: [7, 14, 45],
    );

    expect(plan, hasLength(3));
    expect(plan.last.sessionId, 3);
    expect(plan.last.reviewCount, 3);
    // Round 3 -> seed 45, shifted by the implied ease of the real gaps.
    expect(plan.last.intervalSource, AdaptiveIntervalSource.implied);
    expect(plan.last.intervalDays, greaterThan(40));
  });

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
      reviewRound: 5,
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
      sessions: [sessionOne, unchecked],
      intervalsDays: [7, 14, 45],
    );

    expect(plan, hasLength(1));
    expect(plan.single.sessionId, 201);
    expect(plan.single.reviewCount, 5);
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
      reviewRound: 1,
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

  test('rated sessions drive the adaptive interval of their own round', () {
    final now = DateTime.utc(2026, 8, 28, 12);
    final topic = lesson(
      id: 1,
      name: 'Biology',
      createdAt: now.subtract(const Duration(days: 100)),
    );
    // Two easy ratings ending at round 2: the round-2 item must stretch
    // past its plain seed.
    final sessions = [
      session(
        id: 1,
        lessonId: 1,
        completedAt: now.subtract(const Duration(days: 20)),
        quality: 2,
        reviewRound: 1,
      ),
      session(
        id: 2,
        lessonId: 1,
        completedAt: now.subtract(const Duration(days: 13)),
        quality: 2,
        reviewRound: 2,
      ),
    ];

    final plan = service.buildSchedule(
      lessons: [topic],
      sessions: sessions,
      intervalsDays: [7, 14, 45],
    );

    expect(plan, hasLength(2));
    // Round 2 -> seed 14; easy ease stretches past 14.
    final second = plan.firstWhere((item) => item.sessionId == 2);
    expect(second.intervalDays, greaterThan(14));
    expect(second.intervalSource, AdaptiveIntervalSource.rated);
  });

  test('rated rows carry the raw projection and the base it was clamped to',
      () {
    final now = DateTime.utc(2026, 8, 28, 12);
    final topic = lesson(
      id: 1,
      name: 'Biology',
      createdAt: now.subtract(const Duration(days: 100)),
    );
    final sessions = [
      session(
        id: 1,
        lessonId: 1,
        completedAt: now.subtract(const Duration(days: 20)),
        quality: 2,
        reviewRound: 1,
      ),
      session(
        id: 2,
        lessonId: 1,
        completedAt: now.subtract(const Duration(days: 13)),
        quality: 2,
        reviewRound: 2,
      ),
    ];
    const fsrsSchedule = ReviewScheduleService(
      adaptiveMemoryService: AdaptiveMemoryService(fsrs: FSRS()),
    );

    final plan = fsrsSchedule.buildSchedule(
      lessons: [topic],
      sessions: sessions,
      intervalsDays: [7, 14, 45],
    );

    final second = plan.firstWhere((item) => item.sessionId == 2);
    expect(second.intervalSource, AdaptiveIntervalSource.rated);
    // Round 2 clamps against seed 14; the raw projection must survive the
    // handoff, or the workload preview falls back to scaling a clamped value.
    expect(second.baseIntervalDays, 14);
    expect(second.unclampedIntervalDays, isNotNull);
    final hi = (14 * AdaptiveMemoryService.maxIntervalScale).round();
    expect(second.intervalDays, lessThanOrEqualTo(hi));
  });
}
