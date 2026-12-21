import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/features/data_management/services/backup_service.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/features/review/view_models/active_review_view_model.dart';
import 'package:study_review_tracker/features/statistics/models/recommendation_acceptance.dart';
import 'package:study_review_tracker/features/statistics/services/recommendation_event_service.dart';
import 'package:study_review_tracker/features/sync/services/sync_snapshot.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';

/// The local recommendation-event log: exact transitions, no duplicate
/// outcomes, opt-out, retention, no free text, and acceptance against shown
/// exposures only.
void main() {
  sqfliteFfiInit();

  late AppDatabase database;
  late RecommendationEventService service;
  late DateTime now;

  Future<List<Map<String, Object?>>> rows() =>
      database.db.query(RecommendationEventService.table, orderBy: 'event_id');

  Future<List<String>> kinds() async =>
      [for (final row in await rows()) row['kind']! as String];

  setUp(() async {
    SharedPreferences.setMockInitialValues(const {});
    now = DateTime(2026, 12, 20, 10);
    database = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    service = RecommendationEventService(
      db: database.db,
      clock: () => now,
    );
  });

  tearDown(() async {
    await database.close();
  });

  test('shown -> started -> completed happens once and in order', () async {
    expect(await service.recordStarted(1), isFalse);
    expect(await service.recordCompleted(1), isFalse);
    expect(await service.recordDismissed(1), isFalse);

    expect(
      await service.recordShown(
        lessonId: 1,
        rank: 0,
        reason: 'retention',
        persona: 'balanced',
      ),
      isTrue,
    );
    expect(
      await service.recordShown(
        lessonId: 1,
        rank: 1,
        reason: 'dueSoon',
        persona: 'balanced',
      ),
      isFalse,
    );

    expect(await service.recordCompleted(1), isFalse);
    expect(await service.recordStarted(1), isTrue);
    expect(await service.recordStarted(1), isFalse);
    expect(await service.recordDismissed(1), isFalse);
    expect(await service.recordCompleted(1), isTrue);
    expect(await service.recordCompleted(1), isFalse);

    expect(await kinds(), ['shown', 'started', 'completed']);
    final stored = await rows();
    expect(stored.every((row) => row['lesson_id'] == 1), isTrue);
    expect(stored[0]['rank'], 0);
    expect(stored[0]['reason'], 'retention');
    expect(stored[0]['persona'], 'balanced');
    expect(
      stored[0]['algorithm_version'],
      RecommendationEventService.algorithmVersion,
    );
    // Outcome rows carry the exposure's metadata, not a second free-form copy.
    expect(stored[1]['reason'], 'retention');
    expect(stored[2]['reason'], 'retention');
  });

  test(
      'a shown suggestion can be dismissed once, and a new day is a new '
      'exposure', () async {
    await service.recordShown(
      lessonId: 2,
      rank: 0,
      reason: 'balance',
      persona: 'catchUp',
    );
    expect(await service.recordDismissed(2), isTrue);
    expect(await service.recordDismissed(2), isFalse);
    expect(await service.recordStarted(2), isFalse);
    expect(await service.recordCompleted(2), isFalse);
    expect(await kinds(), ['shown', 'dismissed']);

    now = DateTime(2026, 12, 21, 9);
    expect(
      await service.recordShown(
        lessonId: 2,
        rank: 0,
        reason: 'balance',
        persona: 'catchUp',
      ),
      isTrue,
    );
    expect(await service.recordStarted(2), isTrue);
    expect(await kinds(), ['shown', 'dismissed', 'shown', 'started']);

    final dismissed =
        await service.dismissedLessonIdsOn(DateTime(2026, 12, 20));
    expect(dismissed, {2});
    expect(
      await service.dismissedLessonIdsOn(DateTime(2026, 12, 21)),
      isEmpty,
    );
  });

  test('turning the log off stops writes and stays off across reads', () async {
    expect(await service.loadEnabled(), isTrue);

    await service.setEnabled(false);
    expect(await service.loadEnabled(), isFalse);
    expect(
      await service.recordShown(
        lessonId: 3,
        rank: 0,
        reason: 'streak',
        persona: 'balanced',
      ),
      isFalse,
    );
    expect(await service.recordStarted(3), isFalse);
    expect(await rows(), isEmpty);

    await service.setEnabled(true);
    expect(
      await service.recordShown(
        lessonId: 3,
        rank: 0,
        reason: 'streak',
        persona: 'balanced',
      ),
      isTrue,
    );
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getBool(RecommendationEventService.enabledKey), isTrue);
  });

  test('records older than the retention window are pruned on the next write',
      () async {
    final old =
        now.subtract(const Duration(days: 91)).toUtc().toIso8601String();
    await database.db.insert(RecommendationEventService.table, {
      'occurred_at': old,
      'kind': 'shown',
      'lesson_id': 9,
      'rank': 0,
      'reason': 'retention',
      'persona': 'balanced',
      'algorithm_version': RecommendationEventService.algorithmVersion,
      'created_at': old,
    });

    // Read-only acceptance already scopes to the window even before pruning.
    expect(await service.acceptance(), RecommendationAcceptance.empty);

    await service.recordShown(
      lessonId: 4,
      rank: 0,
      reason: 'retention',
      persona: 'balanced',
    );
    final stored = await rows();
    expect(stored.map((row) => row['lesson_id']), [4]);
  });

  test('acceptance uses shown as the denominator and refuses an empty one',
      () async {
    final empty = await service.acceptance();
    expect(empty, RecommendationAcceptance.empty);
    expect(empty.startRate, isNull);
    expect(empty.completionRate, isNull);
    expect(empty.dismissRate, isNull);

    await service.recordShown(lessonId: 1, rank: 0, reason: 'retention');
    await service.recordShown(lessonId: 2, rank: 0, reason: 'dueSoon');
    await service.recordShown(lessonId: 3, rank: 0, reason: 'balance');
    expect(await service.recordStarted(1), isTrue);
    expect(await service.recordCompleted(1), isTrue);
    expect(await service.recordDismissed(2), isTrue);

    final acceptance = await service.acceptance();
    expect(acceptance.shown, 3);
    expect(acceptance.started, 1);
    expect(acceptance.completed, 1);
    expect(acceptance.dismissed, 1);
    expect(acceptance.startRate, closeTo(1 / 3, 1e-9));
    expect(acceptance.completionRate, closeTo(1 / 3, 1e-9));
    expect(acceptance.dismissRate, closeTo(1 / 3, 1e-9));
  });

  test('no free text is stored and backup/snapshot payloads exclude events',
      () async {
    final lessons = LessonRepository(database.db);
    final lesson = await lessons.create('شیمی', null, null);
    await service.recordShown(
      lessonId: lesson.lessonId!,
      rank: 0,
      reason: 'retention',
      persona: 'balanced',
    );
    final stored = await rows();
    final columns = stored.single.keys.toSet();
    expect(
      columns,
      {
        'event_id',
        'occurred_at',
        'kind',
        'lesson_id',
        'rank',
        'reason',
        'persona',
        'algorithm_version',
        'created_at',
      },
    );
    // Only codes and ids: nothing in the row is a lesson name, note or
    // explanation sentence.
    for (final value in stored.single.values) {
      expect(value, isNot(contains('شیمی')));
      expect(value, isNot(contains('فراموشی')));
    }

    final backupBytes = BackupService.encodeBackupForTest(
      lessons: [lesson],
      sessions: const [],
      lessonSyncIdByLessonId: {lesson.lessonId!: lesson.syncId ?? 'sync-1'},
    );
    final backup = jsonDecode(utf8.decode(backupBytes)) as Map<String, Object?>;
    expect(
      backup.keys.toSet(),
      {'format', 'version', 'exportedAt', 'lessons', 'reviews'},
    );
    expect(utf8.decode(backupBytes), isNot(contains('retention')));

    final snapshot = jsonDecode(
      encodeSyncSnapshot(
        lessons: const [
          {'lesson_id': 1},
        ],
        reviews: const [],
      ),
    ) as Map<String, Object?>;
    expect(
      snapshot.keys.toSet(),
      {'format', 'version', 'createdAt', 'lessons', 'reviews'},
    );
  });

  test('review start and save drive the local lifecycle through the view model',
      () async {
    final lessons = LessonRepository(database.db);
    final reviews = ReviewRepository(database.db);
    final lesson = await lessons.create('شیمی', null, null);
    final started = <int>[];
    final completed = <int>[];
    final viewModel = ActiveReviewViewModel(
      reviewRepository: reviews,
      clock: () => now,
      onSessionStarted: (lessonId) {
        started.add(lessonId);
        unawaited(service.recordStarted(lessonId));
      },
      onSessionCompleted: (lessonId) {
        completed.add(lessonId);
        unawaited(service.recordCompleted(lessonId));
      },
    );
    addTearDown(viewModel.dispose);

    await service.recordShown(
      lessonId: lesson.lessonId!,
      rank: 0,
      reason: 'retention',
      persona: 'balanced',
    );
    viewModel.setLesson(lesson);
    viewModel.start(countsAsReview: true);
    expect(started, [lesson.lessonId]);

    now = now.add(const Duration(minutes: 20));
    expect(await viewModel.stop(), isNull);
    expect(completed, [lesson.lessonId]);

    // The callbacks fired without awaiting; acceptance waits for the serialized
    // writes before it counts.
    final acceptance = await service.acceptance();
    expect(acceptance.started, 1);
    expect(acceptance.completed, 1);
  });
}
