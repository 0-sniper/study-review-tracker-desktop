// Adversarial probe for mission B4's real entry point
// (AnalyticsService.calculateInsights feeds SmartRecommender.recommend), not
// just the weights the other tests pin. The boundaries probed here are the
// ones the change itself made reachable:
//
// - the flagged-empty legacy board (the former 1/seed interval is now a flat
//   zero - the pass must hold together, not throw);
// - *future* session endings (sync can stamp an end_time past the reference;
//   inDays flips negative and a 0-1 signal must clamp, not corrupt);
// - malformed zero-length rows (duration 0, so the digest never counts as
//   flagged review history);
// - a digest whose length disagrees with its rated row (the elapsed basis
//   reads the digest, the interval comes from the rated replay);
// - NaN/double.infinity leaking out of the published signals map, which the
//   stats card formats without a numeric guard.
//
// Written as probes: each expect names the boundary it attacks.

import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/features/statistics/models/range_stats.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/shared/models/session_digest.dart';
import 'package:study_review_tracker/features/review/services/adaptive_memory_service.dart';
import 'package:study_review_tracker/features/statistics/services/analytics_service.dart';
import 'package:study_review_tracker/features/statistics/services/smart_recommender.dart';

void main() {
  final base = DateTime(2026, 9, 1);
  final reference = base.add(const Duration(days: 40));

  const lessons = [
    Lesson(lessonId: 1, name: 'شیمی', createdAt: '2026-01-01T00:00:00Z'),
    Lesson(lessonId: 2, name: 'فیزیک', createdAt: '2026-01-01T00:00:00Z'),
  ];

  SessionDigest digest(
    int lessonId,
    DateTime startedAt, {
    int length = 1800,
    bool? countsAsReview,
  }) =>
      SessionDigest(
        lessonId: lessonId,
        startedAt: startedAt,
        durationSeconds: length,
        countsAsReview: countsAsReview,
      );

  ReviewSession graded(int lessonId, DateTime startedAt, int quality) =>
      ReviewSession(
        lessonId: lessonId,
        startTime: startedAt.toIso8601String(),
        endTime: startedAt.add(const Duration(minutes: 30)).toIso8601String(),
        durationSeconds: 1800,
        countsAsReview: true,
        quality: quality,
        createdAt: startedAt.toIso8601String(),
      );

  AnalyticsInsights insights([
    List<LessonRecommendation>? recommendations,
  ]) =>
      AnalyticsInsights(
        learningVelocity: 0,
        consistencyScore: 0,
        peakStudyHour: null,
        forgettingRiskLessons: 0,
        efficiencyTrend: EfficiencyTrend.stable,
        averageSessionMinutes: 0,
        studyStreakDays: 0,
        longestStreakDays: 0,
        weekOverWeekReviewChangePercent: null,
        observedDays: 41,
        recommendations: recommendations ?? const [],
      );

  List<SmartRecommendation> runLegacyPass({
    required List<SessionDigest> digests,
    required List<ReviewSession> rated,
    List<LessonRecommendation>? recommendations,
    DateTime? now,
  }) {
    final clock = now ?? reference;
    return SmartRecommender(adaptiveMemory: const AdaptiveMemoryService())
        .recommend(
      lessons: lessons,
      sessions: digests,
      dailyActivity: const [],
      rangeStats: RangeStats.forRange(
        range: StatsRange.quarter,
        digests: digests,
        lessons: lessons,
        now: clock,
      ),
      insights: insights(recommendations),
      baseIntervalsDays: const [1, 3, 7, 14, 30],
      ratedSessions: rated,
      now: clock,
    );
  }

  group('legacy due signal at its real boundaries', () {
    test('explicitly unflagged study sessions do not create due history', () {
      const warning = LessonRecommendation(
        lessonId: 1,
        lessonName: 'شیمی',
        retentionEstimate: 0.3,
        daysSinceLastReview: 20,
        reviewCount: 1,
        urgency: RetentionUrgency.moderate,
        message: 'در معرض فراموشی',
        reason: RecommendationReason.forgetting,
      );
      final startedAt = reference.subtract(const Duration(days: 10));
      final studyOnly = runLegacyPass(
        digests: [digest(1, startedAt, countsAsReview: false)],
        rated: const [],
        recommendations: [warning],
      );
      final recordedReview = runLegacyPass(
        digests: [digest(1, startedAt, countsAsReview: true)],
        rated: const [],
        recommendations: [warning],
      );

      expect(studyOnly, hasLength(1));
      expect(studyOnly.single.signals['dueSoon'], 0.0);
      expect(recordedReview, hasLength(1));
      expect(recordedReview.single.signals['dueSoon'], greaterThan(0.0));
    });

    test('a board whose rows are all non-review lengths yields nothing', () {
      // Every digest carries duration 0: no lesson has flagged history, so
      // the flagged-empty branch must keep the pass afloat and empty.
      final out = runLegacyPass(
        digests: [
          digest(1, base, length: 0),
          digest(2, base, length: 0),
        ],
        rated: [graded(1, base, 1), graded(2, base, 1)],
      );
      expect(out, isEmpty);
    });

    test('a future session ending clamps at zero, never flips negative', () {
      // Sync can stamp an end_time past the reference clock. elapsed runs
      // negative -> the score must clamp to 0, not publish a negative due.
      // The forgetting warning keeps the lesson on the board so the clamped
      // value itself is observable instead of being inferred straight from
      // whether the lesson was listed.
      final futureEnd = reference.add(const Duration(days: 5));
      final out = runLegacyPass(
        digests: [digest(1, futureEnd.subtract(const Duration(minutes: 30)))],
        rated: [
          graded(1, futureEnd.subtract(const Duration(minutes: 30)), 1),
        ],
        recommendations: [
          const LessonRecommendation(
            lessonId: 1,
            lessonName: 'شیمی',
            retentionEstimate: 0.3,
            daysSinceLastReview: 0,
            reviewCount: 1,
            urgency: RetentionUrgency.moderate,
            message: 'در معرض فراموشی',
            reason: RecommendationReason.forgetting,
          ),
        ],
      );
      expect(out, hasLength(1));
      final due = out.single.signals['dueSoon']!;
      expect(due.isNaN, isFalse);
      expect(due == 0.0, isTrue, reason: 'expected a clamped 0, got $due');
    });

    test('a digest shorter than its rated row stays inside [0,1]', () {
      final out = runLegacyPass(
        digests: [digest(1, reference.subtract(const Duration(days: 10)))],
        rated: [graded(1, base, 1)],
      );
      expect(out, hasLength(1));
      final due = out.single.signals['dueSoon']!;
      expect(due.isNaN, isFalse);
      expect(due, inInclusiveRange(0.0, 1.0));
    });
  });

  group('the published maps cannot leak NaN to the card', () {
    test('every published signal and score is finite for all personas', () {
      final digests = [
        digest(1, base),
        digest(1, base.add(const Duration(days: 10))),
        digest(1, reference.subtract(const Duration(minutes: 30))),
        digest(2, base),
        digest(2, reference.subtract(const Duration(days: 5))),
      ];
      final rated = [
        graded(1, base, 0),
        graded(1, base.add(const Duration(days: 10)), 1),
        graded(2, base, 1),
        graded(2, reference.subtract(const Duration(days: 5)), 2),
      ];
      for (final persona in StudyPersona.values) {
        final out = SmartRecommender(
          persona: persona,
          adaptiveMemory: const AdaptiveMemoryService(),
        ).recommend(
          lessons: lessons,
          sessions: digests,
          dailyActivity: const [],
          rangeStats: RangeStats.forRange(
            range: StatsRange.quarter,
            digests: digests,
            lessons: lessons,
            now: reference,
          ),
          insights: insights(),
          baseIntervalsDays: const [1, 3, 7, 14, 30],
          ratedSessions: rated,
          now: reference,
        );
        for (final rec in out) {
          for (final entry in rec.signals.entries) {
            expect(
              entry.value.isNaN,
              isFalse,
              reason: '${persona.name}: ${entry.key} is NaN',
            );
            expect(
              entry.value.isInfinite,
              isFalse,
              reason: '${persona.name}: ${entry.key} is infinite',
            );
            expect(
              entry.value,
              inInclusiveRange(0.0, 1.0),
              reason: '${persona.name}: ${entry.key} out of range',
            );
          }
          expect(rec.score.isNaN, isFalse, reason: '${persona.name}: score');
          expect(
            rec.score,
            inInclusiveRange(0.0, 1.0),
            reason: '${persona.name}: score out of range',
          );
        }
      }
    });
  });
}
