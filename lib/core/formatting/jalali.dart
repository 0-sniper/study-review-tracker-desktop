/// Gregorian ⇄ Jalali (Hijri-Shamsi) calendar conversion.
///
/// Pure Dart with no dependencies, so it can be unit-tested without a Flutter
/// binding and used from isolates. The algorithm is the standard arithmetic
/// one with the `_breaks` correction table (accurate for Jalali years
/// 1178-1633, i.e. roughly Gregorian 1799-2254) - the same one the
/// `shamsi_date` package implements. It is kept in-tree rather than pulled in
/// as a dependency because it is ~120 lines and the app needs exactly four
/// entry points from it.
library;

/// Jalali years at which the 33-year leap cycle shifts.
const List<int> _breaks = [
  -61, 9, 38, 199, 426, 686, 756, 818, 1111, 1181, //
  1210, 1635, 2060, 2097, 2192, 2262, 2324, 2394, 2456, 3178,
];

/// Truncating integer division (toward zero), matching the reference
/// implementation. Dart's `~/` already truncates toward zero.
int _div(int a, int b) => a ~/ b;

/// Remainder with the sign of the dividend, matching `_div`. Dart's `%` is
/// always non-negative, which would give different results for negative years.
int _mod(int a, int b) => a.remainder(b);

class _JalaliCalendar {
  const _JalaliCalendar(this.leap, this.gy, this.march);

  /// Years elapsed since the last leap year; 0 means [gy]'s Jalali year is
  /// itself a leap year.
  final int leap;
  final int gy;

  /// Day of March on which Farvardin 1 of the Jalali year falls.
  final int march;
}

_JalaliCalendar _calendar(int jy) {
  final gy = jy + 621;
  var leapJ = -14;
  var jp = _breaks.first;

  if (jy < jp || jy >= _breaks.last) {
    throw ArgumentError.value(jy, 'jy', 'خارج از بازهٔ پشتیبانی‌شدهٔ تقویم');
  }

  var jump = 0;
  for (var i = 1; i < _breaks.length; i++) {
    final jm = _breaks[i];
    jump = jm - jp;
    if (jy < jm) break;
    leapJ += _div(jump, 33) * 8 + _div(_mod(jump, 33), 4);
    jp = jm;
  }

  var n = jy - jp;
  leapJ += _div(n, 33) * 8 + _div(_mod(n, 33) + 3, 4);
  if (_mod(jump, 33) == 4 && jump - n == 4) leapJ += 1;

  final leapG = _div(gy, 4) - _div((_div(gy, 100) + 1) * 3, 4) - 150;
  final march = 20 + leapJ - leapG;

  if (jump - n < 6) n = n - jump + _div(jump + 4, 33) * 33;
  var leap = _mod(_mod(n + 1, 33) - 1, 4);
  if (leap == -1) leap = 4;

  return _JalaliCalendar(leap, gy, march);
}

/// Julian Day Number for a Gregorian date.
int _gregorianToJdn(int gy, int gm, int gd) {
  var d =
      _div((gy + _div(gm - 8, 6) + 100100) * 1461, 4) +
      _div(153 * _mod(gm + 9, 12) + 2, 5) +
      gd -
      34840408;
  d = d - _div(_div(gy + 100100 + _div(gm - 8, 6), 100) * 3, 4) + 752;
  return d;
}

({int gy, int gm, int gd}) _jdnToGregorian(int jdn) {
  var j = 4 * jdn + 139361631;
  j = j + _div(_div(4 * jdn + 183187720, 146097) * 3, 4) * 4 - 3908;
  final i = _div(_mod(j, 1461), 4) * 5 + 308;
  final gd = _div(_mod(i, 153), 5) + 1;
  final gm = _mod(_div(i, 153), 12) + 1;
  final gy = _div(j, 1461) - 100100 + _div(8 - gm, 6);
  return (gy: gy, gm: gm, gd: gd);
}

/// A date on the Iranian calendar.
///
/// Deliberately date-only: the app stores instants as UTC ISO-8601 and this
/// type exists solely to render and pick them. Convert with
/// [Jalali.fromDateTime] at the display boundary and [toDateTime] when a
/// picker hands a date back.
class Jalali implements Comparable<Jalali> {
  const Jalali(this.year, this.month, this.day);

  final int year;
  final int month;
  final int day;

  /// Persian month names, indexed from 1.
  static const List<String> monthNames = [
    '',
    'فروردین',
    'اردیبهشت',
    'خرداد',
    'تیر',
    'مرداد',
    'شهریور',
    'مهر',
    'آبان',
    'آذر',
    'دی',
    'بهمن',
    'اسفند',
  ];

  /// Weekday names starting at Saturday, matching [weekDay].
  static const List<String> weekDayNames = [
    'شنبه',
    'یک‌شنبه',
    'دوشنبه',
    'سه‌شنبه',
    'چهارشنبه',
    'پنج‌شنبه',
    'جمعه',
  ];

  /// Single-letter weekday labels starting at Saturday, for chart axes.
  static const List<String> weekDayLetters = [
    'ش',
    'ی',
    'د',
    'س',
    'چ',
    'پ',
    'ج',
  ];

  /// Converts the **local** calendar day of [dateTime]. Callers holding a UTC
  /// instant must pass `dateTime.toLocal()` (or rely on this doing it), which
  /// is what every display path in the app wants.
  factory Jalali.fromDateTime(DateTime dateTime) {
    final local = dateTime.toLocal();
    final jdn = _gregorianToJdn(local.year, local.month, local.day);
    return Jalali._fromJdn(jdn);
  }

  factory Jalali.now() => Jalali.fromDateTime(DateTime.now());

  factory Jalali._fromJdn(int jdn) {
    final gy = _jdnToGregorian(jdn).gy;
    var jy = gy - 621;
    final calendar = _calendar(jy);
    final farvardinFirst = _gregorianToJdn(gy, 3, calendar.march);
    var k = jdn - farvardinFirst;

    if (k >= 0) {
      if (k <= 185) {
        return Jalali(jy, 1 + _div(k, 31), _mod(k, 31) + 1);
      }
      k -= 186;
    } else {
      jy -= 1;
      k += 179;
      if (calendar.leap == 1) k += 1;
    }
    return Jalali(jy, 7 + _div(k, 30), _mod(k, 30) + 1);
  }

  int get _jdn =>
      _gregorianToJdn(_calendar(year).gy, 3, _calendar(year).march) +
      (month - 1) * 31 -
      _div(month, 7) * (month - 7) +
      day -
      1;

  /// Local midnight (or the supplied wall-clock time) of this Jalali date.
  DateTime toDateTime({int hour = 0, int minute = 0}) {
    final gregorian = _jdnToGregorian(_jdn);
    return DateTime(gregorian.gy, gregorian.gm, gregorian.gd, hour, minute);
  }

  bool get isLeapYear => _calendar(year).leap == 0;

  /// 31 for Farvardin-Shahrivar, 30 for Mehr-Bahman, 29 or 30 for Esfand.
  int get monthLength {
    if (month <= 6) return 31;
    if (month <= 11) return 30;
    return isLeapYear ? 30 : 29;
  }

  /// 1 = Saturday … 7 = Friday, matching the Iranian week that
  /// `startOfIranianWeek` in `time_utils.dart` already assumes.
  int get weekDay {
    final weekday = toDateTime().weekday; // 1 = Monday … 7 = Sunday
    return (weekday + 1) % 7 + 1;
  }

  Jalali addMonths(int delta) {
    final total = (year * 12 + (month - 1)) + delta;
    final newYear = _div(total, 12);
    final newMonth = _mod(total, 12) + 1;
    final clamped = Jalali(newYear, newMonth, 1);
    return Jalali(newYear, newMonth, day.clamp(1, clamped.monthLength));
  }

  Jalali get firstOfMonth => Jalali(year, month, 1);

  String get monthName => monthNames[month];

  @override
  int compareTo(Jalali other) {
    if (year != other.year) return year.compareTo(other.year);
    if (month != other.month) return month.compareTo(other.month);
    return day.compareTo(other.day);
  }

  @override
  bool operator ==(Object other) =>
      other is Jalali &&
      other.year == year &&
      other.month == month &&
      other.day == day;

  @override
  int get hashCode => Object.hash(year, month, day);

  @override
  String toString() =>
      '$year/${month.toString().padLeft(2, '0')}/${day.toString().padLeft(2, '0')}';
}
