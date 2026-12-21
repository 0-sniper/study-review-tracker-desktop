import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/app/app_view_model.dart';
import 'package:study_review_tracker/features/lessons/data/lesson_repository.dart';
import 'package:study_review_tracker/features/review/data/review_repository.dart';
import 'package:study_review_tracker/features/statistics/models/range_stats.dart';
import 'package:study_review_tracker/features/statistics/services/analytics_service.dart';
import 'package:study_review_tracker/features/statistics/services/recommendation_event_service.dart';
import 'package:study_review_tracker/features/statistics/services/smart_recommender.dart';
import 'package:study_review_tracker/shared/data/app_database.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/shared/models/session_digest.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';

const _stats = OverallStats(
  totalLessons: 2,
  totalReviews: 4,
  totalSeconds: 7200,
  mostReviewed: null,
  perLesson: [],
  today: PeriodSummary(label: 'امروز', reviewCount: 0, totalSeconds: 0),
  thisWeek: PeriodSummary(label: 'این هفته', reviewCount: 0, totalSeconds: 0),
  thisMonth: PeriodSummary(label: 'این ماه', reviewCount: 0, totalSeconds: 0),
);

const _insights = AnalyticsInsights(
  learningVelocity: 0.2,
  consistencyScore: 80,
  peakStudyHour: 9,
  forgettingRiskLessons: 0,
  efficiencyTrend: EfficiencyTrend.stable,
  averageSessionMinutes: 24,
  studyStreakDays: 4,
  longestStreakDays: 10,
  weekOverWeekReviewChangePercent: 0,
  recommendations: [],
  smartRecommendations: [],
);

Lesson _lesson(int id, String name) =>
    Lesson(lessonId: id, name: name, createdAt: '2026-01-01T00:00:00Z');

/// The local dismiss feedback now demotes lessons in the smart ranking:
/// bounded, decaying, off with the opt-out, and silent when there is no log.
void main() {
  sqfliteFfiInit();

  late AppDatabase database;
  late RecommendationEventService service;
  late DateTime now;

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

  Future<void> insertDismissed(int lessonId, DateTime at) async {
    final timestamp = at.toUtc().toIso8601String();
    await database.db.insert(RecommendationEventService.table, {
      'occurred_at': timestamp,
      'kind': 'dismissed',
      'lesson_id': lessonId,
      'rank': 0,
      'reason': 'retention',
      'persona': 'balanced',
      'algorithm_version': RecommendationEventService.algorithmVersion,
      'created_at': timestamp,
    });
  }

  group('dismissalPenalties', () {
    test('decays with age, adds up per lesson and clamps at one', () async {
      await insertDismissed(1, now);
      await insertDismissed(1, now.subtract(const Duration(days: 15)));
      await insertDismissed(2, now.subtract(const Duration(days: 10)));
      await insertDismissed(
        3,
        now.subtract(
          const Duration(days: RecommendationEventService.feedbackWindowDays),
        ),
      );

      final penalties = await service.dismissalPenalties(now: now);

      expect(penalties[1], 1.0);
      expect(penalties[2], closeTo(1 - 10 / 30, 1e-9));
      expect(penalties.containsKey(3), isFalse);
    });

    test('an opt-out stops the ranking from reading old rows', () async {
      await insertDismissed(1, now);
      expect((await service.dismissalPenalties(now: now))[1], 1.0);

      await service.setEnabled(false);
      expect(await service.dismissalPenalties(now: now), isEmpty);

      await service.setEnabled(true);
      expect((await service.dismissalPenalties(now: now))[1], 1.0);
    });
  });

  group('SmartRecommender feedback', () {
    List<SmartRecommendation> rank(Map<int, double>? penalties) =>
        SmartRecommender().recommend(
          lessons: [_lesson(1, 'شیمی'), _lesson(2, 'فیزیک')],
          sessions: const [],
          dailyActivity: const [],
          rangeStats: RangeStats.forRange(
            range: StatsRange.week,
            digests: const [],
            lessons: const [],
            now: now,
          ),
          insights: _insights,
          baseIntervalsDays: const [7],
          retentionSignals: const {1: 1.0, 2: 0.4},
          balanceSignals: const {},
          feedbackPenalties: penalties,
          now: now,
        );

    test('a dismiss penalty changes the order of nearby lessons', () {
      final plain = rank(null);
      expect(plain.map((r) => r.lesson.lessonId), [1, 2]);
      expect(plain.every((r) => r.feedbackPenalty == 0), isTrue);

      final penalized = rank(const {1: 1.0});
      expect(penalized.map((r) => r.lesson.lessonId), [2, 1]);
      final demoted = penalized.last;
      expect(demoted.feedbackPenalty, 1.0);
      expect(demoted.signals['feedback'], 1.0);
      expect(
        plain.first.score - demoted.score,
        closeTo(SmartRecommender.feedbackWeight, 1e-9),
      );
    });

    test('the largest penalty cannot hide a lesson with a strong signal', () {
      final strong = SmartRecommender().recommend(
        lessons: [_lesson(1, 'شیمی'), _lesson(2, 'فیزیک')],
        sessions: const [],
        dailyActivity: const [],
        rangeStats: RangeStats.forRange(
          range: StatsRange.week,
          digests: const [],
          lessons: const [],
          now: now,
        ),
        insights: _insights,
        baseIntervalsDays: const [7],
        retentionSignals: const {1: 1.0, 2: 0.4},
        balanceSignals: const {1: 1.0},
        feedbackPenalties: const {1: 1.0},
        now: now,
      );

      // 0.35 + 0.20 - 0.25 = 0.30 is still ahead of lesson 2's 0.14.
      expect(strong.map((r) => r.lesson.lessonId), [1, 2]);
      expect(strong.first.score, closeTo(0.30, 1e-9));
    });
  });

  group('AnalyticsService forwarding', () {
    test('forwards the penalty map into the smart ranking', () {
      final lessons = [_lesson(1, 'شیمی'), _lesson(2, 'فیزیک')];
      final sessions = [
        SessionDigest(
          lessonId: 1,
          startedAt: DateTime(2026, 8, 1, 9),
          durationSeconds: 1800,
        ),
        SessionDigest(
          lessonId: 1,
          startedAt: DateTime(2026, 8, 3, 9),
          durationSeconds: 1800,
        ),
        SessionDigest(
          lessonId: 2,
          startedAt: DateTime(2026, 9, 30, 9),
          durationSeconds: 1800,
        ),
      ];
      AnalyticsInsights run(Map<int, double>? penalties) =>
          AnalyticsService().calculateInsights(
            sessions: sessions,
            dailyActivity: const [],
            overallStats: _stats,
            lessons: lessons,
            now: DateTime(2026, 10, 1, 12),
            baseIntervalsDays: const [7],
            feedbackPenalties: penalties,
          );

      final plain = run(null)
          .smartRecommendations
          .firstWhere((r) => r.lesson.lessonId == 1);
      final penalizedInsights = run(const {1: 0.8});
      final penalized = penalizedInsights.smartRecommendations
          .firstWhere((r) => r.lesson.lessonId == 1);

      expect(plain.feedbackPenalty, 0);
      expect(penalized.feedbackPenalty, closeTo(0.8, 1e-9));
      expect(
        plain.score - penalized.score,
        closeTo(SmartRecommender.feedbackWeight * 0.8, 1e-9),
      );
    });
  });

  group('AppViewModel wiring', () {
    late AppViewModel viewModel;

    setUp(() async {
      SharedPreferences.setMockInitialValues(const {});
      viewModel = AppViewModel(
        lessonRepository: LessonRepository(database.db),
        reviewRepository: ReviewRepository(database.db),
        clock: () => now,
      );
      final lesson1 =
          (await viewModel.lessonRepository.create('شیمی', null, null))
              .lessonId!;
      final lesson2 =
          (await viewModel.lessonRepository.create('فیزیک', null, null))
              .lessonId!;
      final old = DateTime(2026, 12, 1, 9);
      await viewModel.reviewRepository.create(
        lesson1,
        old,
        old.add(const Duration(hours: 1)),
        countsAsReview: true,
        quality: 1,
      );
      final recent = now.subtract(const Duration(hours: 2));
      await viewModel.reviewRepository.create(
        lesson2,
        recent,
        recent.add(const Duration(minutes: 30)),
        countsAsReview: true,
        quality: 1,
      );
    });

    tearDown(() {
      viewModel.dispose();
    });

    SmartRecommendation recFor(int lessonId) =>
        viewModel.analyticsInsights!.smartRecommendations
            .firstWhere((r) => r.lesson.lessonId == lessonId);

    test('refresh loads decayed penalties and the opt-out clears them',
        () async {
      await insertDismissed(1, now.subtract(const Duration(days: 1)));

      await viewModel.refresh();
      expect(viewModel.loadError, isNull);
      final expected = 1 - 1 / RecommendationEventService.feedbackWindowDays;
      expect(
        viewModel.recommendationFeedbackPenalties[1],
        closeTo(expected, 1e-9),
      );
      expect(recFor(1).feedbackPenalty, closeTo(expected, 1e-9));

      expect(await viewModel.setRecommendationLoggingEnabled(false), isNull);
      expect(viewModel.recommendationFeedbackPenalties, isEmpty);
      expect(recFor(1).feedbackPenalty, 0);

      expect(await viewModel.setRecommendationLoggingEnabled(true), isNull);
      expect(
        viewModel.recommendationFeedbackPenalties[1],
        closeTo(expected, 1e-9),
      );
      expect(recFor(1).feedbackPenalty, closeTo(expected, 1e-9));
    });

    test('dismissing the top pick records the penalty immediately', () async {
      await viewModel.refresh();
      final top = viewModel.analyticsInsights!.smartRecommendations.first;
      final topId = top.lesson.lessonId!;
      // A dismissal only closes an exposure that was shown today.
      await viewModel.recordRecommendationShown(
        lessonId: topId,
        rank: 0,
        reason: top.primaryReason,
      );

      await viewModel.dismissRecommendation(topId);

      expect(viewModel.dismissedRecommendationLessonIds, contains(topId));
      expect(viewModel.recommendationFeedbackPenalties[topId], 1.0);
      expect(recFor(topId).feedbackPenalty, 1.0);
    });
  });
}
