import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/shared/data/exceptions.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/shared/utils/time_utils.dart';

/// Covers the repository behaviour that the statistics and history screens
/// depend on. These paths had no tests, and three of the bugs exercised below
/// (local-day bucketing, wall-clock duration on edit, the per-launch backfill)
/// were silent data problems rather than crashes.
void main() {
  sqfliteFfiInit();

  late AppDatabase appDatabase;
  late LessonRepository lessons;
  late ReviewRepository reviews;

  setUp(() async {
    appDatabase = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    lessons = LessonRepository(appDatabase.db);
    reviews = ReviewRepository(appDatabase.db);
  });

  tearDown(() async {
    await appDatabase.close();
  });

  Future<int> createLesson([String name = 'زیست‌شناسی']) async {
    final lesson = await lessons.create(name, null, null);
    return lesson.lessonId!;
  }

  group('getDailyActivity', () {
    test('buckets sessions by local calendar day', () async {
      final lessonId = await createLesson();
      final today = localMidnight(DateTime.now());

      // 00:30 and 23:30 local on the same day. Under UTC bucketing these land
      // on different days for any non-zero offset, and the late one can fall
      // outside the range entirely.
      final earlyMorning = today.add(const Duration(hours: 0, minutes: 30));
      final lateEvening = today.add(const Duration(hours: 23, minutes: 30));

      await reviews.create(
        lessonId,
        earlyMorning,
        earlyMorning.add(const Duration(minutes: 10)),
      );
      await reviews.create(
        lessonId,
        lateEvening,
        lateEvening.add(const Duration(minutes: 20)),
      );

      final activity = await reviews.getDailyActivity(days: 7);

      expect(activity, hasLength(7));
      expect(activity.last.date, today);
      expect(
        activity.last.reviewCount,
        2,
        reason: 'both sessions started on the local day "today"',
      );
      expect(activity.last.totalSeconds, (10 + 20) * 60);
      // No other day picked anything up.
      for (final day in activity.take(6)) {
        expect(
          day.reviewCount,
          0,
          reason: 'unexpected activity on ${day.date}',
        );
      }
    });

    test(
      'keeps yesterday and today activity in their own local buckets',
      () async {
        final lessonId = await createLesson();
        final today = localMidnight(DateTime.now());
        final reference = today.add(const Duration(hours: 12));

        final yesterdayStart = addLocalDays(
          today,
          -1,
        ).add(const Duration(hours: 10));
        await reviews.create(
          lessonId,
          yesterdayStart,
          yesterdayStart.add(const Duration(minutes: 20)),
        );

        final todayMorning = today.add(const Duration(hours: 9));
        await reviews.create(
          lessonId,
          todayMorning,
          todayMorning.add(const Duration(minutes: 18)),
        );
        final todayAfternoon = today.add(const Duration(hours: 14));
        await reviews.create(
          lessonId,
          todayAfternoon,
          todayAfternoon.add(const Duration(minutes: 41)),
        );

        final activity = await reviews.getDailyActivity(
          days: 7,
          now: reference,
        );

        expect(activity[5].date, addLocalDays(today, -1));
        expect(activity[5].totalSeconds, 20 * 60);
        expect(activity[5].reviewCount, 1);
        expect(activity[6].date, today);
        expect(activity[6].totalSeconds, (18 + 41) * 60);
        expect(activity[6].reviewCount, 2);
      },
    );

    test('returns local-midnight dates covering a contiguous range', () async {
      final activity = await reviews.getDailyActivity(days: 28);

      expect(activity, hasLength(28));
      for (final day in activity) {
        expect(day.date.hour, 0);
        expect(day.date.minute, 0);
        expect(day.date.isUtc, isFalse);
      }
      for (var i = 1; i < activity.length; i++) {
        expect(
          activity[i].date,
          addLocalDays(activity[i - 1].date, 1),
          reason: 'days must be consecutive with no gaps or repeats',
        );
      }
      expect(activity.last.date, localMidnight(DateTime.now()));
    });

    test(
      'excludes only soft-deleted sessions from statistics activity',
      () async {
        final lessonId = await createLesson();
        final start =
            localMidnight(DateTime.now()).add(const Duration(hours: 9));

        final counted = await reviews.create(
          lessonId,
          start,
          start.add(const Duration(minutes: 10)),
          countsAsReview: true,
        );
        await reviews.create(
          lessonId,
          start.add(const Duration(hours: 1)),
          start.add(const Duration(hours: 1, minutes: 10)),
          countsAsReview: false,
        );
        final deleted = await reviews.create(
          lessonId,
          start.add(const Duration(hours: 2)),
          start.add(const Duration(hours: 2, minutes: 10)),
        );
        await reviews.delete(deleted.sessionId!);

        final activity = await reviews.getDailyActivity(days: 2);
        expect(activity.last.reviewCount, 2);
        expect(activity.last.totalSeconds, 1200);
        expect(counted.countsAsReview, isTrue);
      },
    );
  });

  group('update', () {
    test('rejects lesson names longer than 200 characters', () async {
      final lessonId = await createLesson();
      final longName = 'الف' * 201;

      expect(
        () => lessons.update(lessonId, longName, null, null),
        throwsA(isA<ValidationException>()),
      );

      final unchanged = await lessons.getById(lessonId);
      expect(unchanged?.name, 'زیست‌شناسی');
    });

    test('preserves the recorded active duration by default', () async {
      final lessonId = await createLesson();
      final start = DateTime.now().subtract(const Duration(hours: 2));
      final end = start.add(const Duration(hours: 1));

      // A one-hour window in which only 10 minutes were actually studied.
      final created = await reviews.create(
        lessonId,
        start,
        end,
        activeDuration: const Duration(minutes: 10),
      );
      expect(created.durationSeconds, 600);

      // Re-saving the same range from the history editor must not turn the
      // 10 active minutes into the full wall-clock hour.
      await reviews.update(created.sessionId!, lessonId, start, end);

      final stored = await reviews.getAll();
      expect(stored.single.durationSeconds, 600);
    });

    test(
      'keeps an explicit duration independent of the new wall-clock range',
      () async {
        final lessonId = await createLesson();
        final start = DateTime.now().subtract(const Duration(hours: 2));
        final created = await reviews.create(
          lessonId,
          start,
          start.add(const Duration(hours: 1)),
          activeDuration: const Duration(minutes: 50),
        );

        // Shrink the range below the stored active duration. Paused time is not
        // part of the wall-clock range semantics of the editor.
        final shorterEnd = start.add(const Duration(minutes: 20));
        await reviews.update(
          created.sessionId!,
          lessonId,
          start,
          shorterEnd,
          durationSeconds: 50 * 60,
        );

        final stored = await reviews.getAll();
        expect(stored.single.durationSeconds, 50 * 60);
      },
    );

    test('rejects a reversed range and a missing session', () async {
      final lessonId = await createLesson();
      final start = DateTime.now().subtract(const Duration(hours: 1));
      final created = await reviews.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 30)),
      );

      expect(
        () => reviews.update(
          created.sessionId!,
          lessonId,
          start,
          start.subtract(const Duration(minutes: 5)),
        ),
        throwsA(isA<ValidationException>()),
      );
      expect(
        () => reviews.update(
          999999,
          lessonId,
          start,
          start.add(const Duration(minutes: 30)),
        ),
        throwsA(isA<ValidationException>()),
      );
    });
  });

  group('review queue flags', () {
    test('removing a queued item preserves the recorded session', () async {
      final lessonId = await createLesson();
      final start = DateTime.now().subtract(const Duration(days: 2));
      final session = await reviews.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 15)),
        countsAsReview: true,
        notes: 'مرور فصل اول',
      );

      await reviews.setCountsAsReview(
        [session.sessionId!],
        countsAsReview: false,
      );

      final stored = await reviews.getAll();
      expect(stored, hasLength(1));
      expect(stored.single.sessionId, session.sessionId);
      expect(stored.single.countsAsReview, isFalse);
      expect(await reviews.getFlaggedSessions(), isEmpty);
    });
  });

  group('soft deletes', () {
    test('hide a lesson\'s reviews from history and stats', () async {
      final lessonId = await createLesson();
      final start = DateTime.now().subtract(const Duration(hours: 1));
      await reviews.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 15)),
      );

      expect(await reviews.getAll(), hasLength(1));

      await lessons.delete(lessonId);

      expect(
        await reviews.getAll(),
        isEmpty,
        reason: 'reviews join on a non-deleted lesson',
      );
      final perLesson = await reviews.getPerLessonStats();
      expect(perLesson, isEmpty);
    });

    test(
      'a deleted lesson\'s sessions also disappear from getDailyActivity '
      'and getPeriodSummary, not just getAll and getPerLessonStats',
      () async {
        // This is the audit's critical issue #2: getPeriodSummary and
        // getDailyActivity previously checked only review_sessions.deleted_at,
        // so a deleted lesson's sessions vanished from history and the all-time
        // totals but stayed in the today/week/month cards, the daily-goal ring,
        // and the heatmap - a daily figure could exceed the app's own lifetime
        // figure. Every read path now shares one predicate
        // (ReviewRepository._activeSessions) that checks both tables.
        final keptLessonId = await createLesson('باقی‌مانده');
        final deletedLessonId = await createLesson('حذف‌شده');
        final start =
            localMidnight(DateTime.now()).add(const Duration(hours: 9));

        await reviews.create(
          keptLessonId,
          start,
          start.add(const Duration(minutes: 10)),
        );
        await reviews.create(
          deletedLessonId,
          start.add(const Duration(hours: 1)),
          start.add(const Duration(hours: 1, minutes: 20)),
        );

        await lessons.delete(deletedLessonId);

        final activity = await reviews.getDailyActivity(days: 1);
        expect(
          activity.single.reviewCount,
          1,
          reason: 'only the kept lesson\'s session should be counted',
        );
        expect(activity.single.totalSeconds, 10 * 60);

        final summary = await reviews.getPeriodSummary(
          'today',
          localMidnight(DateTime.now()),
          addLocalDays(localMidnight(DateTime.now()), 1),
        );
        expect(summary.reviewCount, 1);
        expect(summary.totalSeconds, 10 * 60);
      },
    );
  });

  group('study/review split', () {
    test(
      'flagged sessions land in reviewSeconds, the rest in studySeconds',
      () async {
        final lessonId = await createLesson();
        final start = DateTime.now().subtract(const Duration(hours: 2));
        await reviews.create(
          lessonId,
          start,
          start.add(const Duration(minutes: 10)),
          countsAsReview: true,
        );
        await reviews.create(
          lessonId,
          start.add(const Duration(minutes: 30)),
          start.add(const Duration(minutes: 50)),
        );

        final perLesson = await reviews.getPerLessonStats();
        expect(perLesson.single.totalSeconds, 30 * 60);
        expect(perLesson.single.reviewSeconds, 10 * 60);
        expect(perLesson.single.studySeconds, 20 * 60);

        final summary = await reviews.getPeriodSummary(
          'today',
          localMidnight(DateTime.now()).subtract(const Duration(days: 1)),
          addLocalDays(localMidnight(DateTime.now()), 1),
        );
        expect(summary.totalSeconds, 30 * 60);
        expect(summary.reviewSeconds, 10 * 60);
        expect(summary.studySeconds, 20 * 60);
      },
    );
  });

  group('setCountsAsReview', () {
    test(
      'flags several sessions at once and reports how many changed',
      () async {
        final lessonId = await createLesson();
        final start = DateTime.now().subtract(const Duration(hours: 3));
        final a = await reviews.create(
          lessonId,
          start,
          start.add(const Duration(minutes: 10)),
        );
        final b = await reviews.create(
          lessonId,
          start.add(const Duration(hours: 1)),
          start.add(const Duration(hours: 1, minutes: 10)),
        );
        // Not included in the batch - must stay unflagged.
        await reviews.create(
          lessonId,
          start.add(const Duration(hours: 2)),
          start.add(const Duration(hours: 2, minutes: 10)),
        );

        final updated = await reviews.setCountsAsReview(
          [
            a.sessionId!,
            b.sessionId!,
          ],
          countsAsReview: true,
        );
        expect(updated, 2);

        final flagged = await reviews.getFlaggedSessions();
        expect(
          flagged.map((s) => s.sessionId),
          containsAll([a.sessionId, b.sessionId]),
        );
        expect(flagged, hasLength(2));
      },
    );

    test(
      'can unflag sessions previously flagged, and ignores an empty list',
      () async {
        final lessonId = await createLesson();
        final start = DateTime.now().subtract(const Duration(hours: 1));
        final created = await reviews.create(
          lessonId,
          start,
          start.add(const Duration(minutes: 10)),
          countsAsReview: true,
        );

        expect(await reviews.setCountsAsReview([], countsAsReview: true), 0);

        final updated = await reviews.setCountsAsReview(
          [
            created.sessionId!,
          ],
          countsAsReview: false,
        );
        expect(updated, 1);
        expect(await reviews.getFlaggedSessions(), isEmpty);
      },
    );

    test('never re-flags a soft-deleted session', () async {
      final lessonId = await createLesson();
      final start = DateTime.now().subtract(const Duration(hours: 1));
      final created = await reviews.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 10)),
      );
      await reviews.delete(created.sessionId!);

      final updated = await reviews.setCountsAsReview(
        [
          created.sessionId!,
        ],
        countsAsReview: true,
      );
      expect(updated, 0);
      expect(await reviews.getFlaggedSessions(), isEmpty);
    });
  });

  group('update countsAsReview', () {
    test('changes the flag only when explicitly provided', () async {
      final lessonId = await createLesson();
      final start = DateTime.now().subtract(const Duration(hours: 1));
      final created = await reviews.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 10)),
        countsAsReview: true,
      );

      // Omitting countsAsReview must not silently reset it to false - this
      // was the bug behind manual entry and CSV import hardcoding false.
      await reviews.update(
        created.sessionId!,
        lessonId,
        start,
        start.add(const Duration(minutes: 10)),
      );
      expect(await reviews.getFlaggedSessions(), hasLength(1));

      await reviews.update(
        created.sessionId!,
        lessonId,
        start,
        start.add(const Duration(minutes: 10)),
        countsAsReview: false,
      );
      expect(await reviews.getFlaggedSessions(), isEmpty);
    });
  });

  group('getSessionDigests', () {
    test(
        'carries lesson id, local start time, and duration for the '
        'analytics pass', () async {
      final lessonId = await createLesson();
      final start = DateTime.now().subtract(const Duration(hours: 2));
      final end = start.add(const Duration(minutes: 45));
      await reviews.create(
        lessonId,
        start,
        end,
        activeDuration: const Duration(minutes: 15),
        countsAsReview: true,
        source: SessionSource.timed,
      );

      final digests = await reviews.getSessionDigests();

      expect(digests, hasLength(1));
      expect(digests.single.lessonId, lessonId);
      expect(digests.single.durationSeconds, 15 * 60);
      expect(digests.single.completedAt, end);
      expect(digests.single.completionTime, end);
      expect(digests.single.countsAsReview, isTrue);
      expect(digests.single.source, SessionSource.timed);
      expect(digests.single.startedAt.isUtc, isFalse);
    });

    test('projects the review-queue flag for analytics callers', () async {
      final lessonId = await createLesson();
      final start = DateTime.now().subtract(const Duration(days: 2));
      await reviews.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 10)),
        countsAsReview: false,
      );
      await reviews.create(
        lessonId,
        start.add(const Duration(hours: 1)),
        start.add(const Duration(hours: 1, minutes: 10)),
        countsAsReview: true,
      );

      final flags = (await reviews.getSessionDigests())
          .map((digest) => digest.countsAsReview)
          .toSet();

      expect(flags, {false, true});
    });

    test(
        'excludes soft-deleted sessions and lessons, same as every other '
        'read path', () async {
      final activeLesson = await createLesson('فعال');
      final deletedLesson = await createLesson('حذف‌شده');
      final start = DateTime.now().subtract(const Duration(hours: 1));

      await reviews.create(
        activeLesson,
        start,
        start.add(const Duration(minutes: 10)),
      );
      final deletedSession = await reviews.create(
        activeLesson,
        start.add(const Duration(hours: 1)),
        start.add(const Duration(hours: 1, minutes: 10)),
      );
      await reviews.delete(deletedSession.sessionId!);
      await reviews.create(
        deletedLesson,
        start.add(const Duration(hours: 2)),
        start.add(const Duration(hours: 2, minutes: 10)),
      );
      await lessons.delete(deletedLesson);

      expect(await reviews.getSessionDigests(), hasLength(1));
    });
  });

  group('create', () {
    test('rejects sessions shorter than the configured minimum', () async {
      final lessonId = await createLesson();
      final start = DateTime.now().subtract(const Duration(minutes: 5));

      expect(
        () => reviews.create(
          lessonId,
          start,
          start.add(const Duration(seconds: 1)),
        ),
        throwsA(isA<ValidationException>()),
      );
      expect(
        () => reviews.create(lessonId, start, start),
        throwsA(isA<ValidationException>()),
      );
    });

    test('assigns a sync id and updated_at so the row is syncable', () async {
      final lessonId = await createLesson();
      final start = DateTime.now().subtract(const Duration(minutes: 30));
      final created = await reviews.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 10)),
      );

      expect(created.syncId, isNotNull);
      expect(created.updatedAt, isNotNull);
    });
  });

  group('chain guards', () {
    // A stale queue object (double tap, or a row already settled by the
    // timed session) must not fork the chain: the second completion throws
    // and rolls its insert back instead of recording a duplicate link.
    test('a second completion of the same source throws and adds nothing',
        () async {
      final lessonId = await createLesson();
      final start = DateTime.now().subtract(const Duration(days: 8));
      final source = await reviews.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 20)),
        countsAsReview: true,
      );
      final end = DateTime.now().toUtc();

      await reviews.recordCompletion(
        lessonId: lessonId,
        startTime: end.subtract(const Duration(minutes: 15)),
        endTime: end,
        durationSeconds: 15 * 60,
        nextRound: 2,
        sourceSessionId: source.sessionId!,
      );

      expect(
        () => reviews.recordCompletion(
          lessonId: lessonId,
          startTime: end.subtract(const Duration(minutes: 15)),
          endTime: end,
          durationSeconds: 15 * 60,
          nextRound: 2,
          sourceSessionId: source.sessionId!,
        ),
        throwsA(isA<ValidationException>()),
      );
      expect(await reviews.countSessions(), 2);
    });

    test('create rejects out-of-range quality and round', () async {
      final lessonId = await createLesson();
      final start = DateTime.now().subtract(const Duration(minutes: 30));

      expect(
        () => reviews.create(
          lessonId,
          start,
          start.add(const Duration(minutes: 10)),
          quality: 5,
        ),
        throwsA(isA<ValidationException>()),
      );
      expect(
        () => reviews.create(
          lessonId,
          start,
          start.add(const Duration(minutes: 10)),
          countsAsReview: true,
          reviewRound: 0,
        ),
        throwsA(isA<ValidationException>()),
      );
    });

    test('setQuality and setReviewRound reject out-of-range values', () async {
      final lessonId = await createLesson();
      final start = DateTime.now().subtract(const Duration(minutes: 30));
      final created = await reviews.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 10)),
      );

      expect(
        () => reviews.setQuality(created.sessionId!, 9),
        throwsA(isA<ValidationException>()),
      );
      expect(
        () => reviews.update(
          created.sessionId!,
          lessonId,
          start,
          start.add(const Duration(minutes: 10)),
          reviewRound: -1,
          setReviewRound: true,
        ),
        throwsA(isA<ValidationException>()),
      );
    });
  });

  group('getPage / countSessions', () {
    // The history tab used to load the whole table with a DataTable inside a
    // SingleChildScrollView. Paging, filtering, and sorting now all happen in
    // SQL so a page is correct against the whole table, not just whatever
    // happened to be in memory.
    test('paginates in start_time descending order by default', () async {
      final lessonId = await createLesson();
      final base = DateTime.now().subtract(const Duration(hours: 10));
      for (var i = 0; i < 5; i++) {
        final start = base.add(Duration(hours: i));
        await reviews.create(
          lessonId,
          start,
          start.add(const Duration(minutes: 10)),
        );
      }

      expect(await reviews.countSessions(), 5);

      final firstPage = await reviews.getPage(limit: 2, offset: 0);
      final secondPage = await reviews.getPage(limit: 2, offset: 2);
      final thirdPage = await reviews.getPage(limit: 2, offset: 4);

      expect(firstPage, hasLength(2));
      expect(secondPage, hasLength(2));
      expect(thirdPage, hasLength(1));

      // Newest first, and no row repeated or skipped across pages.
      final allStartTimes = [
        ...firstPage,
        ...secondPage,
        ...thirdPage,
      ].map((s) => s.startTime).toList();
      final sortedDescending = [...allStartTimes]
        ..sort((a, b) => b.compareTo(a));
      expect(allStartTimes, sortedDescending);
      expect(allStartTimes.toSet(), hasLength(5));
    });

    test('filters by lesson id', () async {
      final lessonA = await createLesson('ریاضی');
      final lessonB = await createLesson('شیمی');
      final start = DateTime.now().subtract(const Duration(hours: 1));
      await reviews.create(
        lessonA,
        start,
        start.add(const Duration(minutes: 10)),
      );
      await reviews.create(
        lessonB,
        start,
        start.add(const Duration(minutes: 10)),
      );

      expect(await reviews.countSessions(lessonId: lessonA), 1);
      final page = await reviews.getPage(limit: 10, lessonId: lessonA);
      expect(page.single.lessonId, lessonA);
    });

    test(
      'filters by a search query against the title and the lesson name',
      () async {
        final lessonId = await createLesson('زیست‌شناسی گیاهی');
        final start = DateTime.now().subtract(const Duration(hours: 2));
        await reviews.create(
          lessonId,
          start,
          start.add(const Duration(minutes: 10)),
          notes: 'فصل فتوسنتز',
        );
        await reviews.create(
          lessonId,
          start.add(const Duration(hours: 1)),
          start.add(const Duration(hours: 1, minutes: 10)),
          notes: 'یادداشت بی‌ربط',
        );

        final byTitle = await reviews.getPage(limit: 10, query: 'فتوسنتز');
        expect(byTitle, hasLength(1));
        expect(byTitle.single.notes, contains('فتوسنتز'));

        final byLessonName = await reviews.getPage(limit: 10, query: 'گیاهی');
        expect(
          byLessonName,
          hasLength(2),
          reason: 'both sessions belong to a lesson matching the query',
        );
      },
    );

    test('search folds Arabic codepoint variants of the same word', () async {
      final lessonId = await createLesson('شیمی آلی — اکسایش');
      final start = DateTime.now().subtract(const Duration(hours: 1));
      await reviews.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 10)),
        notes: 'اکسیداسیون الکل‌ها',
      );

      // The same word typed on an Arabic keyboard - every letter is the
      // Arabic codepoint (ي ك), not the Persian one (ی ک).
      final page = await reviews.getPage(limit: 10, query: 'اكسيداسيون');
      expect(page, hasLength(1));
      expect(page.single.notes, contains('اکسیداسیون'));
      expect(await reviews.countSessions(query: 'اكسيداسيون'), 1);
    });

    test(
      'search folds half-spaces, spaces and nothing onto the same match',
      () async {
        final lessonId = await createLesson('زیست\u200Cشناسی گیاهی');
        final start = DateTime.now().subtract(const Duration(hours: 1));
        await reviews.create(
          lessonId,
          start,
          start.add(const Duration(minutes: 10)),
        );

        for (final query in ['زیست\u200Cشناسی', 'زیست شناسی', 'زیستشناسی']) {
          expect(await reviews.countSessions(query: query), 1, reason: query);
        }
      },
    );

    test('search folds Persian and Arabic-Indic digits onto ASCII', () async {
      final lessonId = await createLesson('ریاضی');
      final start = DateTime.now().subtract(const Duration(hours: 1));
      await reviews.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 10)),
        notes: 'تمرین‌های صفحهٔ ۱۲۰',
      );

      expect(await reviews.countSessions(query: 'صفحه 120'), 1);
      expect(await reviews.countSessions(query: 'صفحه ١٢٠'), 1);
      expect(await reviews.countSessions(query: 'صفحهٔ ۱۲۰'), 1);
    });

    test('search matches the lesson category and description', () async {
      // The category is a word neither the name nor the note contains, so
      // the category assertions can only pass through l.category.
      final lesson = await lessons.create(
        'شیمی آلی — اکسایش',
        'کنکور',
        'واکنش‌های اکسایش و کاهش',
      );
      final lessonId = lesson.lessonId!;
      final start = DateTime.now().subtract(const Duration(hours: 1));
      await reviews.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 10)),
        notes: 'یادداشت بی‌ربط',
      );

      expect(await reviews.countSessions(query: 'واکنش‌ها'), 1);
      // Arabic-kaf spelling of the category, which appears nowhere else.
      expect(await reviews.countSessions(query: 'كنكور'), 1);
      // Arabic-yeh spelling of a word the name and the category share.
      expect(await reviews.countSessions(query: 'شيمي'), 1);
      expect(await reviews.countSessions(query: 'فیزیک'), 0);
    });

    test('a query of only separators behaves like no query', () async {
      final lessonId = await createLesson();
      final start = DateTime.now().subtract(const Duration(hours: 2));
      await reviews.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 10)),
      );
      await reviews.create(
        lessonId,
        start.add(const Duration(hours: 1)),
        start.add(const Duration(hours: 1, minutes: 10)),
      );

      expect(await reviews.countSessions(query: '—'), 2);
      expect(await reviews.countSessions(query: '  '), 2);
    });

    test(
      'surrounding whitespace is ignored the way trim() ignored it',
      () async {
        final lessonId = await createLesson('ریاضی');
        final start = DateTime.now().subtract(const Duration(hours: 1));
        await reviews.create(
          lessonId,
          start,
          start.add(const Duration(minutes: 10)),
          notes: 'تمرین‌های صفحهٔ ۱۲۰',
        );

        // Padded or whitespace-only queries come from pasting; the old code
        // trimmed them, and folding alone (which removes only U+0020) must
        // not regress that.
        expect(await reviews.countSessions(query: 'صفحه 120\t'), 1);
        expect(await reviews.countSessions(query: '\t\r\n'), 1);
        expect(await reviews.countSessions(query: '\u00A0'), 1);
      },
    );

    test('wildcard characters match literally, not as patterns', () async {
      final lessonId = await createLesson();
      final start = DateTime.now().subtract(const Duration(hours: 2));
      await reviews.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 10)),
        notes: 'بازده 50% در آزمون',
      );
      await reviews.create(
        lessonId,
        start.add(const Duration(hours: 1)),
        start.add(const Duration(hours: 1, minutes: 10)),
        notes: 'بازده 50 درصد',
      );

      // Under LIKE, "%50%%" also matched the second note; the search must
      // only return the note that actually contains the percent sign.
      final page = await reviews.getPage(limit: 10, query: '50%');
      expect(page, hasLength(1));
      expect(page.single.notes, contains('50%'));
      expect(await reviews.countSessions(query: '50%'), 1);
    });

    test('filters by an inclusive-start, exclusive-end date range', () async {
      final lessonId = await createLesson();
      final today = localMidnight(DateTime.now());
      final yesterday = addLocalDays(today, -1).add(const Duration(hours: 9));
      final todaySession = today.add(const Duration(hours: 9));
      final tomorrow = addLocalDays(today, 1).add(const Duration(hours: 9));

      await reviews.create(
        lessonId,
        yesterday,
        yesterday.add(const Duration(minutes: 10)),
      );
      await reviews.create(
        lessonId,
        todaySession,
        todaySession.add(const Duration(minutes: 10)),
      );
      await reviews.create(
        lessonId,
        tomorrow,
        tomorrow.add(const Duration(minutes: 10)),
      );

      final page = await reviews.getPage(
        limit: 10,
        from: today,
        to: addLocalDays(today, 1),
      );
      expect(page, hasLength(1));
      expect(localMidnight(parseStoredLocalTime(page.single.startTime)), today);
    });

    test('sorts by duration in both directions', () async {
      final lessonId = await createLesson();
      final start = DateTime.now().subtract(const Duration(hours: 3));
      await reviews.create(
        lessonId,
        start,
        start.add(const Duration(minutes: 5)),
      );
      await reviews.create(
        lessonId,
        start.add(const Duration(hours: 1)),
        start.add(const Duration(hours: 1, minutes: 30)),
      );

      final ascending = await reviews.getPage(
        limit: 10,
        sort: SessionSort.duration,
        ascending: true,
      );
      expect(
        ascending.first.durationSeconds,
        lessThan(ascending.last.durationSeconds),
      );

      final descending = await reviews.getPage(
        limit: 10,
        sort: SessionSort.duration,
      );
      expect(
        descending.first.durationSeconds,
        greaterThan(descending.last.durationSeconds),
      );
    });

    test(
      'excludes soft-deleted sessions and lessons the same way getAll does',
      () async {
        final activeLesson = await createLesson('فعال');
        final deletedLesson = await createLesson('حذف‌شده');
        final start = DateTime.now().subtract(const Duration(hours: 1));

        await reviews.create(
          activeLesson,
          start,
          start.add(const Duration(minutes: 10)),
        );
        final deletedSession = await reviews.create(
          activeLesson,
          start.add(const Duration(hours: 1)),
          start.add(const Duration(hours: 1, minutes: 10)),
        );
        await reviews.delete(deletedSession.sessionId!);
        await reviews.create(
          deletedLesson,
          start.add(const Duration(hours: 2)),
          start.add(const Duration(hours: 2, minutes: 10)),
        );
        await lessons.delete(deletedLesson);

        expect(await reviews.countSessions(), 1);
      },
    );
  });

  group('queue review provenance', () {
    test('a flagged recorder session is not a queue review', () async {
      final lessonId = await createLesson();
      final base = DateTime.now().toUtc().subtract(const Duration(hours: 2));

      final row = await reviews.create(
        lessonId,
        base,
        base.add(const Duration(minutes: 10)),
        countsAsReview: true,
      );

      expect(row.queueReviewNo, isNull);
    });

    test('each queue chain counts only its own reviews', () async {
      final lessonId = await createLesson();
      final otherId = await createLesson('شیمی');
      final base = DateTime.now().toUtc().subtract(const Duration(hours: 6));

      final bohr = await reviews.create(
        lessonId,
        base,
        base.add(const Duration(minutes: 10)),
        countsAsReview: true,
        notes: 'مدل اتمی بور',
      );
      final spectrum = await reviews.create(
        lessonId,
        base.add(const Duration(minutes: 20)),
        base.add(const Duration(minutes: 30)),
        countsAsReview: true,
        notes: 'طیف نشری خطی',
      );

      final bohrFirst = await reviews.recordCompletion(
        lessonId: lessonId,
        startTime: base.add(const Duration(hours: 1)),
        endTime: base.add(const Duration(hours: 1, minutes: 10)),
        durationSeconds: 600,
        nextRound: 2,
        sourceSessionId: bohr.sessionId!,
      );
      final spectrumFirst = await reviews.recordCompletion(
        lessonId: lessonId,
        startTime: base.add(const Duration(hours: 2)),
        endTime: base.add(const Duration(hours: 2, minutes: 10)),
        durationSeconds: 600,
        nextRound: 2,
        sourceSessionId: spectrum.sessionId!,
      );

      // Two sessions of the same lesson each start at 1. A lesson-wide
      // counter used to hand the second session the first one's next number.
      expect(bohrFirst.queueReviewNo, 1);
      expect(spectrumFirst.queueReviewNo, 1);

      final bohrSecond = await reviews.recordCompletion(
        lessonId: lessonId,
        startTime: base.add(const Duration(hours: 3)),
        endTime: base.add(const Duration(hours: 3, minutes: 10)),
        durationSeconds: 600,
        nextRound: 3,
        sourceSessionId: bohrFirst.sessionId!,
      );
      final spectrumSecond = await reviews.recordCompletion(
        lessonId: lessonId,
        startTime: base.add(const Duration(hours: 4)),
        endTime: base.add(const Duration(hours: 4, minutes: 10)),
        durationSeconds: 600,
        nextRound: 3,
        sourceSessionId: spectrumFirst.sessionId!,
      );

      // Each chain advances only itself: 1 -> 2, not 1 -> 3.
      expect(bohrSecond.queueReviewNo, 2);
      expect(spectrumSecond.queueReviewNo, 2);

      // A second lesson keeps its own count.
      final otherAnchor = await reviews.create(
        otherId,
        base,
        base.add(const Duration(minutes: 10)),
        countsAsReview: true,
      );
      final otherFirst = await reviews.recordCompletion(
        lessonId: otherId,
        startTime: base.add(const Duration(hours: 1)),
        endTime: base.add(const Duration(hours: 1, minutes: 10)),
        durationSeconds: 600,
        nextRound: 2,
        sourceSessionId: otherAnchor.sessionId!,
      );
      expect(otherFirst.queueReviewNo, 1);
    });
  });

  group('history paging', () {
    // Every page is read with LIMIT/OFFSET, so ties on the sort column decide
    // the page boundary. With no unique key in the ORDER BY, SQLite may hand
    // the tied rows back in any order between two queries, and the same row
    // can be served on page one and page two while another is never served.
    late int alphaId;
    late int betaId;
    late List<int> tiedIds;

    Future<void> seedTiedHistory() async {
      alphaId = await createLesson('الف');
      betaId = await createLesson('ب');
      final shared = DateTime(2026, 5, 10, 9);
      tiedIds = [];
      for (var i = 0; i < 6; i++) {
        // Same start, same length and no note on purpose: every sort column
        // ties, so only the tiebreaker can order these rows.
        final created = await reviews.create(
          i.isEven ? alphaId : betaId,
          shared,
          shared.add(const Duration(minutes: 10)),
        );
        tiedIds.add(created.sessionId!);
      }
    }

    Future<List<int>> pageIds({
      required SessionSort sort,
      required bool ascending,
      int limit = 2,
    }) async {
      final ids = <int>[];
      for (var offset = 0; offset < 6; offset += limit) {
        final page = await reviews.getPage(
          limit: limit,
          offset: offset,
          sort: sort,
          ascending: ascending,
        );
        expect(page, hasLength(limit), reason: '$sort: unexpected short page');
        ids.addAll(page.map((session) => session.sessionId!));
      }
      return ids;
    }

    test('paging through tied rows never repeats or drops one', () async {
      await seedTiedHistory();

      for (final sort in SessionSort.values) {
        for (final ascending in [true, false]) {
          final ids = await pageIds(sort: sort, ascending: ascending);
          expect(
            ids,
            hasLength(tiedIds.length),
            reason: '$sort/$ascending served a row twice',
          );
          expect(
            ids.toSet(),
            tiedIds.toSet(),
            reason: '$sort/$ascending lost a row',
          );
        }
      }
    });

    test('the sort column is followed by the unique row id', () async {
      await seedTiedHistory();

      // Ascending start time with every value equal: the ids decide, ascending.
      expect(
        await pageIds(sort: SessionSort.startTime, ascending: true),
        tiedIds,
      );
      // Descending asks for the opposite end of the same ties.
      expect(
        await pageIds(sort: SessionSort.startTime, ascending: false),
        tiedIds.reversed.toList(),
      );
      expect(
        await pageIds(sort: SessionSort.duration, ascending: false),
        tiedIds.reversed.toList(),
      );
      // ``الف`` sorts before ``ب``; inside each lesson the ids still decide.
      expect(
        await pageIds(sort: SessionSort.lesson, ascending: true),
        [
          tiedIds[0],
          tiedIds[2],
          tiedIds[4],
          tiedIds[1],
          tiedIds[3],
          tiedIds[5],
        ],
      );
    });

    test('two identical page reads return the same order', () async {
      await seedTiedHistory();

      for (final sort in SessionSort.values) {
        final first = await reviews.getPage(limit: 6, sort: sort);
        final second = await reviews.getPage(limit: 6, sort: sort);
        expect(
          second.map((session) => session.sessionId).toList(),
          first.map((session) => session.sessionId).toList(),
          reason: '$sort is not deterministic',
        );
      }
    });
  });
}
