// Behavioral pins for the recommender's weight surface and its legacy due
// score. Written red-first for mission B4; none of them may be satisfied by
// the normalized() fallback papering over the persona literals.
//
// - Each persona's live weights must sum to exactly 1.0 *as literals*, and
//   the sum is formed without naming the dead goal signal so the pin
//   survives its removal. Today the five collaborating weights include a
//   dead 0.15 everywhere, so every persona sums to 0.85 over live signals.
// - streakContinuity may not out-tune dueSoon or retention: the cap is 0.20
//   per persona (consistencySeeker sits at 0.35 today).
// - The recommendation output must not carry a dead signal key. The 'goal'
//   signal is a constant zero no lesson can move, and publishing a zero
//   every lesson cannot change is data the UI is told to read.
// - The legacy due path (adaptive memory without FSRS) must score elapsed
//   time against the interval, not the inverse of the interval: waiting 25
//   of 30 days is nearly due (not 1/30), and a review finished today leaves
//   nothing due. The FSRS path's retrievability is covered by
//   recommender_grades_test.dart and stays untouched here.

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

  // Legacy mode on purpose: fsrs stays null, so the recommender's due signal
  // runs through the adaptive-memory branch that scores 1.0 / intervalDays.
  const memory = AdaptiveMemoryService();
  const baseIntervals = [1, 2, 7, 14, 30, 60];

  DateTime at(int lessonId, int day) => base.add(Duration(days: day));

  const lessons = [
    Lesson(lessonId: 1, name: 'شیمی', createdAt: '2026-01-01T00:00:00Z'),
    Lesson(lessonId: 2, name: 'فیزیک', createdAt: '2026-01-01T00:00:00Z'),
  ];

  // Lesson 1: four reviews, all graded "normal". Four is deliberate - with
  // flagged.length = 4 the next interval seeds from baseIntervals[4] = 30,
  // and a uniform "normal" grade lifts the ease to exactly 1.0, so the
  // interval is 30 days with nothing left to chance. Its last session starts
  // 24 whole days before the reference, but completes only 23 whole days
  // before it. The elapsed signal must use completion, not start.
  SessionDigest digestAt(DateTime startedAt) => SessionDigest(
        lessonId: 1,
        startedAt: startedAt,
        durationSeconds: 1800,
      );

  // Crossing midnight creates the whole-day boundary that start-time based
  // fallback arithmetic mishandles: the session starts at 23:45 on day 15,
  // which is 24 whole days before the reference, but completes at 00:15 on
  // day 16, only 23 whole days before it.
  final lastNormalEnd = at(1, 15).add(const Duration(days: 1, minutes: 15));
  final lastNormalStart = lastNormalEnd.subtract(const Duration(minutes: 30));

  final flagDays = [0, 5, 10, 15];
  final chemistryDigests = [
    for (final day in flagDays)
      day == 15 ? digestAt(lastNormalStart) : digestAt(at(1, day)),
  ];

  ReviewSession gradedAt(DateTime startedAt, int lessonId, int quality) =>
      ReviewSession(
        lessonId: lessonId,
        startTime: startedAt.toIso8601String(),
        endTime: startedAt.add(const Duration(minutes: 30)).toIso8601String(),
        durationSeconds: 1800,
        countsAsReview: true,
        quality: quality,
        createdAt: startedAt.toIso8601String(),
      );

  final gradedNormals = [
    for (final day in flagDays)
      gradedAt(day == 15 ? lastNormalStart : at(1, day), 1, 1),
  ];

  // Lesson 2: one review that ended at the reference instant, so elapsed is
  // zero. Its single history item seeds from baseIntervals[1] = 2 days.
  final todayDigest = SessionDigest(
    lessonId: 2,
    startedAt: reference.subtract(const Duration(minutes: 30)),
    durationSeconds: 1800,
  );

  // The retention warning keeps lesson 2 on the board even when its due
  // signal is zero, so the pin reads the signal itself instead of inferring
  // it from whether the lesson was listed at all.
  final withForgottenPhysics = [
    const LessonRecommendation(
      lessonId: 2,
      lessonName: 'فیزیک',
      retentionEstimate: 0.4,
      daysSinceLastReview: 0,
      reviewCount: 1,
      urgency: RetentionUrgency.moderate,
      message: 'در معرض فراموشی',
      reason: RecommendationReason.forgetting,
    ),
  ];

  AnalyticsInsights insights([List<LessonRecommendation>? recommendations]) =>
      AnalyticsInsights(
        learningVelocity: 1,
        consistencyScore: 50,
        peakStudyHour: 9,
        forgettingRiskLessons: (recommendations ?? const []).length,
        efficiencyTrend: EfficiencyTrend.stable,
        averageSessionMinutes: 30,
        studyStreakDays: 0,
        longestStreakDays: 0,
        weekOverWeekReviewChangePercent: null,
        observedDays: 41,
        recommendations: recommendations ?? const [],
      );

  List<SmartRecommendation> rank({
    StudyPersona persona = StudyPersona.balanced,
    List<LessonRecommendation>? recommendations,
    bool useAdaptiveMemory = true,
    List<int>? intervals,
  }) {
    final digests = [...chemistryDigests, todayDigest];
    return SmartRecommender(
      persona: persona,
      adaptiveMemory: useAdaptiveMemory ? memory : null,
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
      insights: insights(recommendations),
      baseIntervalsDays: intervals ?? baseIntervals,
      ratedSessions: gradedNormals,
      maxResults: 2,
      now: reference,
    );
  }

  group('each persona owns a complete live-signal partition', () {
    double literalLiveSum(RecommenderWeights w) =>
        w.retentionUrgency + w.balanceNeglect + w.dueSoon + w.streakContinuity;

    for (final persona in StudyPersona.values) {
      test(
        '${persona.name}: the persona literals sum to 1.0 and the streak weight stays at or under 0.20',
        () {
          final weights = RecommenderWeights.forPersona(persona);
          expect(literalLiveSum(weights), closeTo(1.0, 1e-9));
          expect(weights.streakContinuity, lessThanOrEqualTo(0.20));

          // Normalization may only confirm the literals, never repair them.
          expect(
            literalLiveSum(weights.normalized()),
            closeTo(1.0, 1e-9),
          );
          expect(
            weights.normalized().streakContinuity,
            lessThanOrEqualTo(0.20),
          );
        },
      );
    }
  });

  group('the published signals carry no dead signal', () {
    for (final persona in StudyPersona.values) {
      test('${persona.name}: no lesson is tagged with a "goal" signal', () {
        final out = rank(persona: persona);
        expect(out, isNotEmpty);
        for (final rec in out) {
          expect(rec.signals.keys, isNot(contains('goal')));
        }
      });
    }
  });

  group('the legacy due score is elapsed time over the interval', () {
    test('elapsed time starts at session completion, not session start', () {
      final out = rank(
        useAdaptiveMemory: false,
        intervals: const [30],
      );
      final physics = out.firstWhere((r) => r.lesson.lessonId == 1);
      expect(physics.signals['dueSoon'], closeTo(23 / 30, 1e-9));
    });

    test('a lesson reviewed today owes nothing to its own streak of time', () {
      final out = rank(recommendations: withForgottenPhysics);
      final physics = out.firstWhere((r) => r.lesson.lessonId == 2);
      expect(physics.signals['dueSoon'], closeTo(0.0, 1e-9));
    });
  });
}
