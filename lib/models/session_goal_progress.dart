/// A session's target duration and the live progress against it.
///
/// The main timer and the floating overlay both read this one calculation, so
/// their remaining time and percentage cannot disagree. Pure Dart, so the
/// boundary behaviour is tested without a widget binding.
class SessionGoalProgress {
  const SessionGoalProgress({required this.elapsed, required this.goal});

  final Duration elapsed;
  final Duration goal;

  /// A goal of zero or less is not a target to count toward; treat it as
  /// reached instead of dividing by zero. The preference service clamps real
  /// goals to at least one minute, so this is only a defensive floor.
  bool get reached => goal <= Duration.zero || elapsed >= goal;

  Duration get remaining {
    if (reached) return Duration.zero;
    final left = goal - elapsed;
    return left.isNegative ? Duration.zero : left;
  }

  /// Whole seconds left, rounded up. Half a second left must read as
  /// «۱ث مانده», never as a zero that would contradict [reached].
  int get remainingSeconds =>
      reached ? 0 : (remaining.inMilliseconds / 1000).ceil();

  /// 0..1; exactly 1 only at the goal or past it.
  double get fraction {
    if (goal <= Duration.zero) return 1;
    return (elapsed.inMilliseconds / goal.inMilliseconds)
        .clamp(0.0, 1.0)
        .toDouble();
  }

  /// Floored, not rounded: ۲۴:۵۹ of a ۲۵-minute goal must read ۹۹٪, never
  /// ۱۰۰٪ one second before the goal is actually reached. The 100 boundary
  /// belongs to [reached], which is exactly `elapsed >= goal`.
  int get percent => reached ? 100 : (fraction * 100).floor();
}
