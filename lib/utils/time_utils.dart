/// Formatting helpers. Pure Dart, no Flutter dependency.
library;

/// Compact human-readable duration for the Persian RTL interface, e.g.
/// 45 -> "۴۵ث", 125 -> "۲د ۵ث", 4920 -> "۱س ۲۲د".
///
/// Kept this short deliberately: it appears inside fixed-width stat cards and
/// heatmap tooltips, and spelling the units out overflows them.
String formatDuration(num seconds) {
  final total = seconds.round();
  if (total < 60) return '${_fa(total)}ث';

  final minutes = total ~/ 60;
  final secs = total % 60;
  if (minutes < 60) {
    return secs > 0 ? '${_fa(minutes)}د ${_fa(secs)}ث' : '${_fa(minutes)}د';
  }

  final hours = minutes ~/ 60;
  final mins = minutes % 60;
  return mins > 0 ? '${_fa(hours)}س ${_fa(mins)}د' : '${_fa(hours)}س';
}

/// Persian-Indic digits, so numbers match the surrounding Persian text.
String toPersianDigits(String value) {
  const western = '0123456789';
  const eastern = '۰۱۲۳۴۵۶۷۸۹';
  return value.split('').map((char) {
    final index = western.indexOf(char);
    return index < 0 ? char : eastern[index];
  }).join();
}

String _fa(int value) => toPersianDigits(value.toString());

/// Compact but unambiguous summary used across the RTL desktop interface.
String formatStudySummary({
  required num totalSeconds,
  required int reviewCount,
}) {
  return '${formatDuration(totalSeconds)} · ${_fa(reviewCount)} مرور';
}

/// Keeps persisted active time consistent with the wall-clock session range.
/// A stale or duplicated timer state must never create a duration longer than
/// the recorded start-to-end interval.
Duration reconcileActiveDuration({
  required Duration activeDuration,
  required Duration wallClockDuration,
}) {
  final safeWallClock =
      wallClockDuration.isNegative ? Duration.zero : wallClockDuration;
  if (activeDuration.isNegative || activeDuration > safeWallClock) {
    return safeWallClock;
  }
  return activeDuration;
}

String _pad2(int value) => value.toString().padLeft(2, '0');

/// HH:MM:SS, for the live review timer.
String formatHms(Duration duration) {
  final h = duration.inHours;
  final m = duration.inMinutes % 60;
  final s = duration.inSeconds % 60;
  return '${_pad2(h)}:${_pad2(m)}:${_pad2(s)}';
}

DateTime parseStoredLocalTime(String iso8601) {
  return DateTime.parse(iso8601).toLocal();
}

String formatDateShort(DateTime dt) {
  final local = dt.toLocal();
  return '${local.year.toString().padLeft(4, '0')}-${_pad2(local.month)}-${_pad2(local.day)}';
}

String formatTimeShort(DateTime dt) {
  final local = dt.toLocal();
  return '${_pad2(local.hour)}:${_pad2(local.minute)}';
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
