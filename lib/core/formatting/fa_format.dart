/// The single entry point for anything numeric or calendar-shaped that reaches
/// the screen.
///
/// Before this module existed the app mixed three numbering systems on one
/// screen - `toPersianDigits` in some places, `intl.NumberFormat('fa_IR')` in
/// others, and raw `$value` interpolation in the rest - and rendered Gregorian
/// dates inside a fully Persian interface. Nothing in the UI should format a
/// number or a date itself; it should call something here.
///
/// Pure Dart, no Flutter import, so it is testable without a binding.
library;

import 'jalali.dart';

const String _western = '0123456789';
const String _eastern = '۰۱۲۳۴۵۶۷۸۹';

/// Shared middle-dot separator for inline summaries (`۱۸س ۲۶د · ۹۴ مرور`).
///
/// One constant instead of a literal `·` in every widget, so the separator
/// cannot drift into `-`, `|`, or a differently-spaced dot in one place.
const String kMiddleDot = '·';

/// Unicode bidi controls. Mixed Persian/numeric strings inside an RTL
/// paragraph reorder unpredictably - a clock range rendered as `09:39–08:48`
/// instead of `08:48–09:39`, a duration as `س ۲۶د۱۸` instead of `۱۸س ۲۶د`.
/// Wrapping a run pins its internal direction without forcing the direction of
/// the widget around it, which is what `textDirection: TextDirection.ltr` on
/// the whole `Text` was doing wrong.
const String _lre = '\u202A'; // LEFT-TO-RIGHT EMBEDDING
const String _rle = '\u202B'; // RIGHT-TO-LEFT EMBEDDING
const String _pdf = '\u202C'; // POP DIRECTIONAL FORMATTING

/// Pins [text] to left-to-right order. Use for clock times, ranges, and any
/// Latin-script token embedded in Persian copy.
String ltr(String text) => '$_lre$text$_pdf';

/// Pins [text] to right-to-left order. Use for compact Persian strings that
/// mix digits and unit letters, such as `۱۸س ۲۶د`.
String rtl(String text) => '$_rle$text$_pdf';

String toPersianDigits(String value) {
  final buffer = StringBuffer();
  for (final char in value.split('')) {
    final index = _western.indexOf(char);
    buffer.write(index < 0 ? char : _eastern[index]);
  }
  return buffer.toString();
}

/// Latin digits for a value a Persian (or Latin) keyboard typed into a field:
/// `۳۷` → `37`, `1۲` → `12`. Every other character is left untouched, so the
/// result is only as numeric as the input was.
String toWesternDigits(String value) {
  final buffer = StringBuffer();
  for (final char in value.split('')) {
    final index = _eastern.indexOf(char);
    buffer.write(index < 0 ? char : _western[index]);
  }
  return buffer.toString();
}

/// Persian-Indic numerals with an Arabic thousands separator:
/// `1234` → `۱٬۲۳۴`, `23.5` → `۲۳٫۵`.
String faNum(num value, {int fractionDigits = 0}) {
  final text = fractionDigits == 0
      ? value.round().toString()
      : value.toStringAsFixed(fractionDigits);
  final parts = text.split('.');
  final negative = parts.first.startsWith('-');
  final whole = negative ? parts.first.substring(1) : parts.first;

  final buffer = StringBuffer();
  for (var i = 0; i < whole.length; i++) {
    if (i > 0 && (whole.length - i) % 3 == 0) buffer.write('٬');
    buffer.write(whole[i]);
  }
  if (parts.length > 1) {
    buffer
      ..write('٫')
      ..write(parts[1]);
  }
  return toPersianDigits('${negative ? '-' : ''}$buffer');
}

/// `۴۸۰٪`. The percent sign is the Arabic one so it sits correctly in RTL.
String faPercent(num value) => '${faNum(value)}٪';

/// `۲۵٪ بیشتر`, `۱۰٪ کمتر`, `بی‌تغییر` - a change stated as a word, never as
/// a signed number.
///
/// A bare «-۱۰٪» inside an RTL sentence reorders unpredictably and the
/// hyphen reads as a range dash, so the direction is spelled out instead:
/// the same sentence can then be joined with `faDotJoin` beside the baseline
/// it was measured against.
String faChangePercent(int percent) {
  if (percent == 0) return 'بی‌تغییر';
  final direction = percent > 0 ? 'بیشتر' : 'کمتر';
  return '${faPercent(percent.abs())} $direction';
}

/// Whole-percent shares that always add up to exactly 100.
///
/// Rounding each row independently (`.round()` per share) can hand out 101 or
/// 99 - the lesson table once read 34 + 31 + 19 + 17. Largest remainder
/// floors every share and deals the leftover points to the largest fractions,
/// so the column and the radar agree and the total row can honestly print 100.
///
/// Returns all zeros when the total is not positive.
List<int> largestRemainderPercents(List<int> values) {
  final total = values.fold<int>(0, (sum, value) => sum + value);
  if (total <= 0) return List<int>.filled(values.length, 0);
  final floors = [for (final value in values) (value * 100) ~/ total];
  var leftover = 100 - floors.fold<int>(0, (sum, floor) => sum + floor);
  final byFraction = List<int>.generate(values.length, (index) => index)
    ..sort(
      (a, b) =>
          ((values[b] * 100) % total).compareTo((values[a] * 100) % total),
    );
  for (var k = 0; k < leftover && k < byFraction.length; k++) {
    floors[byFraction[k]]++;
  }
  return floors;
}

/// `۱۴۰۵/۰۶/۲۴`, pinned RTL so the slashes do not migrate.
String faDate(DateTime dateTime) {
  final jalali = Jalali.fromDateTime(dateTime);
  final month = jalali.month.toString().padLeft(2, '0');
  final day = jalali.day.toString().padLeft(2, '0');
  return rtl(toPersianDigits('${jalali.year}/$month/$day'));
}

/// [faDate] without the bidi wrapper, for exports, tooltips, and tests -
/// control characters must never reach a CSV or XLSX cell.
String faDatePlain(DateTime dateTime) {
  final jalali = Jalali.fromDateTime(dateTime);
  final month = jalali.month.toString().padLeft(2, '0');
  final day = jalali.day.toString().padLeft(2, '0');
  return toPersianDigits('${jalali.year}/$month/$day');
}

/// [faTime] without the bidi wrapper, for exports and tests.
String faTimePlain(DateTime dateTime) {
  final local = dateTime.toLocal();
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return toPersianDigits('$hour:$minute');
}

/// `۲۴ شهریور ۱۴۰۵`, for headers and confirmation copy.
String faDateLong(DateTime dateTime) {
  final jalali = Jalali.fromDateTime(dateTime);
  return toPersianDigits('${jalali.day} ${jalali.monthName} ${jalali.year}');
}

/// `شنبه ۲۴ شهریور`.
String faDateWithWeekday(DateTime dateTime) {
  final jalali = Jalali.fromDateTime(dateTime);
  final weekday = Jalali.weekDayNames[jalali.weekDay - 1];
  return toPersianDigits('$weekday ${jalali.day} ${jalali.monthName}');
}

/// Single-letter weekday for chart axes: `ش`, `ی`, `د`…
String faWeekdayLetter(DateTime dateTime) =>
    Jalali.weekDayLetters[Jalali.fromDateTime(dateTime).weekDay - 1];

/// `۰۸:۴۸`, pinned LTR - a clock time reads left to right in Persian too.
String faTime(DateTime dateTime) {
  final local = dateTime.toLocal();
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return ltr(toPersianDigits('$hour:$minute'));
}

/// `۰۸:۴۸ – ۰۹:۳۹` as one LTR run, so the start always appears first.
String faTimeRange(DateTime start, DateTime end) {
  String local(DateTime value) {
    final v = value.toLocal();
    return toPersianDigits(
      '${v.hour.toString().padLeft(2, '0')}:${v.minute.toString().padLeft(2, '0')}',
    );
  }

  return ltr('${local(start)} – ${local(end)}');
}

/// `۰۱:۲۳:۴۵` for the live timer, Persian digits in an LTR-pinned run.
///
/// The readout used to keep Latin digits, but the calendar, the clocks and
/// every other figure in the interface are Persian. Vazirmatn's Persian
/// digits are 0.6587em wide under `tnum` (measured on the shipped font), so
/// the caller's tabular-figures setting still keeps the readout stable.
String faStopwatch(Duration duration) {
  String pad(int value) => value.toString().padLeft(2, '0');
  final hours = duration.inHours;
  final minutes = duration.inMinutes % 60;
  final seconds = duration.inSeconds % 60;
  return ltr(toPersianDigits('${pad(hours)}:${pad(minutes)}:${pad(seconds)}'));
}

/// Elapsed time the way a stopwatch reads it: `MM:SS` while under an hour,
/// `H:MM:SS` once it is longer. The hours are not padded, so an idle timer
/// reads `۰۰:۰۰` instead of eight zeroes.
String faStopwatchCompact(Duration duration) {
  String pad(int value) => value.toString().padLeft(2, '0');
  final hours = duration.inHours;
  final minutes = duration.inMinutes % 60;
  final seconds = duration.inSeconds % 60;
  final text = hours > 0
      ? '$hours:${pad(minutes)}:${pad(seconds)}'
      : '${pad(minutes)}:${pad(seconds)}';
  return ltr(toPersianDigits(text));
}

/// Compact Persian duration for stat cards and tooltips: `۴۵ث`, `۲د ۵ث`,
/// `۱س ۲۲د`. Pinned RTL because it mixes digits and Persian unit letters.
String faDuration(num seconds) => rtl(faDurationPlain(seconds));

/// [faDuration] without the bidi wrapper, for tests, tooltips, and exports.
String faDurationPlain(num seconds) {
  final total = seconds.round();
  if (total < 60) return '${faNum(total)}ث';

  final minutes = total ~/ 60;
  final remainingSeconds = total % 60;
  if (minutes < 60) {
    return remainingSeconds > 0
        ? '${faNum(minutes)}د ${faNum(remainingSeconds)}ث'
        : '${faNum(minutes)}د';
  }

  final hours = minutes ~/ 60;
  final remainingMinutes = minutes % 60;
  return remainingMinutes > 0
      ? '${faNum(hours)}س ${faNum(remainingMinutes)}د'
      : '${faNum(hours)}س';
}

/// The total of what a column of [faDuration] rows *prints*, not of the raw
/// seconds behind them.
///
/// [faDuration] floors each part on its own, so adding the raw seconds can
/// print a sum row that disagrees with the column above it (۴س ۳۰د + ۲س ۵۰د
/// + ۱س ۵۲د + ۱س printing beside ۱۰س ۱۳د). Rounding each part the way its row
/// prints it - seconds kept below an hour, dropped from an hour up - keeps
/// the sum row adding up.
String faDurationTotal(Iterable<num> parts) => rtl(faDurationTotalPlain(parts));

/// [faDurationTotal] without the bidi wrapper, for tests and exports.
String faDurationTotalPlain(Iterable<num> parts) {
  var sum = 0;
  for (final part in parts) {
    final rounded = part.round();
    sum += rounded < 3600 ? rounded : (rounded ~/ 60) * 60;
  }
  if (sum < 3600) return faDurationPlain(sum);

  final hours = sum ~/ 3600;
  final minutes = (sum % 3600) ~/ 60;
  final seconds = sum % 60;
  return '${faNum(hours)}س'
      '${minutes > 0 ? ' ${faNum(minutes)}د' : ''}'
      '${seconds > 0 ? ' ${faNum(seconds)}ث' : ''}';
}

/// `۱۸س ۲۶د · ۹۴ مرور`.
String faStudySummary({required num totalSeconds, required int reviewCount}) {
  return rtl(
    '${faDurationPlain(totalSeconds)} $kMiddleDot ${faNum(reviewCount)} مرور',
  );
}

/// Joins pre-formatted Persian fragments with the shared middle dot and pins
/// the whole run RTL, so a lesson name beside dates/times cannot reorder.
///
/// Each fragment may already carry its own embedding ([faDate], [faTimeRange],
/// [faDuration] do) - nesting an outer [rtl] run is safe and keeps the dot
/// separators inside the Persian run instead of leaking into the LTR clock.
String faDotJoin(List<String> parts) => rtl(parts.join(' $kMiddleDot '));

/// `۰ دقیقه`, `۶۲ دقیقه`, `۱٬۴۳۳ دقیقه` - whole minutes, never seconds.
///
/// Today/goal progress reads in the unit the goal is set in (minutes), so a
/// running total never shows `۳۷۲۰ث` beside a `۲۵۰ دقیقه` goal.
String faMinutes(num seconds) => '${faNum((seconds / 60).round())} دقیقه';
