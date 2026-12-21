import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/features/statistics/models/range_stats.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/shared/models/session_digest.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/features/review/services/adaptive_memory_service.dart';
import 'package:study_review_tracker/features/statistics/services/analytics_service.dart';
import 'package:study_review_tracker/features/review/services/fsrs.dart';
import 'package:study_review_tracker/features/statistics/services/smart_recommender.dart';

// Behavioural locks for the recommender's due signal: it must rank on the
// recall grades the user actually recorded, not on the assumption that every
// past review was recalled "good".
//
// The two lessons below are identical in every way the old code could see -
// same count, same timestamps, same durations - so the only difference left is
// the recorded grade.
void main() {
  const fsrs = FSRS();
  final base = DateTime(2026, 9, 1);
  final reference = base.add(const Duration(days: 40)); // 20 d after the last
  const lessons = [
    Lesson(lessonId: 1, name: 'ریاضی', createdAt: '2026-01-01T00:00:00Z'),
    Lesson(lessonId: 2, name: 'زیست', createdAt: '2026-01-01T00:00:00Z'),
  ];

  DateTime at(int lessonId, int day) => base.add(Duration(days: day));

  List<SessionDigest> digestsFor(List<int> days) => [
        for (final lesson in lessons)
          for (final day in days)
            SessionDigest(
              lessonId: lesson.lessonId!,
              startedAt: at(lesson.lessonId!, day),
              durationSeconds: 1800,
            ),
      ];

  ReviewSession graded(int lessonId, int day, int quality) => ReviewSession(
        lessonId: lessonId,
        startTime: at(lessonId, day).toIso8601String(),
        endTime: at(lessonId, day)
            .add(const Duration(minutes: 30))
            .toIso8601String(),
        durationSeconds: 1800,
        countsAsReview: true,
        quality: quality,
        createdAt: at(lessonId, day).toIso8601String(),
      );

  /// Lesson 1 is all "normal"; lesson 2 records one "forgot" in the middle.
  final gradedSessions = [
    graded(1, 0, 1),
    graded(1, 10, 1),
    graded(1, 20, 1),
    graded(2, 0, 1),
    graded(2, 10, 0),
    graded(2, 20, 1),
  ];

  List<DailyActivity> daily() {
    final out = <DailyActivity>[];
    for (var i = 0; i <= 40; i++) {
      final day = base.add(Duration(days: i));
      final active = i == 0 || i == 10 || i == 20;
      out.add(
        DailyActivity(
          date: day,
          reviewCount: active ? 2 : 0,
          totalSeconds: active ? 3600 : 0,
        ),
      );
    }
    return out;
  }

  /// The two lessons get the same retention warning, so the only thing that
  /// can separate them is the grade-driven due signal.
  const equalRetention = [
    LessonRecommendation(
      lessonId: 1,
      lessonName: 'ریاضی',
      retentionEstimate: 0.6,
      daysSinceLastReview: 20,
      reviewCount: 3,
      urgency: RetentionUrgency.moderate,
      message: 'در معرض فراموشی',
      reason: RecommendationReason.forgetting,
    ),
    LessonRecommendation(
      lessonId: 2,
      lessonName: 'زیست',
      retentionEstimate: 0.6,
      daysSinceLastReview: 20,
      reviewCount: 3,
      urgency: RetentionUrgency.moderate,
      message: 'در معرض فراموشی',
      reason: RecommendationReason.forgetting,
    ),
  ];

  AnalyticsInsights insightsFor(
    List<LessonRecommendation> recommendations,
  ) =>
      AnalyticsInsights(
        learningVelocity: 1,
        consistencyScore: 50,
        peakStudyHour: 9,
        forgettingRiskLessons: recommendations.length,
        efficiencyTrend: EfficiencyTrend.stable,
        averageSessionMinutes: 30,
        studyStreakDays: 0,
        longestStreakDays: 0,
        weekOverWeekReviewChangePercent: null,
        observedDays: 41,
        recommendations: recommendations,
      );

  List<SmartRecommendation> rank({
    List<ReviewSession>? rated,
    FSRS? withFsrs = fsrs,
    AdaptiveMemoryService? adaptiveMemory,
    Map<int, FSRS>? withLessonModels,
    List<LessonRecommendation> recommendations = const [],
    List<Lesson>? lessonList,
  }) {
    final board = lessonList ?? lessons;
    final digests = digestsFor(const [0, 10, 20]);
    return SmartRecommender(
      fsrs: withFsrs,
      fsrsByLesson: withLessonModels,
      adaptiveMemory: adaptiveMemory,
    ).recommend(
      lessons: board,
      sessions: digests,
      dailyActivity: daily(),
      rangeStats: RangeStats.forRange(
        range: StatsRange.quarter,
        digests: digests,
        lessons: board,
        now: reference,
      ),
      insights: insightsFor(recommendations),
      baseIntervalsDays: const [1, 3, 7, 14, 30],
      ratedSessions: rated,
      maxResults: 2,
      now: reference,
    );
  }

  // The audit once reproduced "a single-lesson pass returns no recommendation"
  // three times. It was a fixture bug: the lesson handed to the pass and the
  // sessions it was given carried different ids, so the recommender correctly
  // saw a lesson with no history at all. A lesson with its own history - the
  // state of every new user - is recommended; only a lesson with no sessions
  // yields nothing, which is the designed "nothing to suggest yet" state.
  group('one-lesson history', () {
    test('a lesson with its own history is still recommended', () {
      final out = rank(lessonList: [lessons.first]);

      expect(out, hasLength(1));
      expect(out.single.lesson.lessonId, 1);
      expect(out.single.score, greaterThan(0));
      expect(out.single.explanation, isNotEmpty);
    });

    test('a lesson with no sessions yields nothing to suggest', () {
      final out = rank(
        lessonList: [
          const Lesson(
            lessonId: 42,
            name: 'درس بدون سابقه',
            createdAt: '2026-01-01T00:00:00Z',
          ),
        ],
      );

      expect(out, isEmpty);
    });
  });

  double dueOf(List<SmartRecommendation> out, int lessonId) =>
      out.firstWhere((r) => r.lesson.lessonId == lessonId).signals['dueSoon']!;

  /// Replays [grades] over the same completion-to-completion gaps and forward
  /// projection the recommender documents, straight through the FSRS class.
  ///
  /// Every session below is half an hour long, so both ends of a session
  /// advance together; the wait still ends at the completion, which is the
  /// instant a due date is anchored on (see `fsrsGapDays`).
  double replayedDue(List<int> grades, [FSRS model = fsrs]) {
    var state = model.initState();
    final last =
        at(1, 10 * (grades.length - 1)).add(const Duration(minutes: 30));
    for (var i = 0; i < grades.length; i++) {
      if (i > 0) {
        state = state.copyWith(
          elapsedDays: 10,
        );
      }
      state = model.repeat(state, FSRSGrade.fromQuality(grades[i])!).state;
    }
    final elapsed = reference.difference(last).inDays;
    final r = model.getRetrievability(state, elapsed);
    return (1 - r).clamp(0.0, 1.0).toDouble();
  }

  group('the due signal uses recorded grades', () {
    test('identical lessons differing only in grade now score differently', () {
      final before = rank();
      final after = rank(rated: gradedSessions);

      // Before: the grade-blind replay cannot tell the two lessons apart.
      expect(dueOf(before, 1), dueOf(before, 2));

      // After: the lesson that records a "forgot" is more due and outranks it.
      expect(dueOf(after, 2), greaterThan(dueOf(after, 1)));
      expect(after.first.lesson.lessonId, 2);
      expect(before.first.lesson.lessonId, 1);
    });

    test('the graded replay is exactly a replay with the real grades', () {
      final after = rank(rated: gradedSessions);
      expect(
        dueOf(after, 2),
        closeTo(replayedDue(const [1, 0, 1]), 1e-9),
      );
      expect(
        dueOf(after, 1),
        closeTo(replayedDue(const [1, 1, 1]), 1e-9),
      );
    });

    FSRS pessimisticModel() {
      final w = List<double>.from(const FSRSParameters().w);
      w[2] = 0.2; // a much slower "good" seed
      w[8] = 0.2; // and slower growth
      return FSRS(FSRSParameters(w: w));
    }

    test('a lesson with its own fitted model drives its own due signal', () {
      final own = pessimisticModel();
      final personalised = rank(
        rated: gradedSessions,
        withLessonModels: {1: own},
      );

      expect(
        dueOf(personalised, 1),
        closeTo(replayedDue(const [1, 1, 1], own), 1e-9),
        reason: 'lesson 1 owns a fitted model and must read it',
      );
      expect(
        dueOf(personalised, 2),
        closeTo(replayedDue(const [1, 0, 1], fsrs), 1e-9),
        reason: 'lesson 2 has no own model and keeps the global one',
      );
      // The map is what moved the number, not a different replay.
      expect(
        dueOf(personalised, 1),
        isNot(closeTo(replayedDue(const [1, 1, 1], fsrs), 1e-9)),
      );
    });

    test('forgettingRiskByLesson honours the same per-lesson map', () {
      final own = pessimisticModel();
      final risks = SmartRecommender(
        fsrs: fsrs,
        fsrsByLesson: {1: own},
      ).forgettingRiskByLesson(
        lessons: lessons,
        sessions: digestsFor(const [0, 10, 20]),
        baseIntervalsDays: const [1, 3, 7, 14, 30],
        ratedSessions: gradedSessions,
        now: reference,
      );

      expect(risks[1], closeTo(replayedDue(const [1, 1, 1], own), 1e-9));
      expect(risks[2], closeTo(replayedDue(const [1, 0, 1], fsrs), 1e-9));
    });

    test('a lesson with too little graded history keeps the old replay', () {
      final before = rank();
      final after = rank(rated: [graded(2, 0, 1)]);

      expect(dueOf(after, 1), dueOf(before, 1));
      expect(dueOf(after, 2), dueOf(before, 2));
    });

    test('an ungraded lesson is untouched when grades are handed over', () {
      final before = rank();
      final after = rank(rated: [graded(2, 0, 0), graded(2, 10, 0)]);

      expect(dueOf(after, 1), dueOf(before, 1));
    });

    test('without grades the old assumed-"good" replay is pinned', () {
      final before = rank();
      var state = fsrs.initState();
      for (final day in const [0, 10, 20]) {
        if (day != 0) state = state.copyWith(elapsedDays: 10);
        state = fsrs.repeat(state, FSRSGrade.good).state;
      }
      // The digest is half an hour long (its own durationSeconds), and the
      // wait is counted from that completion - 19 whole days before the
      // reference, not 20 from the review's start.
      final completion = at(1, 20).add(const Duration(minutes: 30));
      final expected = 1 -
          fsrs.getRetrievability(
            state,
            reference.difference(completion).inDays,
          );
      expect(dueOf(before, 1), closeTo(expected, 1e-9));
    });

    test('the adaptive-memory fallback receives the grades too', () {
      const memory = AdaptiveMemoryService();
      final blind = rank(withFsrs: null, adaptiveMemory: memory);
      final withGrades = rank(
        rated: gradedSessions,
        withFsrs: null,
        adaptiveMemory: memory,
      );

      // One recorded "forgot" out of three pulls the interval to
      // 14 * 0.7^(1/3) = 12 days. That interval expired 19 whole days ago -
      // the legacy wait is measured from the review's end - so the lesson
      // reads fully due, still more due than the gap-derived guess the
      // grade-stripped input could only produce.
      expect(dueOf(withGrades, 2), closeTo(1.0, 1e-9));
      expect(dueOf(withGrades, 2), greaterThan(dueOf(blind, 2)));
    });
  });

  // The stated reason has to be the one the ranking was decided on: the
  // signal whose weighted margin over the next lesson put it there. It used to
  // be the largest signal by magnitude, which let two lessons be told the same
  // story even when the recorded grades were the only thing separating them.
  group('the stated reason explains the rank', () {
    test('two lessons differing only in grade report different reasons', () {
      final blind = rank();
      final after = rank(rated: gradedSessions);

      // Grade-blind: nothing to tell them apart, so they read the same.
      expect(
        blind[0].explanation,
        blind[1].explanation,
      );

      final leader = after.first;
      final other = after[1];
      expect(leader.lesson.lessonId, 2);
      expect(leader.primaryReason, 'dueSoon');
      expect(leader.explanation, isNot(other.explanation));
      expect(leader.explanation, contains('عقب‌تر'));
    });

    test('the reason is the deciding margin, not the biggest signal', () {
      final after = rank(
        rated: gradedSessions,
        recommendations: equalRetention,
      );
      final leader = after.first;

      // Retention is what the leader's score is mostly made of (0.6 * 0.35
      // beats its due contribution), yet the lesson outranks the other one
      // only because of the grades it recorded - so that is the reason
      // shown. The multipliers mirror the balanced persona's weights, so the
      // claim stays the composition the score is actually made of.
      expect(leader.lesson.lessonId, 2);
      expect(leader.signals['retention'], 0.6);
      expect(
        leader.signals['retention']! * 0.35,
        greaterThan(leader.signals['dueSoon']! * 0.30),
      );
      expect(leader.primaryReason, 'dueSoon');
      expect(leader.explanation, contains('عقب‌تر'));
    });

    test('a reason list is never left dangling', () {
      final out = rank(rated: [graded(2, 0, 0), graded(2, 10, 0)]);
      final only = out.singleWhere((r) => r.lesson.lessonId == 2);

      expect(only.explanation, isNot(endsWith(':')));
      expect(only.explanation, isNot(contains('دلایل')));
      expect(only.explanation, isNotEmpty);
    });

    test('every reachable branch has its own sentence', () {
      Map<int, String> reasons(List<LessonRecommendation> recs) => {
            for (final r in rank(
              rated: gradedSessions,
              recommendations: recs,
            ))
              r.lesson.lessonId!: r.primaryReason,
          };

      // A forgetting warning wins for the lesson that carries it: the branch
      // is live, not dead copy.
      final forgetting = reasons(const [
        LessonRecommendation(
          lessonId: 1,
          lessonName: 'ریاضی',
          retentionEstimate: 0.2,
          daysSinceLastReview: 40,
          reviewCount: 3,
          urgency: RetentionUrgency.critical,
          message: 'در خطر فراموشی',
          reason: RecommendationReason.forgetting,
        ),
      ]);
      expect(forgetting[1], 'retention');

      // ...and so does a balance warning.
      final balance = reasons(const [
        LessonRecommendation(
          lessonId: 1,
          lessonName: 'ریاضی',
          retentionEstimate: 0.9,
          daysSinceLastReview: 1,
          reviewCount: 1,
          urgency: RetentionUrgency.moderate,
          message: 'تعادل',
          reason: RecommendationReason.balance,
        ),
      ]);
      expect(balance[1], 'balance');

      // No lesson can ever be explained by a goal: the signal was a dead
      // constant zero and was removed outright, key and copy together.
      final all = rank(rated: gradedSessions);
      expect(all.every((r) => !r.signals.containsKey('goal')), isTrue);
      expect(all.map((r) => r.primaryReason).toSet(), isNot(contains('goal')));
    });
  });
}
