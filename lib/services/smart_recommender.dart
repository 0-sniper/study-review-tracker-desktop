// Smart "What to Study Next" recommendation engine.
//
// Combines multiple signals into a ranked list of lessons with explanations.
// Pure Dart, configurable weights, explainable output.

import 'dart:math' as math;

import '../models/lesson.dart';
import '../models/session_digest.dart';
import '../models/statistics.dart';
import '../models/review_session.dart';
import '../models/range_stats.dart';
import '../services/analytics_service.dart';
import 'adaptive_memory_service.dart';
import 'fsrs.dart';

/// User persona affecting recommendation weights.
enum StudyPersona {
  /// Prioritizes streak continuity, daily habit
  consistencySeeker,

  /// Prioritizes due lessons, clearing backlog
  goalOriented,

  /// Balanced across all signals
  balanced,

  /// Prioritizes weak/neglected lessons
  catchUp,
}

/// Weight configuration for recommendation signals.
class RecommenderWeights {
  const RecommenderWeights({
    this.retentionUrgency = 0.30,
    this.balanceNeglect = 0.20,
    this.dueSoon = 0.20,
    this.streakContinuity = 0.15,
    this.goalAlignment = 0.15,
  });

  final double retentionUrgency; // From AnalyticsService (forgetting risk)
  final double
      balanceNeglect; // From AnalyticsService (balance recommendations)
  final double dueSoon; // From AdaptiveMemoryService/FSRS (due today)
  final double streakContinuity; // Lessons that extend current streak
  final double goalAlignment; // Lessons matching user's stated goals

  static RecommenderWeights forPersona(StudyPersona persona) =>
      switch (persona) {
        StudyPersona.consistencySeeker => const RecommenderWeights(
            retentionUrgency: 0.20,
            balanceNeglect: 0.15,
            dueSoon: 0.15,
            streakContinuity: 0.35,
            goalAlignment: 0.15,
          ),
        StudyPersona.goalOriented => const RecommenderWeights(
            retentionUrgency: 0.25,
            balanceNeglect: 0.15,
            dueSoon: 0.35,
            streakContinuity: 0.10,
            goalAlignment: 0.15,
          ),
        StudyPersona.catchUp => const RecommenderWeights(
            retentionUrgency: 0.40,
            balanceNeglect: 0.25,
            dueSoon: 0.10,
            streakContinuity: 0.10,
            goalAlignment: 0.15,
          ),
        StudyPersona.balanced => const RecommenderWeights(),
      };

  /// Normalize weights to sum to 1.0
  RecommenderWeights normalized() {
    final sum = retentionUrgency +
        balanceNeglect +
        dueSoon +
        streakContinuity +
        goalAlignment;
    if (sum == 0) return const RecommenderWeights();
    return RecommenderWeights(
      retentionUrgency: retentionUrgency / sum,
      balanceNeglect: balanceNeglect / sum,
      dueSoon: dueSoon / sum,
      streakContinuity: streakContinuity / sum,
      goalAlignment: goalAlignment / sum,
    );
  }
}

/// A single lesson recommendation with full explanation.
class SmartRecommendation {
  const SmartRecommendation({
    required this.lesson,
    required this.score,
    required this.signals,
    required this.primaryReason,
    required this.explanation,
    this.confidence = 1.0,
  });

  final Lesson lesson;
  final double score; // 0-1 composite
  final Map<String, double> signals; // Individual signal scores
  final String primaryReason; // Top contributing signal
  final String explanation; // Human-readable Persian
  final double confidence; // How confident we are (0-1)

  @override
  String toString() =>
      'SmartRecommendation(${lesson.name}, score=${score.toStringAsFixed(2)}, reason=$primaryReason)';
}

/// Smart recommendation engine.
class SmartRecommender {
  SmartRecommender({
    this.persona = StudyPersona.balanced,
    this.fsrs,
    this.adaptiveMemory,
  }) : _weights = RecommenderWeights.forPersona(persona).normalized();

  final StudyPersona persona;
  final RecommenderWeights _weights;
  final FSRS? fsrs;
  final AdaptiveMemoryService? adaptiveMemory;

  /// Generate ranked recommendations for what to study next.
  ///
  /// Returns up to [maxResults] lessons, most recommended first.
  List<SmartRecommendation> recommend({
    required List<Lesson> lessons,
    required List<SessionDigest> sessions,
    required List<DailyActivity> dailyActivity,
    required RangeStats rangeStats,
    required AnalyticsInsights insights,
    required List<int> baseIntervalsDays,
    int maxResults = 5,
    DateTime? now,
  }) {
    final reference = now ?? DateTime.now();
    final lessonMap = {for (var l in lessons) l.lessonId!: l};

    // Build signals for each lesson
    final lessonSignals = <int, _LessonSignals>{};

    // 1. Retention urgency (from AnalyticsService)
    final retentionSignals = _buildRetentionSignals(insights, lessonMap);
    for (final e in retentionSignals.entries) {
      lessonSignals.putIfAbsent(e.key, () => _LessonSignals()).retention =
          e.value;
    }

    // 2. Balance neglect (from AnalyticsService balance recommendations)
    final balanceSignals = _buildBalanceSignals(insights, lessonMap);
    for (final e in balanceSignals.entries) {
      lessonSignals.putIfAbsent(e.key, () => _LessonSignals()).balance =
          e.value;
    }

    // 3. Due soon (from FSRS/AdaptiveMemoryService)
    final dueSignals =
        _buildDueSignals(lessons, sessions, baseIntervalsDays, reference);
    for (final e in dueSignals.entries) {
      lessonSignals.putIfAbsent(e.key, () => _LessonSignals()).dueSoon =
          e.value;
    }

    // 4. Streak continuity (lessons studied in current streak)
    final streakSignals =
        _buildStreakSignals(dailyActivity, lessons, sessions, reference);
    for (final e in streakSignals.entries) {
      lessonSignals.putIfAbsent(e.key, () => _LessonSignals()).streak = e.value;
    }

    // 5. Goal alignment (placeholder - would come from user goals)
    final goalSignals = _buildGoalSignals(lessons, sessions);
    for (final e in goalSignals.entries) {
      lessonSignals.putIfAbsent(e.key, () => _LessonSignals()).goal = e.value;
    }

    // Score and rank
    final recommendations = <SmartRecommendation>[];
    for (final lesson in lessons) {
      final signals = lessonSignals[lesson.lessonId!] ?? _LessonSignals();
      final score = _computeScore(signals);
      if (score <= 0) continue;

      final primary = _primarySignal(signals);
      final explanation =
          _buildExplanation(lesson, signals, primary, insights, reference);

      recommendations.add(
        SmartRecommendation(
          lesson: lesson,
          score: score,
          signals: {
            'retention': signals.retention,
            'balance': signals.balance,
            'dueSoon': signals.dueSoon,
            'streak': signals.streak,
            'goal': signals.goal,
          },
          primaryReason: primary,
          explanation: explanation,
          confidence: _confidence(signals),
        ),
      );
    }

    recommendations.sort((a, b) => b.score.compareTo(a.score));
    return recommendations.take(maxResults).toList();
  }

  double _computeScore(_LessonSignals s) {
    return _weights.retentionUrgency * s.retention +
        _weights.balanceNeglect * s.balance +
        _weights.dueSoon * s.dueSoon +
        _weights.streakContinuity * s.streak +
        _weights.goalAlignment * s.goal;
  }

  String _primarySignal(_LessonSignals s) {
    final map = {
      'retention': s.retention * _weights.retentionUrgency,
      'balance': s.balance * _weights.balanceNeglect,
      'dueSoon': s.dueSoon * _weights.dueSoon,
      'streak': s.streak * _weights.streakContinuity,
      'goal': s.goal * _weights.goalAlignment,
    };
    return map.entries.reduce((a, b) => a.value > b.value ? a : b).key;
  }

  double _confidence(_LessonSignals s) {
    final vals = [s.retention, s.balance, s.dueSoon, s.streak, s.goal];
    final nonZero = vals.where((v) => v > 0).length;
    return (nonZero / 5.0).clamp(0.3, 1.0);
  }

  String _buildExplanation(
    Lesson lesson,
    _LessonSignals signals,
    String primary,
    AnalyticsInsights insights,
    DateTime reference,
  ) {
    final parts = <String>[];
    if (signals.retention > 0.3) parts.add('فراموشی بالا');
    if (signals.dueSoon > 0.3) parts.add('به موعد نزدیک');
    if (signals.balance > 0.3) parts.add('از نظر تعادل ضعیف');
    if (signals.streak > 0.3) parts.add('رکورد را ادامه می‌دهد');
    if (signals.goal > 0.3) parts.add('با هدف شما هم‌خوانی دارد');

    final reasonText = switch (primary) {
      'retention' => 'این درس در خطر فراموشی است',
      'balance' => 'این هفته به این درس کمتر وقت داده شده',
      'dueSoon' => 'مرور این درس به موعد رسیده',
      'streak' => 'مطالعه این درس رکورد روزانه‌تان را حفظ می‌کند',
      'goal' => 'با هدف مطالعه شما هم‌خوانی دارد',
      _ => 'پیشنهاد شده',
    };

    return '$reasonText. دلایل: ${parts.join('، ')}';
  }

  Map<int, double> _buildRetentionSignals(
    AnalyticsInsights insights,
    Map<int, Lesson> lessonMap,
  ) {
    final result = <int, double>{};
    for (final rec in insights.recommendations) {
      if (rec.reason == RecommendationReason.forgetting) {
        // urgency: critical=1.0, moderate=0.6
        final urgency = rec.urgency == RetentionUrgency.critical ? 1.0 : 0.6;
        result[rec.lessonId] = urgency;
      }
    }
    return result;
  }

  Map<int, double> _buildBalanceSignals(
    AnalyticsInsights insights,
    Map<int, Lesson> lessonMap,
  ) {
    final result = <int, double>{};
    for (final rec in insights.recommendations) {
      if (rec.reason == RecommendationReason.balance) {
        result[rec.lessonId] =
            1.0; // balance recommendations are equally important
      }
    }
    return result;
  }

  Map<int, double> _buildDueSignals(
    List<Lesson> lessons,
    List<SessionDigest> sessions,
    List<int> baseIntervalsDays,
    DateTime reference,
  ) {
    final result = <int, double>{};

    // Group sessions by lesson
    final sessionsByLesson = <int, List<SessionDigest>>{};
    for (final s in sessions) {
      sessionsByLesson.putIfAbsent(s.lessonId, () => []).add(s);
    }

    for (final lesson in lessons) {
      final lessonSessions = sessionsByLesson[lesson.lessonId!] ?? [];
      final flagged = lessonSessions
          .where((s) => s.durationSeconds > 0)
          .toList()
        ..sort((a, b) => a.startedAt.compareTo(b.startedAt));

      double dueScore = 0.0;

      if (fsrs != null) {
        // Use FSRS if available
        final state = _buildFSRSState(flagged, reference);
        if (state != null) {
          final r = fsrs!.getRetrievability(state, state.elapsedDays);
          dueScore = (1 - r)
              .clamp(0.0, 1.0)
              .toDouble(); // lower retrievability = more due
        }
      } else if (adaptiveMemory != null) {
        // Fallback to adaptive memory service
        final interval = adaptiveMemory!.nextInterval(
          flaggedSessions: flagged.map((s) {
            final end = s.startedAt.add(Duration(seconds: s.durationSeconds));
            return ReviewSession(
              lessonId: lesson.lessonId!,
              startTime: s.startedAt.toIso8601String(),
              endTime: end.toIso8601String(),
              durationSeconds: s.durationSeconds,
              countsAsReview: true,
              createdAt: DateTime.now().toIso8601String(),
            );
          }).toList(),
          baseIntervalsDays: baseIntervalsDays,
          nextIndex: flagged.length,
        );
        dueScore =
            (interval.intervalDays <= 1) ? 1.0 : 1.0 / interval.intervalDays;
      } else {
        // Simple heuristic: days since last review vs base interval
        if (flagged.isNotEmpty) {
          final last = flagged.last;
          final daysSince = reference.difference(last.startedAt).inDays;
          final target =
              baseIntervalsDays.isNotEmpty ? baseIntervalsDays[0] : 7;
          dueScore = (daysSince / target).clamp(0.0, 1.0);
        }
      }

      result[lesson.lessonId!] = dueScore.clamp(0.0, 1.0);
    }

    return result;
  }

  /// Replays a lesson's digests through FSRS with their real elapsed gaps.
  /// Digests carry no recall grades, so every past review is replayed as
  /// "good" (documented assumption); the resulting state's elapsedDays is
  /// the days from the last session to [reference], so retrievability
  /// reflects today. Returns null when there is no history to replay.
  FSRSState? _buildFSRSState(
    List<SessionDigest> sessions,
    DateTime reference,
  ) {
    if (sessions.isEmpty || fsrs == null) return null;
    var state = fsrs!.initState();
    DateTime? prev;
    for (final digest in sessions) {
      if (prev != null) {
        final gap = digest.startedAt.difference(prev).inDays;
        state = state.copyWith(
          elapsedDays: math.max(0, math.min(36500, gap)),
        );
      }
      state = fsrs!.repeat(state, FSRSGrade.good).state;
      prev = digest.startedAt;
    }
    final sinceLast = reference.difference(sessions.last.startedAt).inDays;
    return state.copyWith(
      elapsedDays: math.max(0, math.min(36500, sinceLast)),
    );
  }

  Map<int, double> _buildStreakSignals(
    List<DailyActivity> dailyActivity,
    List<Lesson> lessons,
    List<SessionDigest> sessions,
    DateTime reference,
  ) {
    final result = <int, double>{};
    final activeDays = dailyActivity.where((d) => d.totalSeconds > 0).toList()
      ..sort((a, b) => b.date.compareTo(a.date)); // newest first

    // Current streak in calendar days. An empty today does not reset a live
    // streak (same grace as AnalyticsService._calculateStreak): matching
    // compares dates, never instants, so a time-bearing reference works.
    final today = DateTime(reference.year, reference.month, reference.day);
    var cursor = today;
    if (activeDays.isNotEmpty && activeDays.first.date != today) {
      cursor = today.subtract(const Duration(days: 1));
    }
    int streak = 0;
    for (final day in activeDays) {
      if (day.date == cursor) {
        streak++;
        cursor = cursor.subtract(const Duration(days: 1));
      } else {
        break;
      }
    }

    // Lessons studied during current streak get bonus
    final streakDates = activeDays.take(streak).map((d) => d.date).toSet();
    for (final lesson in lessons) {
      final lessonSessions =
          sessions.where((s) => s.lessonId == lesson.lessonId).toList();
      int streakSessions = 0;
      for (final s in lessonSessions) {
        if (streakDates.contains(
          DateTime(s.startedAt.year, s.startedAt.month, s.startedAt.day),
        )) {
          streakSessions++;
        }
      }
      result[lesson.lessonId!] =
          (streakSessions / (streak + 1)).clamp(0.0, 1.0);
    }

    return result;
  }

  Map<int, double> _buildGoalSignals(
    List<Lesson> lessons,
    List<SessionDigest> sessions,
  ) {
    // Placeholder - would integrate with user goals
    return {for (var l in lessons) l.lessonId!: 0.0};
  }
}

/// Internal signal holder for one lesson.
class _LessonSignals {
  double retention = 0.0;
  double balance = 0.0;
  double dueSoon = 0.0;
  double streak = 0.0;
  double goal = 0.0;
}
