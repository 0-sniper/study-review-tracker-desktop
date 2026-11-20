import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/models/session_goal_progress.dart';

void main() {
  const goal = Duration(minutes: 25);

  test('counts down and reports a floored percentage inside the goal', () {
    const progress = SessionGoalProgress(
      elapsed: Duration(minutes: 10),
      goal: goal,
    );

    expect(progress.remaining, const Duration(minutes: 15));
    expect(progress.remainingSeconds, 15 * 60);
    expect(progress.fraction, closeTo(0.4, 0.0001));
    expect(progress.percent, 40);
    expect(progress.reached, isFalse);
  });

  test('one second before the goal reads 99%, not 100%', () {
    const progress = SessionGoalProgress(
      elapsed: Duration(minutes: 24, seconds: 59),
      goal: goal,
    );

    expect(progress.remaining, const Duration(seconds: 1));
    expect(progress.remainingSeconds, 1);
    expect(progress.percent, 99);
    expect(progress.reached, isFalse);
  });

  test('a sub-second remainder rounds up so it never reads zero early', () {
    const progress = SessionGoalProgress(
      elapsed: Duration(minutes: 24, seconds: 59, milliseconds: 500),
      goal: goal,
    );

    expect(progress.remainingSeconds, 1);
    expect(progress.percent, 99);
    expect(progress.reached, isFalse);
  });

  test('the exact goal is reached with 0 left and 100%', () {
    const progress = SessionGoalProgress(elapsed: goal, goal: goal);

    expect(progress.reached, isTrue);
    expect(progress.remaining, Duration.zero);
    expect(progress.remainingSeconds, 0);
    expect(progress.fraction, 1);
    expect(progress.percent, 100);
  });

  test('overshooting keeps the goal reached and never goes negative', () {
    const progress = SessionGoalProgress(
      elapsed: Duration(minutes: 31, seconds: 12),
      goal: goal,
    );

    expect(progress.reached, isTrue);
    expect(progress.remaining, Duration.zero);
    expect(progress.remainingSeconds, 0);
    expect(progress.fraction, 1);
    expect(progress.percent, 100);
  });

  test('a non-positive goal is a defensive 100%, not a division by zero', () {
    const progress = SessionGoalProgress(
      elapsed: Duration(minutes: 3),
      goal: Duration.zero,
    );

    expect(progress.reached, isTrue);
    expect(progress.remaining, Duration.zero);
    expect(progress.fraction, 1);
    expect(progress.percent, 100);
  });
}
