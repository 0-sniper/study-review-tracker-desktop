/// Formatting helpers. Pure Dart, no Flutter dependency.
library;

/// Compact human-readable duration, e.g. 45 -> "45s", 125 -> "2m 5s",
/// 4920 -> "1h 22m".
String formatDuration(num seconds) {
  final total = seconds.round();
  if (total < 60) return '${total}s';

  final minutes = total ~/ 60;
  final secs = total % 60;
  if (minutes < 60) {
    return secs > 0 ? '${minutes}m ${secs}s' : '${minutes}m';
  }

  final hours = minutes ~/ 60;
  final mins = minutes % 60;
  return mins > 0 ? '${hours}h ${mins}m' : '${hours}h';
}

/// Compact but unambiguous summary used across the RTL desktop interface.
String formatStudySummary({
  required num totalSeconds,
  required int reviewCount,
}) {
  return '${formatDuration(totalSeconds)} · $reviewCount مرور';
}

String _pad2(int value) => value.toString().padLeft(2, '0');

/// HH:MM:SS, for the live review timer.
String formatHms(Duration duration) {
  final h = duration.inHours;
  final m = duration.inMinutes % 60;
  final s = duration.inSeconds % 60;
  return '${_pad2(h)}:${_pad2(m)}:${_pad2(s)}';
}

String formatDateShort(DateTime dt) {
  return '${dt.year.toString().padLeft(4, '0')}-${_pad2(dt.month)}-${_pad2(dt.day)}';
}

String formatTimeShort(DateTime dt) => '${_pad2(dt.hour)}:${_pad2(dt.minute)}';
