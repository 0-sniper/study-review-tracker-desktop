import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';

/// The one reader for numbers the user typed. A Persian keyboard can produce
/// Persian (۰-۹) or Arabic-Indic (٠-٩) digits; both mean the same number as
/// Latin digits, and anything that is not a number stays null so the caller's
/// existing validation message can refuse it. Display is unchanged: the app
/// still prints Persian digits.
void main() {
  group('toWesternDigits', () {
    test('folds both Persian digit sets and leaves other characters alone', () {
      expect(toWesternDigits('۰۱۲۳۴۵۶۷۸۹'), '0123456789');
      expect(toWesternDigits('٠١٢٣٤٥٦٧٨٩'), '0123456789');
      expect(toWesternDigits('۱۲a٣'), '12a3');
      expect(toWesternDigits('سلام'), 'سلام');
    });
  });

  group('parseFaInt', () {
    test('reads a whole number in Persian, Arabic-Indic and Latin', () {
      expect(parseFaInt('۱۲'), 12);
      expect(parseFaInt('١٢'), 12);
      expect(parseFaInt('12'), 12);
      expect(parseFaInt(' ۱۲ '), 12);
      expect(parseFaInt('۱۲۳۴'), 1234);
      expect(parseFaInt('۷۵'), 75);
    });

    test('refuses what is not one whole number', () {
      expect(parseFaInt(''), isNull);
      expect(parseFaInt('   '), isNull);
      expect(parseFaInt('الف'), isNull);
      expect(parseFaInt('۱۲:۳۴'), isNull);
      expect(parseFaInt('۱۲٫۵'), isNull);
      expect(parseFaInt('12a'), isNull);
    });
  });

  group('parseFaDouble', () {
    test('reads a decimal number in Persian, Arabic-Indic and Latin', () {
      expect(parseFaDouble('۳۰٫۵'), 30.5);
      expect(parseFaDouble('٣٠٫٥'), 30.5);
      expect(parseFaDouble('30.5'), 30.5);
      expect(parseFaDouble(' ۱۲ '), 12.0);
    });

    test('refuses what is not one number', () {
      expect(parseFaDouble(''), isNull);
      expect(parseFaDouble('   '), isNull);
      expect(parseFaDouble('الف'), isNull);
      expect(parseFaDouble('۱۲:۳۴'), isNull);
      // Dart's parser accepts these words as doubles; they are not a number a
      // field can use, and rounding them to seconds throws.
      expect(parseFaDouble('Infinity'), isNull);
      expect(parseFaDouble('-Infinity'), isNull);
      expect(parseFaDouble('NaN'), isNull);
    });
  });

  group('parseFaClock', () {
    test('reads «۱۲:۳۴» as hour 12, minute 34 in either digit set', () {
      expect(parseFaClock('۱۲:۳۴'), (12, 34));
      expect(parseFaClock('١٢:٣٤'), (12, 34));
      expect(parseFaClock('12:34'), (12, 34));
      expect(parseFaClock('9:05'), (9, 5));
      expect(parseFaClock(' ۰۹ : ۰۵ '), (9, 5));
      expect(parseFaClock('۲۳:۵۹'), (23, 59));
    });

    test('refuses an impossible or incomplete clock', () {
      expect(parseFaClock('۲۵:۰۰'), isNull);
      expect(parseFaClock('۱۲:۶۰'), isNull);
      expect(parseFaClock('۱۲'), isNull);
      expect(parseFaClock('۱۲:۳۴:۵۶'), isNull);
      expect(parseFaClock('الف:۳۴'), isNull);
      expect(parseFaClock(''), isNull);
    });
  });

  group('display', () {
    test('still prints Persian digits and the Persian separators', () {
      expect(toPersianDigits('1234'), '۱۲۳۴');
      expect(faNum(1234), '۱٬۲۳۴');
      expect(faPercent(75), '۷۵٪');
    });
  });
}
