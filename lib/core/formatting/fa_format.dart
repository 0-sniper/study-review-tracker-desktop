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

import './jalali.dart';

const String _western = '0123456789';
const String _eastern = '۰۱۲۳۴۵۶۷۸۹';

/// The Arabic-Indic digits (U+0660..U+0669). Some Persian keyboards and older
/// spreadsheet imports produce these instead of the Persian forms; they are
/// the same numbers and must never make a valid entry unreadable.
const String _arabicIndic = '٠١٢٣٤٥٦٧٨٩';

/// Inline separator for compact Persian summaries (`۱۸س ۲۶د، ۹۴ مرور`).
///
/// A real comma, not a decorative middle dot: the accessibility rules for
/// this UI forbid dot and bar glyphs that only divide two fragments.
const String kInlineSeparator = '،';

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

/// Joins two facts into one RTL sentence: `faDotJoin(['الف', 'ب'])` -> «الف، ب».
String faDotJoin(List<String> parts) => rtl(parts.join(' $kInlineSeparator '));

String toPersianDigits(String value) {
  final buffer = StringBuffer();
  for (final char in value.split('')) {
    final index = _western.indexOf(char);
    buffer.write(index < 0 ? char : _eastern[index]);
  }
  return buffer.toString();
}

/// Latin digits for text the user typed, in either Persian or Arabic-Indic
/// form: `۱۲۳` and `١٢٣` both -> `123`.
String toWesternDigits(String value) {
  final buffer = StringBuffer();
  for (final char in value.split('')) {
    final eastern = _eastern.indexOf(char);
    final arabic = _arabicIndic.indexOf(char);
    buffer.write(
      eastern >= 0
          ? _western[eastern]
          : (arabic >= 0 ? _western[arabic] : char),
    );
  }
  return buffer.toString();
}

/// A whole number the user typed: «۱۲» -> 12, «١٢» -> 12, «12» -> 12.
///
/// Returns null for anything that is not one integer - a clock, a decimal or
/// a stray letter - so a field can refuse the value with its own message
/// instead of showing a silent zero. Range rules stay with the caller: «۷۵»
/// parses here and a 0..59 minute field is what refuses it.
int? parseFaInt(String value) => int.tryParse(toWesternDigits(value).trim());

/// A decimal number the user typed: «۳۰٫۵» -> 30.5.
///
/// Folds both digit sets and the Persian decimal separator (U+066B), so a
/// value copied from the app's own Persian display is still a number. Returns
/// null for anything that is not one real number: `Infinity` and `NaN` parse
/// as doubles in Dart but have no value in seconds or minutes, so they are
/// refused here instead of surfacing as a crash at the first `.round()`.
double? parseFaDouble(String value) {
  final parsed = double.tryParse(
    toWesternDigits(value).trim().replaceAll('٫', '.'),
  );
  return parsed != null && parsed.isFinite ? parsed : null;
}

/// A clock reading in either digit set: «۱۲:۳۴» -> hour 12, minute 34.
///
/// The hour and minute must name a real time of day (0..23, 0..59), so
/// «۲۵:۰۰» and «۱۲:۶۰» are not clocks. This is the one reader for the `HH:mm`
/// columns the CSV importer restores and for any time field that reads typed
/// text, so the two can never disagree about what a clock is.
(int, int)? parseFaClock(String value) {
  final parts = toWesternDigits(value).split(':');
  if (parts.length != 2) return null;
  final hour = int.tryParse(parts[0].trim());
  final minute = int.tryParse(parts[1].trim());
  if (hour == null || minute == null) return null;
  if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
  return (hour, minute);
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

/// What both surfaces say when there is no usable difficulty: no graded
/// history for the lesson, or a stored value that is not a number at all.
const String faNoDifficultyNote =
    'برای سختی این درس هنوز مرورِ ارزیابی‌شده‌ای ثبت نشده.';

/// Difficulty lives on a 1-10 scale. A value outside it is clamped, and a
/// value that is not finite is not a reading at all - null, never a silent
/// zero or a NaN that reaches a sentence.
double? clampDifficulty(double value) =>
    value.isFinite ? value.clamp(1.0, 10.0).toDouble() : null;

/// `سختی مدل برای این درس: ۹٫۶ از ۱۰` - the model's own judgement, in the one
/// place its range and wording live so the card and the lesson sheet cannot
/// drift apart.
///
/// [personalized] marks a reading that came from the lesson's own verified
/// curve instead of the aggregate fit: the number is only trustworthy if the
/// reader knows which model produced it.
String faDifficultyNote(double difficulty, {bool personalized = false}) {
  final reading = clampDifficulty(difficulty);
  if (reading == null) return faNoDifficultyNote;
  final note =
      'سختی مدل برای این درس: ${faNum(reading, fractionDigits: 1)} از ۱۰';
  // Parentheses, not a dot: the provenance is an aside about the number.
  return personalized ? '$note (مدل شخصی)' : note;
}

/// `۴۸۰٪`. The percent sign is the Arabic one so it sits correctly in RTL.
String faPercent(num value) => '${faNum(value)}٪';

/// `۲۵٪ بیشتر`, `۱۰٪ کمتر`, `بی‌تغییر` - a change stated as a word, never as
/// a signed number.
///
/// A bare «-۱۰٪» inside an RTL sentence reorders unpredictably and the
/// hyphen reads as a range dash, so the direction is spelled out instead:
/// the same sentence can then be joined with `faInlineJoin` beside the baseline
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
      (a, b) => ((values[b] * 100) % total).compareTo(
        (values[a] * 100) % total,
      ),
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

/// `۰۸:۴۸ تا ۰۹:۳۹` as one LTR run, so the start always appears first.
///
/// A word rather than a dash: the range is read aloud correctly and the
/// string no longer needs a punctuation glyph to act as a joiner.
String faTimeRange(DateTime start, DateTime end) {
  String local(DateTime value) {
    final v = value.toLocal();
    return toPersianDigits(
      '${v.hour.toString().padLeft(2, '0')}:${v.minute.toString().padLeft(2, '0')}',
    );
  }

  return ltr('${local(start)} تا ${local(end)}');
}

/// `۰۱:۲۳:۴۵` for the live timer, LTR-pinned with Latin digits so the
/// tabular-figures font feature keeps the readout from jittering.
String faStopwatch(Duration duration) {
  String pad(int value) => value.toString().padLeft(2, '0');
  final hours = duration.inHours;
  final minutes = duration.inMinutes % 60;
  final seconds = duration.inSeconds % 60;
  return '${pad(hours)}:${pad(minutes)}:${pad(seconds)}';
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

/// `۱۸س ۲۶د، ۹۴ مرور`.
String faStudySummary({required num totalSeconds, required int reviewCount}) {
  return rtl(
    '${faDurationPlain(totalSeconds)}$kInlineSeparator ${faNum(reviewCount)} مرور',
  );
}

/// Joins pre-formatted Persian fragments with the inline comma and pins the
/// whole run RTL, so a lesson name beside dates/times cannot reorder.
///
/// Each fragment may already carry its own embedding ([faDate], [faTimeRange],
/// [faDuration] do) - nesting an outer [rtl] run is safe and keeps the
/// separators inside the Persian run instead of leaking into the LTR clock.
String faInlineJoin(List<String> parts) =>
    rtl(parts.join('$kInlineSeparator '));

/// `۰ دقیقه`, `۶۲ دقیقه`, `۱٬۴۳۳ دقیقه` - whole minutes, never seconds.
///
/// Today/goal progress reads in the unit the goal is set in (minutes), so a
/// running total never shows `۳۷۲۰ث` beside a `۲۵۰ دقیقه` goal.
String faMinutes(num seconds) => '${faNum((seconds / 60).round())} دقیقه';
