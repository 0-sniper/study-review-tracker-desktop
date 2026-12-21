import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/shared/models/session_digest.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/features/statistics/services/analytics_service.dart';
import 'package:study_review_tracker/features/review/services/fsrs.dart';

/// The retention estimate behind `forgettingRiskLessons` and the deck's
/// urgency ranking used to be a hand-rolled decay that ignored recall grades
/// entirely (`exp(-days / 2*(1+sqrt(reviews)))`). The app does collect grades,
/// and it already ships FSRS for the review queue, so these tests pin the two
/// things that changed: the estimate now reads the grades, and it agrees with
/// the same memory model the scheduler uses. Lessons without enough graded
/// history keep the old numbers exactly.
void main() {
  final service = AnalyticsService();
  const fsrs = FSRS();
  final now = DateTime(2026, 10, 6, 12);

  SessionDigest digest(DateTime start, {int lessonId = 1}) => SessionDigest(
        lessonId: lessonId,
        startedAt: start,
        durationSeconds: 1800,
      );

  ReviewSession rated(
    DateTime start, {
    int? quality,
    int lessonId = 1,
    Duration length = const Duration(minutes: 30),
  }) =>
      ReviewSession(
        lessonId: lessonId,
        startTime: start.toIso8601String(),
        endTime: start.add(length).toIso8601String(),
        durationSeconds: length.inSeconds,
        countsAsReview: true,
        quality: quality,
        createdAt: start.toIso8601String(),
      );

  Lesson lesson(int id, String name) => Lesson(
        lessonId: id,
        name: name,
        createdAt: DateTime(2026, 1, 1).toUtc().toIso8601String(),
      );

  OverallStats stats({required int reviews}) {
    const summary = PeriodSummary(
      label: 'Today',
      reviewCount: 0,
      totalSeconds: 0,
    );
    return OverallStats(
      totalLessons: 2,
      totalReviews: reviews,
      totalSeconds: reviews * 1800,
      mostReviewed: null,
      perLesson: const [],
      today: summary,
      thisWeek: summary,
      thisMonth: summary,
    );
  }

  AnalyticsInsights insightsFor({
    required List<SessionDigest> digests,
    List<ReviewSession>? ratedSessions,
    List<Lesson>? lessons,
    Map<int, FSRS>? fsrsByLesson,
  }) =>
      service.calculateInsights(
        sessions: digests,
        dailyActivity: const [],
        overallStats: stats(reviews: digests.length),
        lessons: lessons ?? [lesson(1, 'شیمی'), lesson(2, 'ریاضی')],
        now: now,
        fsrs: ratedSessions == null ? null : fsrs,
        fsrsByLesson: fsrsByLesson,
        ratedSessions: ratedSessions,
      );

  /// 21 reviews, three days apart, ending 30 days before [now] - a lesson the
  /// user has clearly learned. `quality` grades every one of them.
  List<SessionDigest> wellReviewedDigests({int lessonId = 1, int count = 21}) {
    final last = now.subtract(const Duration(days: 30));
    return [
      for (var i = 0; i < count; i++)
        digest(
          last.subtract(Duration(days: i * 3)),
          lessonId: lessonId,
        ),
    ];
  }

  List<ReviewSession> wellReviewedRated({
    int lessonId = 1,
    int count = 21,
    int quality = 1,
  }) {
    final last = now.subtract(const Duration(days: 30));
    return [
      for (var i = 0; i < count; i++)
        rated(
          last.subtract(Duration(days: i * 3)),
          lessonId: lessonId,
          quality: quality,
        ),
    ];
  }

  group('FSRS-backed retention estimate', () {
    test(
        'a long-studied lesson stops being a false "at risk" alarm once its '
        'grades are used', () {
      final digests = wellReviewedDigests();

      // Without grades the fallback fires: 21 reviews buys a half-life of
      // 2*(1+sqrt(21)) = 11.2 days, so 30 idle days reads as 0.07 retention.
      final heuristic = insightsFor(digests: digests);
      expect(heuristic.forgettingRiskLessons, 1);
      expect(
        heuristic.recommendations.single.retentionEstimate,
        lessThan(0.35), // the documented critical-retention threshold
      );

      // With the same history graded, FSRS knows the lesson is well encoded.
      final graded = insightsFor(
        digests: digests,
        ratedSessions: wellReviewedRated(),
      );
      expect(
        graded.forgettingRiskLessons,
        0,
        reason: '21 graded reviews over two months is not a lesson at risk '
            'of being forgotten after a 30-day break',
      );
      expect(graded.recommendations, isEmpty);
    });

    test('identical counts and gaps rank by grade, not by review count', () {
      // Same shape for both lessons: three reviews three days apart, then 90
      // idle days. The only difference is what the user reported each time.
      final start = now.subtract(const Duration(days: 90 + 6));
      List<SessionDigest> digestsFor(int id) => [
            for (var i = 0; i < 3; i++)
              digest(start.add(Duration(days: i * 3)), lessonId: id),
          ];
      List<ReviewSession> ratedFor(int id, int quality) => [
            for (var i = 0; i < 3; i++)
              rated(
                start.add(Duration(days: i * 3)),
                lessonId: id,
                quality: quality,
              ),
          ];

      final insights = insightsFor(
        digests: [...digestsFor(1), ...digestsFor(2)],
        ratedSessions: [
          ...ratedFor(1, 1), // "normal" every time
          ...ratedFor(2, 0), // "forgot" every time
        ],
      );

      final byLesson = {
        for (final r in insights.recommendations) r.lessonId: r,
      };
      expect(
        insights.forgettingRiskLessons,
        1,
        reason: 'only the repeatedly-forgotten lesson is at risk',
      );
      expect(
        byLesson[2]?.urgency,
        RetentionUrgency.critical,
        reason: 'three "again" grades leave stability under a day, so 90 '
            'idle days is critical',
      );
      expect(
        byLesson.containsKey(1),
        isFalse,
        reason: 'the same schedule graded "normal" is comfortably retained - '
            'the review count alone could never tell these two apart',
      );
    });

    test('a single graded review keeps the old fallback numbers exactly', () {
      final digests = [
        digest(now.subtract(const Duration(days: 10))),
      ];
      final singleGrade = [
        rated(now.subtract(const Duration(days: 10)), quality: 1),
      ];

      final heuristic = insightsFor(digests: digests);
      final thin = insightsFor(digests: digests, ratedSessions: singleGrade);

      // Same lesson, same idle gap - one grade is below the FSRS threshold,
      // so nothing may move.
      expect(
        thin.recommendations.single.retentionEstimate,
        heuristic.recommendations.single.retentionEstimate,
      );
      expect(thin.forgettingRiskLessons, heuristic.forgettingRiskLessons);
    });

    test('unparsable timestamps fall back instead of throwing', () {
      final digests = [digest(now.subtract(const Duration(days: 10)))];
      final broken = [
        const ReviewSession(
          lessonId: 1,
          startTime: 'not-a-date',
          endTime: 'not-a-date',
          durationSeconds: 600,
          countsAsReview: true,
          quality: 1,
          createdAt: '2026-08-01T10:00:00',
        ),
        const ReviewSession(
          lessonId: 1,
          startTime: 'also-not-a-date',
          endTime: 'also-not-a-date',
          durationSeconds: 600,
          countsAsReview: true,
          quality: 2,
          createdAt: '2026-08-02T10:00:00',
        ),
      ];

      final heuristic = insightsFor(digests: digests);
      final fallen = insightsFor(digests: digests, ratedSessions: broken);

      expect(
        fallen.recommendations.single.retentionEstimate,
        heuristic.recommendations.single.retentionEstimate,
      );
    });

    test('the estimate is the FSRS curve at the elapsed gap, not a re-fit', () {
      // Two graded reviews three days apart, then ~600 idle days - long enough
      // under FSRS-6's slower decay that the estimate drops under the moderate
      // threshold and the service reports the number instead of calling the
      // lesson healthy.
      final first = now.subtract(const Duration(days: 603));
      final second = now.subtract(const Duration(days: 600));
      final secondCompleted = second.add(const Duration(minutes: 30));
      final digests = [digest(first), digest(second)];
      final insights = insightsFor(
        digests: digests,
        ratedSessions: [
          rated(first, quality: 1),
          rated(second, quality: 1),
        ],
      );

      // The same replay the scheduler performs: seed on the first grade, then
      // the long-term update across the real completion-to-completion gap
      // (three days; both sessions are half an hour long), then read the curve
      // at the completion-to-today gap.
      var expected = fsrs.initState();
      expected = fsrs.repeat(expected, FSRSGrade.good).state;
      expected = expected.copyWith(elapsedDays: 3);
      expected = fsrs.repeat(expected, FSRSGrade.good).state;
      final retrievability = fsrs.getRetrievability(
        expected,
        now.difference(secondCompleted).inDays,
      );

      expect(
        insights.recommendations.single.retentionEstimate,
        closeTo(retrievability, 1e-9),
        reason: 'retention must be the FSRS curve itself (FSRS-6 defaults '
            'leave two "good" reviews at ~0.56 after 600 idle days)',
      );
      expect(retrievability, greaterThan(0.5));
      expect(retrievability, lessThan(0.6));

      // The same history under the shipped exponential decay:
      // exp(-120 / (2*(1+sqrt(2)))) is effectively zero - three orders of
      // magnitude below the validated curve, from a model that never saw the
      // grades.
      final fallback = insightsFor(digests: digests);
      expect(
        fallback.recommendations.single.retentionEstimate,
        lessThan(0.001),
        reason: 'the exponential fallback is not the validated curve',
      );
    });

    test('a lesson with its own fitted model reads that model, not the global',
        () {
      // Two good reviews three days apart, then 600 idle days: both lessons
      // fall under the moderate threshold, so both retention numbers are
      // visible in the recommendation list - the only difference is which
      // model answers for lesson 1.
      DateTime daysAgo(int days) => now.subtract(Duration(days: days));
      List<SessionDigest> twoDigests(int lessonId) => [
            digest(daysAgo(603), lessonId: lessonId),
            digest(daysAgo(600), lessonId: lessonId),
          ];
      List<ReviewSession> twoRated(int lessonId) => [
            rated(daysAgo(603), lessonId: lessonId, quality: 1),
            rated(daysAgo(600), lessonId: lessonId, quality: 1),
          ];

      final digests = [...twoDigests(1), ...twoDigests(2)];
      final ratedSessions = [...twoRated(1), ...twoRated(2)];

      final ownW = List<double>.from(const FSRSParameters().w);
      ownW[2] = 0.2; // a much slower "good" seed
      ownW[8] = 0.2; // and slower growth
      final own = FSRS(FSRSParameters(w: ownW));

      final global = insightsFor(
        digests: digests,
        ratedSessions: ratedSessions,
      );
      final withLesson = insightsFor(
        digests: digests,
        ratedSessions: ratedSessions,
        fsrsByLesson: {1: own},
      );

      double retentionOf(AnalyticsInsights insights, int lessonId) =>
          insights.recommendations
              .firstWhere((r) => r.lessonId == lessonId)
              .retentionEstimate;

      // The exact replay the analytics pass should run for lesson 1.
      var expected = own.initState();
      expected = own.repeat(expected, FSRSGrade.good).state;
      expected = expected.copyWith(elapsedDays: 3);
      expected = own.repeat(expected, FSRSGrade.good).state;
      final completion = daysAgo(600).add(const Duration(minutes: 30));
      final expectedRetention = own.getRetrievability(
        expected,
        now.difference(completion).inDays,
      );

      expect(
        retentionOf(withLesson, 1),
        closeTo(expectedRetention, 1e-9),
        reason: 'lesson 1 owns a fitted model and must read it',
      );
      expect(
        retentionOf(global, 1) - retentionOf(withLesson, 1),
        greaterThan(0.05),
        reason: 'the own model must actually differ from the global one',
      );

      // Lesson 2 has no own model: the global curve still answers for it.
      expect(retentionOf(withLesson, 2), retentionOf(global, 2));
    });

    test('the fallback heuristic is untouched for digest-only callers', () {
      // No fsrs instance at all: the documented decay still runs, so every
      // existing caller (and every existing test) keeps its numbers.
      final digests = wellReviewedDigests();
      final insights = insightsFor(digests: digests);

      final stabilityDays = 2.0 * (1 + math.sqrt(21));
      expect(
        insights.recommendations.single.retentionEstimate,
        closeTo(math.exp(-30 / stabilityDays), 1e-9),
      );
    });
  });
}
