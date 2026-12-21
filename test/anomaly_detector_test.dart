import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/session_digest.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/features/statistics/services/anomaly_detector.dart';

/// Isolation-forest anomaly detection over the daily study pattern.
///
/// Fixtures use a fixed local calendar so the day bucketing is stable, and
/// the detector's own seed keeps every forest score reproducible.
void main() {
  final base = DateTime(2026, 8, 1);
  DateTime day(int i) => DateTime(base.year, base.month, base.day + i);

  DailyActivity activity(int i, int minutes) => DailyActivity(
        date: day(i),
        reviewCount: minutes == 0 ? 0 : 1,
        totalSeconds: minutes * 60,
      );

  SessionDigest session(int i, int hour, int minutes, {int lessonId = 1}) =>
      SessionDigest(
        lessonId: lessonId,
        startedAt: day(i).add(Duration(hours: hour)),
        durationSeconds: minutes * 60,
      );

  List<DailyActivity> series(List<int> minutes) => [
        for (var i = 0; i < minutes.length; i++) activity(i, minutes[i]),
      ];

  /// One evening session per active day - the ordinary routine every fixture
  /// then breaks in exactly one way.
  List<SessionDigest> eveningSessions(List<int> minutes) => [
        for (var i = 0; i < minutes.length; i++)
          if (minutes[i] > 0) session(i, 21, minutes[i]),
      ];

  test('an empty history yields no anomalies', () {
    final anomalies = const StudyAnomalyDetector().detect(
      sessions: const [],
      dailyActivity: const [],
    );
    expect(anomalies, isEmpty);
  });

  test('a history shorter than two weeks yields no anomalies', () {
    const minutes = [45, 40, 50, 45, 42];
    final anomalies = const StudyAnomalyDetector().detect(
      sessions: eveningSessions(minutes),
      dailyActivity: series(minutes),
    );
    expect(anomalies, isEmpty);
  });

  test('a much longer day is flagged as unusually long, in Persian', () {
    final minutes = [for (var i = 0; i < 21; i++) 45];
    minutes[20] = 210;
    final anomalies = const StudyAnomalyDetector().detect(
      sessions: eveningSessions(minutes),
      dailyActivity: series(minutes),
    );
    expect(anomalies, hasLength(1));
    expect(anomalies.first.date, day(20));
    expect(anomalies.first.kind, StudyAnomalyKind.unusuallyLong);
    expect(anomalies.first.score, greaterThan(0.0));
    expect(anomalies.first.score, lessThanOrEqualTo(1.0));
    expect(anomalies.first.message, contains('۲۱۰'));
  });

  test('a night session is flagged as an odd hour', () {
    final minutes = [for (var i = 0; i < 21; i++) 45];
    minutes[20] = 40;
    final sessions = [
      ...eveningSessions(minutes)..removeLast(),
      session(20, 2, 40),
    ];
    final anomalies = const StudyAnomalyDetector().detect(
      sessions: sessions,
      dailyActivity: series(minutes),
    );
    final night = anomalies.singleWhere(
      (a) => a.date == day(20),
      orElse: () => throw TestFailure('night day was not flagged'),
    );
    expect(night.kind, StudyAnomalyKind.oddHour);
    expect(night.message, contains('۲'));
  });

  test('a sudden drop after a consistent streak is flagged', () {
    final minutes = [for (var i = 0; i < 21; i++) 45];
    minutes[20] = 8;
    final anomalies = const StudyAnomalyDetector().detect(
      sessions: eveningSessions(minutes),
      dailyActivity: series(minutes),
    );
    final drop = anomalies.singleWhere(
      (a) => a.date == day(20),
      orElse: () => throw TestFailure('drop day was not flagged'),
    );
    expect(drop.kind, StudyAnomalyKind.suddenDrop);
    expect(drop.message, contains('۴۵'));
  });

  test('a uniform history flags nothing', () {
    final minutes = [for (var i = 0; i < 21; i++) 45];
    final anomalies = const StudyAnomalyDetector().detect(
      sessions: eveningSessions(minutes),
      dailyActivity: series(minutes),
    );
    expect(anomalies, isEmpty);
  });

  test('detection is deterministic for the same input', () {
    final minutes = [for (var i = 0; i < 21; i++) 45];
    minutes[20] = 210;
    final detector = const StudyAnomalyDetector();
    final first = detector.detect(
      sessions: eveningSessions(minutes),
      dailyActivity: series(minutes),
    );
    final second = detector.detect(
      sessions: eveningSessions(minutes),
      dailyActivity: series(minutes),
    );
    expect(
      [for (final a in first) a.toString()],
      [for (final a in second) a.toString()],
    );
  });

  test('isolation scores rank the outlier above the median normal day', () {
    final minutes = [for (var i = 0; i < 21; i++) 45];
    minutes[20] = 210;
    final scores = const StudyAnomalyDetector().isolationScores(
      sessions: eveningSessions(minutes),
      dailyActivity: series(minutes),
    );
    expect(scores, hasLength(21));
    final normal = [...scores.sublist(0, 20)]..sort();
    expect(scores.last, greaterThan(normal[normal.length ~/ 2]));
    for (final score in scores) {
      expect(score, greaterThan(0.0));
      expect(score, lessThanOrEqualTo(1.0));
    }
  });

  test('at most five anomalies are returned, best first', () {
    // One spike every sixth day, five steady days between: each spike's
    // 7-day baseline holds exactly one other spike, so every spike qualifies.
    final minutes = [
      for (var i = 0; i < 40; i++) (i - 5) % 6 == 0 && i >= 5 ? 150 : 40,
    ];
    final anomalies = const StudyAnomalyDetector().detect(
      sessions: eveningSessions(minutes),
      dailyActivity: series(minutes),
    );
    expect(anomalies.length, lessThanOrEqualTo(5));
    for (var i = 1; i < anomalies.length; i++) {
      expect(
        anomalies[i - 1].score,
        greaterThanOrEqualTo(anomalies[i].score),
      );
    }
  });
}
