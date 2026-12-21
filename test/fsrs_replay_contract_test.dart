import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/features/statistics/models/range_stats.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/shared/models/session_digest.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/features/review/services/adaptive_memory_service.dart';
import 'package:study_review_tracker/features/statistics/services/analytics_service.dart';
import 'package:study_review_tracker/features/review/services/fsrs.dart';
import 'package:study_review_tracker/features/review/services/fsrs_optimizer.dart';
import 'package:study_review_tracker/features/review/services/fsrs_replay.dart';
import 'package:study_review_tracker/features/statistics/services/smart_recommender.dart';

/// The app replays one graded history through FSRS in four places - the review
/// queue's scheduler, the stats pass, the recommender and the calibration fit.
/// They used to disagree about *when the clock starts*: the scheduler measured
/// completion to completion (the axis `ReviewScheduleService` anchors every due
/// date on), while the other three measured start to start.
///
/// These tests pin the single contract - [fsrsGapDays], completion to
/// completion - and pin that each replay measures it, on a history shaped so
/// the two axes give a different whole-day answer.
void main() {
  const fsrs = FSRS();
  final day = DateTime(2026, 9, 1, 9);

  /// The pair that separates the axes: a two-hour session, then a half-hour
  /// review that *starts* 24h30m later but *finishes* 23h after the previous
  /// one finished. Start-to-start reads 1 day; completion-to-completion reads
  /// 0 - and 0 is the answer that matches the due date the queue would have
  /// published (previous completion + interval).
  final firstStart = day;
  final firstEnd = day.add(const Duration(hours: 2));
  final secondStart = day.add(const Duration(hours: 24, minutes: 30));
  final secondEnd = secondStart.add(const Duration(minutes: 30));

  /// Far enough past the last review that both estimates drop under the
  /// "moderate" threshold and the stats pass reports the number.
  final now = secondEnd.add(const Duration(days: 70));

  ReviewSession session(
    DateTime start,
    DateTime end, {
    int? quality,
    int lessonId = 1,
  }) =>
      ReviewSession(
        lessonId: lessonId,
        startTime: start.toIso8601String(),
        endTime: end.toIso8601String(),
        durationSeconds: end.difference(start).inSeconds,
        countsAsReview: true,
        quality: quality,
        createdAt: start.toIso8601String(),
      );

  final history = [
    session(firstStart, firstEnd, quality: 1),
    session(secondStart, secondEnd, quality: 1),
  ];

  final digests = [
    for (final s in history)
      SessionDigest(
        lessonId: s.lessonId,
        startedAt: DateTime.parse(s.startTime),
        durationSeconds: s.durationSeconds,
      ),
  ];

  const lessons = [
    Lesson(lessonId: 1, name: 'ریاضی', createdAt: '2026-01-01T00:00:00Z'),
  ];

  group('the shared contract', () {
    test('measures completion to completion, in whole days', () {
      expect(fsrsGapDays(previousEnd: firstEnd, nextEnd: secondEnd), 0);
      expect(
        fsrsGapDays(
          previousEnd: firstEnd,
          nextEnd: secondEnd.add(const Duration(hours: 2)),
        ),
        1,
      );
    });

    test('clamps clock skew to zero and the model ceiling to its own cap', () {
      expect(
        fsrsGapDays(
          previousEnd: firstEnd,
          nextEnd: firstEnd.subtract(const Duration(days: 3)),
        ),
        0,
      );
      expect(
        fsrsGapDays(
          previousEnd: firstEnd,
          nextEnd: firstEnd.add(const Duration(days: 40000)),
        ),
        fsrsMaxElapsedDays,
      );
    });

    test('asks how long ago the last review finished, not when it began', () {
      expect(
        fsrsDaysSinceReview(
          endedAt: secondEnd,
          now: secondEnd.add(const Duration(days: 10)),
        ),
        10,
      );
      expect(
        fsrsDaysSinceReview(
          endedAt: secondEnd,
          now: secondEnd.add(const Duration(days: 10, hours: 20)),
        ),
        10,
        reason: 'less than a whole day later is still the same day count',
      );
      expect(
        fsrsDaysSinceReview(
          endedAt: secondEnd,
          now: secondStart.add(const Duration(days: 10)),
        ),
        9,
        reason: 'the completion is half an hour later than the start',
      );
    });
  });

  group('every replay measures that one contract', () {
    /// The replay every estimator must agree with: seed on the first grade,
    /// advance by the completion-to-completion gap, read the curve at the
    /// completion-to-now gap.
    double retrievabilityUnderContract() {
      var state = fsrs.initState();
      state = fsrs.repeat(state, FSRSGrade.good).state;
      state = state.copyWith(
        elapsedDays: fsrsGapDays(previousEnd: firstEnd, nextEnd: secondEnd),
      );
      state = fsrs.repeat(state, FSRSGrade.good).state;
      return fsrs.getRetrievability(
        state,
        fsrsDaysSinceReview(endedAt: secondEnd, now: now),
      );
    }

    /// The same replay on the axis the estimators used to run on.
    double retrievabilityUnderStartToStart() {
      var state = fsrs.initState();
      state = fsrs.repeat(state, FSRSGrade.good).state;
      state = state.copyWith(
        elapsedDays: secondStart.difference(firstStart).inDays,
      );
      state = fsrs.repeat(state, FSRSGrade.good).state;
      return fsrs.getRetrievability(state, now.difference(secondStart).inDays);
    }

    test('the two axes really do disagree on this history', () {
      expect(
        retrievabilityUnderContract(),
        isNot(closeTo(retrievabilityUnderStartToStart(), 1e-6)),
      );
    });

    test('the stats pass estimates retention at the contract gaps', () {
      final insights = AnalyticsService().calculateInsights(
        sessions: digests,
        dailyActivity: const [],
        overallStats: _overall(reviews: 2),
        lessons: lessons,
        now: now,
        fsrs: fsrs,
        ratedSessions: history,
      );

      final estimate = insights.recommendations.single.retentionEstimate;
      expect(estimate, closeTo(retrievabilityUnderContract(), 1e-9));
      expect(
        estimate,
        isNot(closeTo(retrievabilityUnderStartToStart(), 1e-6)),
        reason: 'a Start-to-start wait is not the wait the due date held the '
            'learner to',
      );
    });

    test('the recommender ranks on the same contract gaps', () {
      final due = _dueSoon(
        fsrs: fsrs,
        now: now,
        lessons: lessons,
        digests: digests,
        rated: history,
      );
      expect(due, closeTo(1 - retrievabilityUnderContract(), 1e-9));
      expect(
        due,
        isNot(closeTo(1 - retrievabilityUnderStartToStart(), 1e-6)),
        reason: 'the start-to-start time axis is not the queue\'s',
      );
    });

    test('the scheduler projects forward from the contract gaps', () {
      final interval = const AdaptiveMemoryService(fsrs: fsrs).nextInterval(
        flaggedSessions: history,
        baseIntervalsDays: const [7, 14, 45],
        nextIndex: 0,
      );

      var state = fsrs.initState();
      state = fsrs.repeat(state, FSRSGrade.good).state;
      state = state.copyWith(
        elapsedDays: fsrsGapDays(previousEnd: firstEnd, nextEnd: secondEnd),
      );
      state = fsrs.repeat(state, FSRSGrade.good).state;
      // The next due date is the interval the replayed state already owns -
      // not a projection through a hypothetical "good" review, which would
      // read the same-day branch (the replay leaves elapsedDays at 0) and
      // stretch the interval by exp(w17*w18).
      final expected = fsrs.getInterval(state);
      final lo = (7 * AdaptiveMemoryService.minIntervalScale).round();
      final hi = (7 * AdaptiveMemoryService.maxIntervalScale).round();

      expect(
        interval.intervalDays,
        expected.clamp(lo, hi),
        reason: 'the due date is projected from the same replay the stats pass '
            'and the recommender read',
      );
    });

    test('the calibration fit counts whole days the same way', () {
      // One lesson carrying the midnight-crossing pair (0 days between
      // completions, 1 between starts) and one carrying two whole-day gaps:
      // the fit must see two informative reviews, not three.
      final other = [
        session(
          day.add(const Duration(days: 40)),
          day.add(const Duration(days: 40, hours: 1)),
          quality: 1,
          lessonId: 2,
        ),
        session(
          day.add(const Duration(days: 45)),
          day.add(const Duration(days: 45, hours: 1)),
          quality: 1,
          lessonId: 2,
        ),
        session(
          day.add(const Duration(days: 50)),
          day.add(const Duration(days: 50, hours: 1)),
          quality: 1,
          lessonId: 2,
        ),
      ];

      final calibration = const FsrsOptimizer().calibrate(
        gradedSessions: [...history, ...other],
      );

      expect(
        calibration.informativeEvents,
        2,
        reason: 'the half-hour review that finished 23h after the previous '
            'completion is not a whole day; on the start-to-start axis it '
            'counted as one',
      );
    });
  });
}

OverallStats _overall({required int reviews}) {
  const empty = PeriodSummary(label: '', reviewCount: 0, totalSeconds: 0);
  return OverallStats(
    totalLessons: 1,
    totalReviews: reviews,
    totalSeconds: reviews * 3600,
    mostReviewed: null,
    perLesson: const [],
    today: empty,
    thisWeek: empty,
    thisMonth: empty,
  );
}

/// The lesson's "due soon" signal straight out of the production recommender.
double _dueSoon({
  required FSRS fsrs,
  required DateTime now,
  required List<Lesson> lessons,
  required List<SessionDigest> digests,
  required List<ReviewSession> rated,
}) {
  final out = SmartRecommender(fsrs: fsrs).recommend(
    lessons: lessons,
    sessions: digests,
    dailyActivity: const [],
    rangeStats: RangeStats.forRange(
      range: StatsRange.quarter,
      digests: digests,
      lessons: lessons,
      now: now,
    ),
    insights: const AnalyticsInsights(
      learningVelocity: 1,
      consistencyScore: 50,
      peakStudyHour: 9,
      forgettingRiskLessons: 0,
      efficiencyTrend: EfficiencyTrend.stable,
      averageSessionMinutes: 30,
      studyStreakDays: 0,
      longestStreakDays: 0,
      weekOverWeekReviewChangePercent: null,
      recommendations: [],
    ),
    baseIntervalsDays: const [7, 14, 45],
    ratedSessions: rated,
    now: now,
  );
  return out.single.signals['dueSoon']!;
}
