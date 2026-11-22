import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';

void main() {
  group('toPersianDigits', () {
    test('converts Western digits to Persian-Indic digits', () {
      expect(toPersianDigits('2026-08-29'), '۲۰۲۶-۰۸-۲۹');
      expect(toPersianDigits('no digits'), 'no digits');
    });
  });

  group('toWesternDigits', () {
    test('converts Persian-Indic digits back for numeric parsing', () {
      expect(toWesternDigits('۳۷'), '37');
      expect(toWesternDigits('1۲'), '12');
      expect(toWesternDigits('abc'), 'abc');
    });
  });

  group('faNum', () {
    test('formats an integer with Persian digits, no separator below 1000', () {
      expect(faNum(45), '۴۵');
      expect(faNum(0), '۰');
    });

    test('groups thousands with the Arabic thousands separator', () {
      expect(faNum(1234), '۱٬۲۳۴');
      expect(faNum(1234567), '۱٬۲۳۴٬۵۶۷');
    });

    test('formats a fractional value with the requested precision', () {
      expect(faNum(23.5, fractionDigits: 1), '۲۳٫۵');
    });

    test('rounds to the nearest integer when fractionDigits is omitted', () {
      expect(faNum(23.6), '۲۴');
    });
  });

  test('faPercent appends the Arabic percent sign', () {
    expect(faPercent(45), '۴۵٪');
    expect(faPercent(0), '۰٪');
  });

  group('faChangePercent', () {
    test('states the direction as a word instead of a signed number', () {
      expect(faChangePercent(25), '۲۵٪ بیشتر');
      expect(faChangePercent(-10), '۱۰٪ کمتر');
      expect(faChangePercent(0), 'بی‌تغییر');
    });
  });

  group('faDurationPlain', () {
    // Same expected values as the pre-rebuild formatDuration tests - the
    // rebuild moved this function, not its behavior.
    test('seconds only, under a minute', () {
      expect(faDurationPlain(45), '۴۵ث');
    });

    test('minutes and seconds', () {
      expect(faDurationPlain(125), '۲د ۵ث');
    });

    test('whole minutes omit a zero-seconds suffix', () {
      expect(faDurationPlain(120), '۲د');
    });

    test('hours and minutes', () {
      expect(faDurationPlain(4920), '۱س ۲۲د');
    });

    test('whole hours omit a zero-minutes suffix', () {
      expect(faDurationPlain(7200), '۲س');
    });
  });

  test('faDuration wraps faDurationPlain in an RTL bidi run', () {
    expect(faDuration(786), rtl(faDurationPlain(786)));
  });

  group('faDurationTotal', () {
    // The total is the sum of what the rows print, not of the seconds behind
    // them: a table whose column adds up to a different figure than its sum
    // row reads as broken.
    test('adds the printed rows, including the documented drift', () {
      expect(faDurationTotalPlain([16215, 10215, 6735, 3615]), '۱۰س ۱۲د');
    });

    test('two half-hours print as one hour and one minute', () {
      expect(faDurationTotalPlain([1830, 1830]), '۱س ۱د');
    });

    test('keeps seconds a short row shows below the hour branch', () {
      // 3599 prints as ۵۹د ۵۹ث and 3600 as ۱س, so the total keeps seconds.
      expect(faDurationTotalPlain([3599, 3600]), '۱س ۵۹د ۵۹ث');
    });

    test('omits a zero minutes part', () {
      expect(faDurationTotalPlain([45, 3600]), '۱س ۴۵ث');
    });

    test('an empty list is zero seconds', () {
      expect(faDurationTotalPlain([]), '۰ث');
    });

    test('faDurationTotal wraps the plain form in an RTL bidi run', () {
      expect(
        faDurationTotal([16215, 10215, 6735, 3615]),
        rtl(faDurationTotalPlain([16215, 10215, 6735, 3615])),
      );
    });
  });

  test(
    'faStudySummary combines duration and review count under one RTL run',
    () {
      expect(
        faStudySummary(totalSeconds: 786, reviewCount: 2),
        rtl('${faDurationPlain(786)} $kMiddleDot ${faNum(2)} مرور'),
      );
    },
  );

  group('kMiddleDot and faMinutes', () {
    test('the shared separator is a middle dot', () {
      expect(kMiddleDot, '·');
    });

    test('faMinutes renders whole minutes, never seconds', () {
      expect(faMinutes(0), '۰ دقیقه');
      expect(faMinutes(3720), '۶۲ دقیقه');
      expect(faMinutes(28800), '۴۸۰ دقیقه');
    });
  });

  group('faStopwatch', () {
    test('pads Persian hours, minutes, and seconds to two digits', () {
      // The readout follows the rest of the interface: Persian digits inside
      // an LTR run, so the clock never reorders in an RTL paragraph.
      expect(
        faStopwatch(const Duration(hours: 1, minutes: 2, seconds: 3)),
        ltr('۰۱:۰۲:۰۳'),
      );
      expect(faStopwatch(const Duration(seconds: 9)), ltr('۰۰:۰۰:۰۹'));
    });
  });

  group('faStopwatchCompact', () {
    test('under an hour the hours disappear', () {
      expect(
        faStopwatchCompact(const Duration(minutes: 2, seconds: 3)),
        ltr('۰۲:۰۳'),
      );
      expect(faStopwatchCompact(Duration.zero), ltr('۰۰:۰۰'));
    });

    test('past an hour it reads H:MM:SS without padding the hours', () {
      expect(
        faStopwatchCompact(const Duration(hours: 1, minutes: 2, seconds: 3)),
        ltr('۱:۰۲:۰۳'),
      );
      expect(
        faStopwatchCompact(const Duration(hours: 12, minutes: 0, seconds: 9)),
        ltr('۱۲:۰۰:۰۹'),
      );
    });
  });

  group('Jalali date formatting', () {
    // 2026-09-15 -> Jalali 1405/06/24, a Tuesday - see jalali_test.dart for
    // the calendar-conversion anchors this relies on.
    final reference = DateTime(2026, 9, 15);

    test('faDatePlain renders numeric slash-separated Jalali digits', () {
      expect(faDatePlain(reference), '۱۴۰۵/۰۶/۲۴');
    });

    test('faDate wraps faDatePlain in an RTL bidi run', () {
      expect(faDate(reference), rtl(faDatePlain(reference)));
    });

    test('faDateLong spells out the month name', () {
      expect(faDateLong(reference), '۲۴ شهریور ۱۴۰۵');
    });

    test('faDateWithWeekday prefixes the Persian weekday name', () {
      expect(faDateWithWeekday(reference), 'سه‌شنبه ۲۴ شهریور');
    });

    test('faWeekdayLetter returns a single Persian letter', () {
      expect(faWeekdayLetter(reference), 'س');
    });
  });

  group('faTime and faTimeRange', () {
    final start = DateTime(2026, 9, 7, 8, 48);
    final end = DateTime(2026, 9, 7, 9, 39);

    test('faTimePlain renders a zero-padded 24h clock time', () {
      expect(faTimePlain(start), '۰۸:۴۸');
    });

    test('faTime wraps faTimePlain in an LTR bidi run', () {
      expect(faTime(start), ltr(faTimePlain(start)));
    });

    test('faTimeRange keeps the start time first regardless of ambient '
        'text direction - this is the fix for the history table showing '
        'a range as "09:39-08:48" instead of "08:48-09:39"', () {
      expect(faTimeRange(start, end), ltr('۰۸:۴۸ – ۰۹:۳۹'));
    });
  });

  group('ltr/rtl bidi wrapping', () {
    test('ltr and rtl both leave the wrapped text recoverable', () {
      expect(ltr('08:48').contains('08:48'), isTrue);
      expect(rtl('۱۸س ۲۶د').contains('۱۸س ۲۶د'), isTrue);
    });

    test('ltr and rtl produce different wrappers for the same text', () {
      expect(ltr('x'), isNot(rtl('x')));
    });
  });

  group('faDotJoin', () {
    test('joins fragments with the shared dot under one RTL run', () {
      expect(faDotJoin(['الف', 'ب']), rtl('الف $kMiddleDot ب'));
    });

    test('history subtitle keeps name, date, range, and duration in order', () {
      final start = DateTime(2026, 9, 7, 8, 48);
      final end = DateTime(2026, 9, 7, 9, 39);
      final subtitle = faDotJoin([
        'فیزیک',
        faDate(start),
        faTimeRange(start, end),
        faDuration(600),
      ]);
      final name = subtitle.indexOf('فیزیک');
      final date = subtitle.indexOf(faDatePlain(start));
      final range = subtitle.indexOf('۰۸:۴۸');
      final duration = subtitle.indexOf(faDurationPlain(600));
      expect(name, greaterThanOrEqualTo(0));
      expect(date, greaterThan(name));
      expect(range, greaterThan(date));
      expect(duration, greaterThan(range));
    });

    test('hud sentence keeps review count before the goal minutes', () {
      final sentence = faDotJoin([
        '${faNum(3)} مرور',
        '${faNum(20)} از ${faNum(60)} دقیقه',
      ]);
      expect(
        sentence.indexOf('${faNum(3)} مرور'),
        lessThan(sentence.indexOf('${faNum(60)} دقیقه')),
      );
    });
  });

  group('largestRemainderPercents', () {
    test('shares always add up to exactly 100', () {
      // The naive per-row .round() gives 34 + 31 + 19 + 17 = 101.
      expect(largestRemainderPercents([340, 310, 190, 170]), [33, 31, 19, 17]);
    });

    test('an exact split is untouched', () {
      expect(largestRemainderPercents([120, 60]), [67, 33]);
      expect(largestRemainderPercents([50, 50]), [50, 50]);
      expect(largestRemainderPercents([100]), [100]);
    });

    test('zero and empty inputs stay zero', () {
      expect(largestRemainderPercents([0, 0]), [0, 0]);
      expect(largestRemainderPercents([]), isEmpty);
    });
  });
}
