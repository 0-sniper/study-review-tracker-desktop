// The weekly-report generator: selection rules, determinism, honesty, and
// the no-Latin-digits promise.
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/features/statistics/services/analytics_service.dart';
import 'package:study_review_tracker/features/statistics/services/anomaly_detector.dart';
import 'package:study_review_tracker/features/statistics/services/burnout_predictor.dart';
import 'package:study_review_tracker/features/statistics/services/insight_generator.dart';
import 'package:study_review_tracker/features/statistics/services/smart_recommender.dart';

void main() {
  // A Wednesday noon: the Iranian week (Saturday-anchored) is five days in,
  // so the daily average divides by 5.
  final now = DateTime(2026, 10, 21, 12);

  const weeklySeconds = 180 * 60; // 180 minutes spread across the week

  OverallStats statsWith(int weekSeconds) => OverallStats(
        totalLessons: 1,
        totalReviews: 5,
        totalSeconds: 90 * 60 * 20,
        mostReviewed: null,
        perLesson: [],
        today: const PeriodSummary(
          label: 'امروز',
          reviewCount: 0,
          totalSeconds: 0,
        ),
        thisMonth: const PeriodSummary(
          label: 'این ماه',
          reviewCount: 5,
          totalSeconds: weeklySeconds * 2,
        ),
        // This is the authoritative one the generator reads.
        thisWeek: PeriodSummary(
          label: 'این هفته',
          reviewCount: 3,
          totalSeconds: weekSeconds,
        ),
      );

  AnalyticsInsights insightsWith({
    int? peakStudyHour = 21,
    List<StudyAnomaly> anomalies = const [],
    List<LessonRecommendation> recommendations = const [],
    List<SmartRecommendation> smart = const [],
    BurnoutRisk? burnout,
  }) =>
      AnalyticsInsights(
        learningVelocity: 0.2,
        consistencyScore: 84,
        peakStudyHour: peakStudyHour,
        forgettingRiskLessons: recommendations.isEmpty ? 0 : 1,
        efficiencyTrend: EfficiencyTrend.improving,
        averageSessionMinutes: 24,
        studyStreakDays: 3,
        longestStreakDays: 9,
        weekOverWeekReviewChangePercent: 12,
        recommendations: recommendations,
        burnoutRisk: burnout,
        smartRecommendations: smart,
        studyAnomalies: anomalies,
      );

  LessonRecommendation recommendation() => const LessonRecommendation(
        lessonId: 2,
        lessonName: 'زیست‌شناسی',
        retentionEstimate: 0.3,
        daysSinceLastReview: 4,
        reviewCount: 6,
        urgency: RetentionUrgency.critical,
        message: '۴ روز از مرور آن گذشته است',
      );

  SmartRecommendation smartPick() => const SmartRecommendation(
        lesson: Lesson(
          lessonId: 2,
          name: 'ریاضی',
          createdAt: '2026-01-01T00:00:00Z',
        ),
        score: 0.75,
        signals: {},
        primaryReason: 'due',
        explanation: 'ریاضی رسیده است؛ پیش از نیمه‌شب مرورش کن',
      );

  group('empty week', () {
    test('a week with no flagged minutes reports nothing', () {
      final report = const InsightGenerator().generate(
        insights: insightsWith(),
        stats: statsWith(0),
        dailyGoalMinutes: 45,
        now: now,
      );

      expect(report.isEmpty, isTrue);
      expect(report.lines, isEmpty);
    });
  });

  group('the calm week', () {
    test('focus line carries the week total, peak hour and goal share', () {
      final report = const InsightGenerator().generate(
        insights: insightsWith(),
        stats: statsWith(weeklySeconds),
        dailyGoalMinutes: 45,
        now: now,
      );

      // The default fixture has no smart pick and no risk, so the report
      // is the focus line alone.
      expect(report.lines, hasLength(1));
      expect(report.lines.first.kind, WeeklyReportLineKind.focus);
      expect(report.lines.first.text, contains('جمع هفته: ۱۸۰ دقیقه'));
      expect(report.lines.first.text, contains('ساعت اوج تمرکز: ۲۱:۰۰'));
      expect(report.lines.first.text, contains('هدف روزانه: ۴۵ دقیقه'));
      // 180 minutes over the 5 elapsed days is 36 per day, of a 45 goal.
      expect(report.lines.first.text, contains('رسیدن به ۸۰٪ آن'));
    });

    test('the smart pick is the advice line', () {
      final report = const InsightGenerator().generate(
        insights: insightsWith(smart: [smartPick()]),
        stats: statsWith(weeklySeconds),
        dailyGoalMinutes: 45,
        now: now,
      );

      final action = report.lines.singleWhere(
        (line) => line.kind == WeeklyReportLineKind.action,
      );
      expect(action.title, 'عمل پیشنهادی');
      expect(action.text, smartPick().explanation);
    });

    test('a no-peak no-goal week keeps the line to the total only', () {
      final report = const InsightGenerator().generate(
        insights: insightsWith(peakStudyHour: null),
        stats: statsWith(weeklySeconds),
        dailyGoalMinutes: 0,
        now: now,
      );

      final focus = report.lines.first;
      expect(focus.text, contains('جمع هفته: ۱۸۰ دقیقه'));
      expect(focus.text, isNot(contains('ساعت اوج')));
      expect(focus.text, isNot(contains('هدف روزانه')));
    });
  });

  group('the enemy line', () {
    test('an in-week anomaly wins and is quoted as-is', () {
      const anomalyMessage = 'مطالعهٔ غیرمعمول طولانی: ۱۳۵ دقیقه';
      final report = const InsightGenerator().generate(
        insights: insightsWith(
          anomalies: [
            StudyAnomaly(
              date: DateTime(2026, 10, 20),
              kind: StudyAnomalyKind.unusuallyLong,
              score: 0.75,
              message: anomalyMessage,
            ),
          ],
          smart: [smartPick()],
        ),
        stats: statsWith(weeklySeconds),
        dailyGoalMinutes: 45,
        now: now,
      );

      final risk = report.lines.singleWhere(
        (line) => line.kind == WeeklyReportLineKind.risk,
      );
      expect(risk.title, 'دشمن اصلی هفته');
      // The detector's own Persian sentence, never re-worded.
      expect(risk.text, anomalyMessage);
    });

    test('an anomaly outside the week never qualifies', () {
      final report = const InsightGenerator().generate(
        insights: insightsWith(
          anomalies: [
            StudyAnomaly(
              date: DateTime(2026, 10, 10),
              kind: StudyAnomalyKind.unusuallyLong,
              score: 0.75,
              message: 'مطالعهٔ غیرمعمول طولانی هفتهٔ قبل',
            ),
          ],
          recommendations: [recommendation()],
        ),
        stats: statsWith(weeklySeconds),
        dailyGoalMinutes: 45,
        now: now,
      );

      final risk = report.lines.singleWhere(
        (line) => line.kind == WeeklyReportLineKind.risk,
      );
      expect(risk.text, isNot(contains('هفتهٔ قبل')));
      expect(risk.text, contains('زیست‌شناسی: ۴ روز از مرور آن گذشته است'));
    });

    test('the risk list speaks when nothing anomalous happened', () {
      final report = const InsightGenerator().generate(
        insights: insightsWith(recommendations: [recommendation()]),
        stats: statsWith(weeklySeconds),
        dailyGoalMinutes: 45,
        now: now,
      );

      // Focus + enemy; the advice slot stays silent without a smart pick
      // or an elevated burnout to speak.
      expect(report.lines, hasLength(2));
      final risk = report.lines[1];
      expect(risk.kind, WeeklyReportLineKind.risk);
      expect(risk.text, contains('زیست‌شناسی'));
      expect(risk.text, contains('۴ روز'));
    });

    test('burnout only speaks when the risk list is silent', () {
      const action = 'یک مرور سبک امروز کافی است';
      final report = const InsightGenerator().generate(
        insights: insightsWith(
          burnout: const BurnoutRisk(
            level: BurnoutRiskLevel.medium,
            factors: [],
            score: 0.52,
            recommendedAction: action,
          ),
          smart: [smartPick()],
        ),
        stats: statsWith(weeklySeconds),
        dailyGoalMinutes: 45,
        now: now,
      );

      final risk = report.lines.singleWhere(
        (line) => line.kind == WeeklyReportLineKind.risk,
      );
      expect(risk.text, contains('ریسک فرسودگی متوسط'));
      // Elevated burnout owns the advice slot - the smart pick stand down.
      final actionLine = report.lines.singleWhere(
        (line) => line.kind == WeeklyReportLineKind.action,
      );
      expect(actionLine.text, action);
      expect(actionLine.text, isNot(smartPick().explanation));
    });

    test('burnout below medium never hijacks the advice', () {
      final report = const InsightGenerator().generate(
        insights: insightsWith(
          burnout: const BurnoutRisk(
            level: BurnoutRiskLevel.low,
            factors: [],
            score: 0.1,
            recommendedAction: 'ادامه بده',
          ),
          smart: [smartPick()],
        ),
        stats: statsWith(weeklySeconds),
        dailyGoalMinutes: 45,
        now: now,
      );

      expect(
        report.lines.any((line) => line.kind == WeeklyReportLineKind.risk),
        isFalse,
      );
      final actionLine = report.lines.singleWhere(
        (line) => line.kind == WeeklyReportLineKind.action,
      );
      expect(actionLine.text, smartPick().explanation);
    });
  });

  group('contracts', () {
    test('the same week never rewrites itself', () {
      final insights = insightsWith(recommendations: [recommendation()]);
      final first = const InsightGenerator().generate(
        insights: insights,
        stats: statsWith(weeklySeconds),
        dailyGoalMinutes: 45,
        now: now,
      );
      final second = const InsightGenerator().generate(
        insights: insights,
        stats: statsWith(weeklySeconds),
        dailyGoalMinutes: 45,
        now: now,
      );

      expect(second.weekStart, first.weekStart);
      expect(second.lines.length, first.lines.length);
      for (var i = 0; i < first.lines.length; i++) {
        expect(second.lines[i].title, first.lines[i].title);
        expect(second.lines[i].text, first.lines[i].text);
      }
    });

    test('a Latin digit never reaches the copy', () {
      final reports = [
        insightsWith(),
        insightsWith(recommendations: [recommendation()]),
        insightsWith(
          anomalies: [
            StudyAnomaly(
              date: DateTime(2026, 10, 20),
              kind: StudyAnomalyKind.unusuallyLong,
              score: 0.75,
              message: 'مطالعهٔ غیرمعمول: ۷ ساعت',
            ),
          ],
          burnout: const BurnoutRisk(
            level: BurnoutRiskLevel.high,
            factors: [],
            score: 0.8,
            recommendedAction: 'فقط ۱۰ دقیقه',
          ),
        ),
      ].map(
        (insights) => const InsightGenerator().generate(
          insights: insights,
          stats: statsWith(weeklySeconds),
          dailyGoalMinutes: 45,
          now: now,
        ),
      );

      for (final report in reports) {
        for (final line in report.lines) {
          expect(
            RegExp('[0-9]').allMatches('${line.title}${line.text}'),
            isEmpty,
            reason: line.text,
          );
        }
      }
    });

    test('the week anchor is Saturday midnight', () {
      final report = const InsightGenerator().generate(
        insights: insightsWith(),
        stats: statsWith(weeklySeconds),
        dailyGoalMinutes: 45,
        now: now,
      );

      expect(report.weekStart, DateTime(2026, 10, 17));
      expect(report.weekStart.weekday, DateTime.saturday);
    });
  });
}
