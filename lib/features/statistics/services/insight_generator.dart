// The weekly report: three decisive Persian sentences about the current
// Iranian week, composed from the measurements the app already makes.
//
// This is the template-based insight generator AI.md §1.4 describes. No
// language model sits behind it and none is needed: every input is a number
// the pass already calculates, and the value is the *selection* - one
// focus, one enemy, one action - rather than another paragraph of
// everything.
//
// Determinism is a contract, not a style: the same insights, stats, goal
// and clock always produce the same lines, so a rebuild never rewrites the
// user's week. All display numbers go through `fa_format`; a Latin digit
// inside a report line is a bug, pinned by tests.
//
// The week's own numbers read `stats.thisWeek` - the same [PeriodSummary]
// the statistics page's numbers band prints - so the report and the page
// cannot disagree about what the week totals. A second pass over the daily
// feed was deliberately not added: two sources for one week is exactly the
// split-brain this codebase keeps closing.

import '../../../core/formatting/fa_format.dart';
import '../models/range_stats.dart';
import '../../../shared/models/statistics.dart';
import '../../../shared/utils/time_utils.dart';
import './analytics_service.dart';
import './anomaly_detector.dart';
import './burnout_predictor.dart';

/// What role a report line plays on the page.
enum WeeklyReportLineKind { focus, risk, action }

/// One sentence of the weekly report: a short Persian title and the body
/// the user actually reads. The UI prints [title] and [text] as-is, so both
/// are final copy, not fragments.
class WeeklyReportLine {
  const WeeklyReportLine({
    required this.kind,
    required this.title,
    required this.text,
  });

  final WeeklyReportLineKind kind;

  /// Short Persian headline: «تمرکز زمانی», «دشمن اصلی هفته», «عمل پیشنهادی».
  final String title;

  /// The body sentence, numbers already Persian.
  final String text;

  @override
  String toString() => 'WeeklyReportLine($kind, $title, $text)';
}

/// The report for the current Iranian week. [isEmpty] carries the honest
/// empty state: a week with no flagged study time has nothing to report,
/// and the generator says so instead of inventing encouragement.
class WeeklyReport {
  const WeeklyReport._(this.weekStart, this.lines);

  /// Local midnight of the Saturday the week started on.
  final DateTime weekStart;

  /// The lines, focus first, risk second, action last; absent slots are
  /// simply not in the list.
  final List<WeeklyReportLine> lines;

  /// True when nothing in the week qualifies. The UI hides the section
  /// instead of framing emptiness.
  bool get isEmpty => lines.isEmpty;

  @override
  String toString() => 'WeeklyReport($weekStart, ${lines.length} lines)';
}

/// Composes the weekly report from the existing insights pass. Pure and
/// deterministic; every selection rule below states its priority order, so
/// two callers can never pick different words for the same week.
class InsightGenerator {
  const InsightGenerator();

  /// Generates the report for the Iranian week containing [now].
  ///
  /// [stats] supplies the week's authoritative totals; [insights] supplies
  /// the AI-adjacent reads (peak hour, risk list, anomalies, burnout, smart
  /// pick). A week with zero flagged seconds returns an empty report -
  /// including the very first week after installing, where «empty» is the
  /// truthful answer and not a failure.
  WeeklyReport generate({
    required AnalyticsInsights insights,
    required OverallStats stats,
    required int dailyGoalMinutes,
    required DateTime now,
    PeriodComparison? weekComparison,
    Set<String> shownAnomalyMessages = const {},
  }) {
    final weekStart = startOfIranianWeek(now);
    final weekMinutes = (stats.thisWeek.totalSeconds / 60).round();
    if (weekMinutes <= 0) {
      return WeeklyReport._(weekStart, const []);
    }

    // Calendar days elapsed inside this week, Saturday being day one - the
    // same offset formula [startOfIranianWeek] uses, so a Wednesday noon is
    // four days in even if every session landed today.
    final elapsedDays = ((now.toLocal().weekday + 1) % 7) + 1;
    final averageDailyMinutes = weekMinutes / elapsedDays;

    final focus = WeeklyReportLine(
      kind: WeeklyReportLineKind.focus,
      title: 'تمرکز زمانی',
      text: _focusText(
        insights,
        weekMinutes,
        averageDailyMinutes,
        dailyGoalMinutes,
        weekComparison,
      ),
    );
    return WeeklyReport._(
      weekStart,
      [
        focus,
        ..._riskAndActionLines(
          insights,
          now,
          weekStart,
          shownAnomalyMessages,
        ),
      ],
    );
  }

  /// The focus line: where the week's attention went, against the habit the
  /// goal spells out. The peak hour is the window-wide stat (the same one
  /// the hourly chart and the HUD print), stated as the standing pattern -
  /// one week rarely relocates it, and one week's single session must not
  /// rename the habit.
  static String _focusText(
    AnalyticsInsights insights,
    int weekMinutes,
    double averageDailyMinutes,
    int dailyGoalMinutes,
    PeriodComparison? weekComparison,
  ) {
    final parts = <String>[
      'جمع هفته: ${faNum(weekMinutes)} دقیقه',
    ];
    final hour = insights.peakStudyHour;
    if (hour != null) {
      parts.add(
        'ساعت اوج تمرکز: '
        '${toPersianDigits(hour.toString().padLeft(2, '0'))}:۰۰',
      );
    }
    if (dailyGoalMinutes > 0) {
      final percent = averageDailyMinutes / dailyGoalMinutes * 100;
      parts.add('هدف روزانه: ${faNum(dailyGoalMinutes)} دقیقه');
      parts.add('رسیدن به ${faPercent(percent)} آن');
    }
    // The calendar week's own change, when the caller has it: the page passes
    // `rangeStats.thisWeek`, whose previous half is the week before this one.
    // Absent when there is nothing to divide by, so the line never claims a
    // comparison it did not measure.
    final delta = weekComparison?.deltaSummary(against: 'هفتهٔ قبل');
    if (delta != null) parts.add(delta);
    return faInlineJoin(parts);
  }

  /// The enemy-of-the-week and the action line, chosen by one priority
  /// order: a real anomaly inside this week outranks the risk list, the
  /// risk list outranks burnout, and burnout's own action (not the smart
  /// pick) wins the advice slot whenever burnout is the thing speaking. A
  /// slot with no winner is simply absent.
  static List<WeeklyReportLine> _riskAndActionLines(
    AnalyticsInsights insights,
    DateTime now,
    DateTime weekStart,
    Set<String> shownAnomalyMessages,
  ) {
    final lines = <WeeklyReportLine>[];

    String? enemyText;
    final anomaly = _anomalyThisWeek(
      insights,
      now,
      weekStart,
      shownAnomalyMessages,
    );
    if (anomaly != null) {
      // The message is the rule's own Persian sentence with the day's
      // numbers - shown as-is, never re-worded.
      enemyText = anomaly.message;
    }

    final recommendation = insights.recommendations.isEmpty
        ? null
        : insights.recommendations.first;
    if (enemyText == null && recommendation != null) {
      enemyText = '${recommendation.lessonName}: ${recommendation.message}';
    }

    final burnout = insights.burnoutRisk;
    final burnoutSpeaking =
        burnout != null && burnout.level != BurnoutRiskLevel.low;
    if (enemyText == null && burnoutSpeaking) {
      enemyText = _burnoutText(burnout);
    }
    if (enemyText != null) {
      lines.add(
        WeeklyReportLine(
          kind: WeeklyReportLineKind.risk,
          title: 'دشمن اصلی هفته',
          text: enemyText,
        ),
      );
    }

    // Action: whenever burnout is elevated, its recommended action IS the
    // advice - the smart ranking cannot responsibly say «read the next
    // lesson» to a disengaging reader. Otherwise the ranking's top pick
    // speaks, with its own Persian explanation.
    final actionText =
        burnoutSpeaking && burnout.recommendedAction.trim().isNotEmpty
            ? burnout.recommendedAction.trim()
            : insights.smartRecommendations.isEmpty
                ? null
                : insights.smartRecommendations.first.explanation;
    if (actionText != null && actionText.isNotEmpty) {
      lines.add(
        WeeklyReportLine(
          kind: WeeklyReportLineKind.action,
          title: 'عمل پیشنهادی',
          text: actionText,
        ),
      );
    }

    return lines;
  }

  /// The first anomaly inside the current week, or null. The anomaly list
  /// arrives ranked by the forest and rule-explained only, so the first
  /// member is the strongest story and no re-ranking is added here.
  static StudyAnomaly? _anomalyThisWeek(
    AnalyticsInsights insights,
    DateTime now,
    DateTime weekStart,
    Set<String> shownAnomalyMessages,
  ) {
    final today = localMidnight(now);
    for (final anomaly in insights.studyAnomalies) {
      // A sentence the caller is already printing is not a second story: the
      // statistics page's pattern card shows every flagged day with its date
      // and advice directly above the report, so its rows are taken as told.
      if (shownAnomalyMessages.contains(anomaly.message)) continue;
      final date = localMidnight(anomaly.date);
      if (!date.isBefore(weekStart) && !date.isAfter(today)) {
        return anomaly;
      }
    }
    return null;
  }

  static String _burnoutText(BurnoutRisk burnout) {
    final level = switch (burnout.level) {
      BurnoutRiskLevel.high => 'بالا',
      BurnoutRiskLevel.medium => 'متوسط',
      BurnoutRiskLevel.low => 'کم',
    };
    return faInlineJoin([
      'ریسک فرسودگی $level',
      faPercent(burnout.score * 100),
    ]);
  }
}
