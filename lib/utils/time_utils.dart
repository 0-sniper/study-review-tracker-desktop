/// Local-calendar arithmetic. Pure Dart, no Flutter dependency.
///
/// Formatting used to live here too, which is how the app ended up with three
/// numbering systems and Gregorian dates in a Persian interface. Everything
/// that produces user-visible text now lives in
/// `lib/core/formatting/fa_format.dart`; this file is only arithmetic.
library;

/// Keeps persisted active time consistent with the wall-clock session range.
/// A stale or duplicated timer state must never create a duration longer than
/// the recorded start-to-end interval.
Duration reconcileActiveDuration({
  required Duration activeDuration,
  required Duration wallClockDuration,
}) {
  final safeWallClock = wallClockDuration.isNegative
      ? Duration.zero
      : wallClockDuration;
  if (activeDuration.isNegative || activeDuration > safeWallClock) {
    return safeWallClock;
  }
  return activeDuration;
}

DateTime parseStoredLocalTime(String iso8601) {
  return DateTime.parse(iso8601).toLocal();
}

/// Whole calendar days between the local dates of [from] and [to].
///
/// `to.difference(from).inDays` measures elapsed 24-hour periods, so a
/// spring-forward day (23 local hours) makes two adjacent midnights differ by
/// 0 days and shifts every later date back one slot. Comparing the date
/// components in UTC gives every calendar day the same 24 hours; the result
/// is negative when [to] is before [from].
int calendarDaysBetween(DateTime from, DateTime to) {
  final localFrom = from.toLocal();
  final localTo = to.toLocal();
  return DateTime.utc(localTo.year, localTo.month, localTo.day)
      .difference(DateTime.utc(localFrom.year, localFrom.month, localFrom.day))
      .inDays;
}

/// Local midnight of the day [dt] falls on.
DateTime localMidnight(DateTime dt) {
  final local = dt.toLocal();
  return DateTime(local.year, local.month, local.day);
}

/// Local midnight [days] calendar days after [dt] (negative values go back).
///
/// Uses calendar arithmetic rather than `add(Duration(days:))`, which drifts by
/// an hour across a DST transition and can yield the same day twice or skip one.
DateTime addLocalDays(DateTime dt, int days) {
  final local = dt.toLocal();
  return DateTime(local.year, local.month, local.day + days);
}

/// Start of the Iranian calendar week (Saturday) containing [dt].
///
/// `DateTime.weekday` is 1 (Mon) - 7 (Sun); `(weekday + 1) % 7` gives the number
/// of days elapsed since the most recent Saturday.
DateTime startOfIranianWeek(DateTime dt) {
  final midnight = localMidnight(dt);
  return addLocalDays(midnight, -((midnight.weekday + 1) % 7));
}
