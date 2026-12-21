// Burnout / disengagement risk prediction from study patterns.
//
// Pure Dart, no external dependencies. Computes a risk level from multiple
// behavioral signals available in the app's existing analytics data.

import 'dart:math' as math;

import '../../../core/formatting/fa_format.dart';
import '../../../shared/models/statistics.dart';
import '../../../shared/models/review_session.dart';
import '../../../shared/models/session_digest.dart';
import './analytics_service.dart';

/// Risk level for burnout/disengagement.
enum BurnoutRiskLevel { low, medium, high }

/// The two factor names the status surface watches for a downward trend.
///
/// A factor name is part of this assessment's contract - it is built here, it
/// keys the weights table and the recommended-action switch, and it is read
/// back by whoever renders the result - so the two that carry a trend are
/// written once instead of being re-typed by each reader.
const _factorNameEfficiencyTrend = 'efficiencyTrend';
const _factorNameWeekOverWeek = 'weekOverWeek';

/// A factor contributing to burnout risk.
class BurnoutFactor {
  const BurnoutFactor({
    required this.name,
    required this.description,
    required this.severity, // 0-1
    required this.value, // raw numeric value
  });

  final String name;
  final String description;
  final double severity;
  final double value;
}

/// Complete burnout risk assessment.
class BurnoutRisk {
  const BurnoutRisk({
    required this.level,
    required this.factors,
    required this.score, // 0-1 composite
    required this.recommendedAction,
    this.details = const {},
  });

  final BurnoutRiskLevel level;
  final List<BurnoutFactor> factors;
  final double score;
  final String recommendedAction;
  final Map<String, dynamic> details;

  /// The factors that carry a downward trend, and how strong one has to be
  /// to count. Kept with the prediction that produces them; callers read
  /// [isTrendDeclining] rather than re-matching factor names.
  static const _watchFactors = {
    _factorNameEfficiencyTrend,
    _factorNameWeekOverWeek,
  };
  static const _watchSeverity = 0.5;

  bool get isElevated => level != BurnoutRiskLevel.low;

  /// True when the efficiency trend or the week-over-week change is strong,
  /// even if the composite level is still low: the "slipping" reading that
  /// sits between medium risk and a steady routine.
  bool get isTrendDeclining => factors.any(
        (factor) =>
            _watchFactors.contains(factor.name) &&
            factor.severity > _watchSeverity,
      );

  @override
  String toString() =>
      'BurnoutRisk($level, score=${score.toStringAsFixed(2)}, factors=${factors.length})';
}

/// Predicts burnout/disengagement risk from study data.
class BurnoutPredictor {
  const BurnoutPredictor();

  /// Analyze study patterns and return burnout risk.
  ///
  /// [dailyActivity] - 90-day daily activity series (oldest first)
  /// [sessions] - all session digests
  /// [insights] - precomputed analytics insights
  /// [dailyGoalMinutes] - the user's daily goal, for adherence scoring
  /// [now] - reference time (defaults to now)
  BurnoutRisk analyze({
    required List<DailyActivity> dailyActivity,
    required List<SessionDigest> sessions,
    required AnalyticsInsights insights,
    int? dailyGoalMinutes,
    DateTime? now,
  }) {
    final reference = now ?? DateTime.now();
    final factors = <BurnoutFactor>[];

    // Today is still in progress: an empty afternoon is not a zero day, and
    // a partial day's minutes must not be measured against a full day's goal.
    // Every window below is the observed history minus that unfinished day.
    final completedWindow = _recentObservedWindow(
      dailyActivity,
      insights.observedDays,
      reference,
    );

    // 1. Streak break frequency
    final streakFactor = _streakBreakFactor(insights, completedWindow);
    factors.add(streakFactor);

    // 2. Efficiency trend
    final efficiencyFactor = _efficiencyFactor(insights);
    factors.add(efficiencyFactor);

    // 3. Week-over-week change
    final wowFactor = _weekOverWeekFactor(insights);
    factors.add(wowFactor);

    // 4. Zero-day ratio (recent 30 completed days, or the whole window)
    final zeroDayFactor = _zeroDayFactor(completedWindow);
    factors.add(zeroDayFactor);

    // 5. Session duration variance (the 30 most recent measurable sessions)
    final varianceFactor = _sessionVarianceFactor(sessions);
    factors.add(varianceFactor);

    // 6. Goal adherence (recent 7 completed days vs goal, or the window)
    final goalFactor = _goalAdherenceFactor(
      completedWindow,
      dailyGoalMinutes,
    );
    factors.add(goalFactor);

    // Composite score (weighted average)
    final weights = {
      'streakBreaks': 0.25,
      _factorNameEfficiencyTrend: 0.20,
      _factorNameWeekOverWeek: 0.15,
      'zeroDays': 0.15,
      'sessionVariance': 0.10,
      'goalAdherence': 0.15,
    };

    final score = factors.fold<double>(0.0, (sum, f) {
      final w = weights[f.name] ?? 0.0;
      return sum + f.severity * w;
    });

    // Determine level. The strings read as a hint, not a diagnosis: the
    // weights are uncalibrated, so the card voices a likelihood and the
    // next step, never a verdict.
    BurnoutRiskLevel level;
    String action;
    if (score >= 0.65) {
      level = BurnoutRiskLevel.high;
      action = 'پیشنهاد: ${_highRiskAction(factors)}';
    } else if (score >= 0.35) {
      level = BurnoutRiskLevel.medium;
      action = 'پیشنهاد: ${_mediumRiskAction(factors)}';
    } else {
      level = BurnoutRiskLevel.low;
      action = 'پیشنهاد: همه چیز در مسیر است؛ ادامهٔ همین حالت';
    }

    return BurnoutRisk(
      level: level,
      factors: factors,
      score: score.clamp(0.0, 1.0).toDouble(),
      recommendedAction: action,
      details: {
        'analyzedAt': reference.toIso8601String(),
        'totalActiveDays':
            dailyActivity.where((d) => d.totalSeconds > 0).length,
        'totalSessions': sessions.length,
      },
    );
  }

  /// The part of [daily] that is observed history and already complete: the
  /// last [observedDays] buckets, minus today when the series ends on the
  /// reference day.
  ///
  /// [observedDays] comes from AnalyticsService, which counts from the first
  /// active day. Taking the trailing slice keeps the zero-filled stretch
  /// before that day out of every burnout window. When there is no observed
  /// history the result is empty and the factors report "not enough data"
  /// instead of inventing a collapse.
  List<DailyActivity> _recentObservedWindow(
    List<DailyActivity> daily,
    int observedDays,
    DateTime reference,
  ) {
    if (daily.isEmpty || observedDays <= 0) return const [];
    final window = daily.length >= observedDays
        ? daily.sublist(daily.length - observedDays)
        : daily;
    if (window.isNotEmpty && _isSameDay(window.last.date, reference)) {
      return window.sublist(0, window.length - 1);
    }
    return window;
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  BurnoutFactor _streakBreakFactor(
    AnalyticsInsights insights,
    List<DailyActivity> completed,
  ) {
    if (completed.length < 14) {
      return const BurnoutFactor(
        name: 'streakBreaks',
        description: 'دادهٔ ناکافی برای محاسبه',
        severity: 0.0,
        value: 0,
      );
    }

    final activeDays = completed.where((d) => d.totalSeconds > 0).length;
    final streakRatio = activeDays / completed.length;
    final breakRatio = 1.0 - streakRatio;

    // If longest streak is much longer than current, frequent breaks
    final streakGap = insights.longestStreakDays - insights.studyStreakDays;
    final severity =
        (breakRatio * 0.6 + (streakGap / 30.0).clamp(0.0, 1.0) * 0.4)
            .clamp(0.0, 1.0);

    return BurnoutFactor(
      name: 'streakBreaks',
      description:
          'نشانهٔ نسبت روزهای غیرفعال: ${faNum((breakRatio * 100).round())}٪، شکاف رکورد: ${faNum(streakGap)} روز',
      severity: severity,
      value: breakRatio,
    );
  }

  BurnoutFactor _efficiencyFactor(AnalyticsInsights insights) {
    double severity;
    switch (insights.efficiencyTrend) {
      case EfficiencyTrend.improving:
        severity = 0.0;
      case EfficiencyTrend.stable:
        severity = 0.15;
      case EfficiencyTrend.declining:
        severity = 0.7;
    }
    return BurnoutFactor(
      name: _factorNameEfficiencyTrend,
      description:
          'نشانهٔ روند کارایی: ${_trendLabel(insights.efficiencyTrend)}',
      severity: severity,
      value: severity,
    );
  }

  String _trendLabel(EfficiencyTrend t) => switch (t) {
        EfficiencyTrend.improving => 'بهبودی',
        EfficiencyTrend.stable => 'ثابت',
        EfficiencyTrend.declining => 'کاهشی',
      };

  BurnoutFactor _weekOverWeekFactor(AnalyticsInsights insights) {
    final pct = insights.weekOverWeekReviewChangePercent;
    if (pct == null) {
      return const BurnoutFactor(
        name: _factorNameWeekOverWeek,
        description: 'تاریخچهٔ ناکافی',
        severity: 0.0,
        value: 0,
      );
    }
    // Negative change = disengagement
    double severity = 0.0;
    if (pct <= -30) {
      severity = 0.9;
    } else if (pct <= -15) {
      severity = 0.6;
    } else if (pct <= -5) {
      severity = 0.3;
    } else if (pct <= 0) {
      severity = 0.15;
    }

    return BurnoutFactor(
      name: _factorNameWeekOverWeek,
      description:
          'نشانهٔ تغییر هفتگی مرورها: ${pct > 0 ? '+' : ''}${faNum(pct.abs())}٪',
      severity: severity,
      value: pct / 100.0,
    );
  }

  /// Zero-day share over the last 30 completed days (or fewer, for a younger
  /// history). The zero-filled stretch before the learner's first session is
  /// unobserved, not inactive, and the unfinished today is not a zero day yet
  /// - but silence inside the completed window is exactly the disengagement
  /// this factor is for.
  BurnoutFactor _zeroDayFactor(List<DailyActivity> completed) {
    final windowDays = math.min(30, completed.length);
    if (windowDays <= 0 || completed.isEmpty) {
      return const BurnoutFactor(
        name: 'zeroDays',
        description: 'دادهٔ ناکافی',
        severity: 0.0,
        value: 0,
      );
    }
    final recent = completed.length >= windowDays
        ? completed.sublist(completed.length - windowDays)
        : completed;
    final zeroDays = recent.where((d) => d.totalSeconds == 0).length;
    final ratio = zeroDays / recent.length;

    double severity = 0.0;
    if (ratio >= 0.6) {
      severity = 0.9;
    } else if (ratio >= 0.4) {
      severity = 0.6;
    } else if (ratio >= 0.25) {
      severity = 0.3;
    } else if (ratio >= 0.15) {
      severity = 0.15;
    }

    return BurnoutFactor(
      name: 'zeroDays',
      description:
          'نشانهٔ روزهای بدون مطالعه در ${faNum(recent.length)} روز اخیر: ${faNum(zeroDays)} از ${faNum(recent.length)} (${faNum((ratio * 100).round())}٪)',
      severity: severity,
      value: ratio,
    );
  }

  BurnoutFactor _sessionVarianceFactor(List<SessionDigest> sessions) {
    // The repository query does not promise row order. Select a deterministic
    // recent window explicitly, and do not treat the queue's synthetic
    // duration credit as a measured sitting. Null provenance stays eligible:
    // older rows cannot prove which path created them.
    final measurable = sessions
        .where((session) => session.source != SessionSource.quick)
        .toList()
      ..sort((a, b) {
        final byStart = a.startedAt.compareTo(b.startedAt);
        if (byStart != 0) return byStart;
        final byLesson = a.lessonId.compareTo(b.lessonId);
        if (byLesson != 0) return byLesson;
        return a.durationSeconds.compareTo(b.durationSeconds);
      });
    final recent30 = measurable.length >= 30
        ? measurable.sublist(measurable.length - 30)
        : measurable;
    if (recent30.length < 5) {
      return const BurnoutFactor(
        name: 'sessionVariance',
        description: 'جلسات ناکافی',
        severity: 0.0,
        value: 0,
      );
    }
    final durations =
        recent30.map((s) => s.durationSeconds.toDouble()).toList();
    final mean = durations.reduce((a, b) => a + b) / durations.length;
    final variance =
        durations.map((d) => (d - mean) * (d - mean)).reduce((a, b) => a + b) /
            durations.length;
    final stdDev = variance > 0 ? math.sqrt(variance) : 0.0;
    final cv = mean > 0 ? stdDev / mean : 0.0; // coefficient of variation

    double severity = 0.0;
    if (cv >= 1.5) {
      severity = 0.8;
    } else if (cv >= 1.0) {
      severity = 0.5;
    } else if (cv >= 0.7) {
      severity = 0.3;
    } else if (cv >= 0.5) {
      severity = 0.15;
    }

    return BurnoutFactor(
      name: 'sessionVariance',
      description:
          'نشانهٔ تنوع طول جلسات (CV): ${faNum(cv, fractionDigits: 2)}',
      severity: severity,
      value: cv,
    );
  }

  /// How much of the recent week's goal the user actually studied, measured
  /// over completed days only. Like the zero-day factor, the window never
  /// reaches before the first observed day - a learner three days in is judged
  /// on the completed days, not on zero-filled days they were not around for,
  /// and not on a partial today whose goal is still in reach.
  BurnoutFactor _goalAdherenceFactor(
    List<DailyActivity> completed,
    int? dailyGoalMinutes,
  ) {
    if (dailyGoalMinutes == null || dailyGoalMinutes <= 0) {
      return const BurnoutFactor(
        name: 'goalAdherence',
        description: 'بدون هدف روزانه',
        severity: 0.0,
        value: 0,
      );
    }
    final windowDays = math.min(7, completed.length);
    if (windowDays <= 0 || completed.isEmpty) {
      return const BurnoutFactor(
        name: 'goalAdherence',
        description: 'دادهٔ ناکافی',
        severity: 0.0,
        value: 0,
      );
    }
    final recent = completed.length >= windowDays
        ? completed.sublist(completed.length - windowDays)
        : completed;
    final actual = recent.fold<int>(0, (sum, d) => sum + d.totalSeconds) ~/ 60;
    final target = dailyGoalMinutes * recent.length;
    final ratio = target <= 0 ? 1.0 : actual / target;

    double severity = 0.0;
    if (ratio < 0.3) {
      severity = 0.9;
    } else if (ratio < 0.5) {
      severity = 0.6;
    } else if (ratio < 0.7) {
      severity = 0.3;
    } else if (ratio < 0.9) {
      severity = 0.15;
    }

    return BurnoutFactor(
      name: 'goalAdherence',
      description:
          'نشانهٔ تحقق هدف ${faNum(recent.length)} روز اخیر: ${faNum((ratio * 100).round())}٪',
      severity: severity,
      value: ratio.clamp(0.0, 1.0).toDouble(),
    );
  }

  String _highRiskAction(List<BurnoutFactor> factors) {
    final top = factors.where((f) => f.severity > 0.5).toList()
      ..sort((a, b) => b.severity.compareTo(a.severity));
    if (top.isEmpty) return 'هدف روزانه را کاهش دهید و یک روز استراحت بگذارید';

    final primary = top.first.name;
    return switch (primary) {
      'streakBreaks' =>
        'حداقل ۱۰ دقیقه روزانه مطالعه کنید تا عادت برقرار بماند',
      _factorNameEfficiencyTrend =>
        'جلسات کوتاه‌تر و متمرکزتر بگذارید؛ تکنیک پومودورو امتحان کنید',
      _factorNameWeekOverWeek =>
        'این هفته برنامه‌ریزی ساده داشته باشید؛ فشرده‌سازی نباشد',
      'zeroDays' => 'حداقل ۵ دقیقه روزانه وقت بگذارید؛ صفر روزها را بشکنید',
      'sessionVariance' =>
        'طول جلسات را یکسان کنید (مثلاً همهٔ جلسات ۲۵ دقیقه)',
      _ => 'هدف روزانه را ۲۰٪ کاهش دهید و اولویت را با ثبات بدهید',
    };
  }

  String _mediumRiskAction(List<BurnoutFactor> factors) {
    final top = factors.where((f) => f.severity > 0.3).toList()
      ..sort((a, b) => b.severity.compareTo(a.severity));
    if (top.isEmpty) return 'روال خود را حفظ کنید، تغییر بزرگی لازم نیست';

    return switch (top.first.name) {
      'streakBreaks' => 'سعی کنید روزهای متوالی بیشتری مطالعه کنید',
      _factorNameEfficiencyTrend =>
        'روند رو به کاهش را رصد کنید؛ اگر ادامه داشت هدف را کاهش دهید',
      _factorNameWeekOverWeek =>
        'این هفته یک جلسه اضافه برای درس ضعیف برنامه بگذارید',
      'zeroDays' => 'برای روزهای آینده زمان مطالعه ثابت بگذارید',
      'sessionVariance' => 'برنامه‌ریزی جلسات با طول ثابت',
      _ => 'روال جاری را ادامه دهید',
    };
  }
}
