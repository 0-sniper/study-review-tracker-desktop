import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/core/text/fa_search.dart';

/// The history search compares normalized text on both sides, so
/// [normalizeFaSearch] must fold every real variant of the same Persian word
/// onto one string, and [faSearchSql] - its SQL projection, used inside the
/// repository's WHERE clause - must fold identically. If the two drift, the
/// count query and the page query stop agreeing and pagination reports a
/// different total than it shows.
void main() {
  sqfliteFfiInit();

  group('normalizeFaSearch', () {
    test('folds Arabic letter variants onto their Persian codepoints', () {
      // Explicit values, not just pair equality: a mapping that folded
      // everything to the empty string would satisfy equality alone.
      expect(normalizeFaSearch('شيمي'), 'شیمی');
      expect(normalizeFaSearch('سازمانيك'), 'سازمانیک');
      expect(normalizeFaSearch('أكسيداسيون'), 'اکسیداسیون');
      expect(normalizeFaSearch('آزمون'), 'ازمون');
      expect(normalizeFaSearch('صفحهٔ ۱۳۵'), 'صفحه135');
      expect(normalizeFaSearch('خانۀ'), 'خانه');

      expect(normalizeFaSearch('مصطفى'), normalizeFaSearch('مصطفی'));
      expect(normalizeFaSearch('مسئول'), normalizeFaSearch('مسيول'));
      expect(normalizeFaSearch('درجة'), normalizeFaSearch('درجه'));
      expect(normalizeFaSearch('إجبار'), normalizeFaSearch('اجبار'));
      expect(normalizeFaSearch('مؤمن'), normalizeFaSearch('مومن'));
    });

    test('folds Persian and Arabic-Indic digits onto ASCII', () {
      expect(normalizeFaSearch('فصل ۵'), 'فصل5');
      expect(normalizeFaSearch('صفحه ١٢٠'), 'صفحه120');
      expect(normalizeFaSearch('جلسهٔ ۷'), 'جلسه7');
    });

    test('removes half-spaces, spaces, dashes and elongation', () {
      // Guard: these three spellings really are three different byte strings,
      // so the equality below proves folding rather than identical input.
      expect({'زیست\u200Cشناسی', 'زیست شناسی', 'زیستشناسی'}, hasLength(3));
      expect(normalizeFaSearch('زیست\u200Cشناسی'), 'زیستشناسی');
      expect(normalizeFaSearch('زیست شناسی'), 'زیستشناسی');
      expect(normalizeFaSearch('زیستشناسی'), 'زیستشناسی');

      expect(normalizeFaSearch('شیمی — آلی'), 'شیمیالی');
      expect(normalizeFaSearch('شیمی-آلی'), 'شیمیالی');
      expect(normalizeFaSearch('می\u200Cشود'), 'میشود');
      expect(normalizeFaSearch('می شود'), 'میشود');
      expect(normalizeFaSearch('س\u0640لام'), 'سلام');
    });

    test('normalizes the spike example lesson name end to end', () {
      expect(
        normalizeFaSearch('شیمی سازمانیک - اکسایش'),
        'شیمیسازمانیکاکسایش',
      );
    });

    test('a query of only separators collapses to nothing', () {
      expect(normalizeFaSearch(''), '');
      expect(normalizeFaSearch('   '), '');
      expect(normalizeFaSearch('—'), '');
      expect(normalizeFaSearch(' -ـ '), '');
    });

    test('leaves already-canonical Persian unchanged', () {
      expect(normalizeFaSearch('ریاضی'), 'ریاضی');
      expect(normalizeFaSearch('فتوسنتز'), 'فتوسنتز');
    });
  });

  group('faSearchSql', () {
    test('the SQL projection folds exactly like the Dart one', () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      addTearDown(db.close);

      const samples = [
        'شيمي',
        'سازمانيك',
        'مصطفى',
        'مسئول',
        'درجة',
        'أكسيداسيون',
        'إجبار',
        'آزمون',
        'مؤمن',
        'فصل ۵',
        'صفحه ١٢٠',
        'صفحهٔ ۱۳۵',
        'خانۀ',
        'زیست\u200Cشناسی',
        'زیست شناسی',
        'شیمی — آلی',
        'می\u200Cشود',
        'س\u0640لام',
        'شیمی سازمانیک - اکسایش',
        'ریاضی',
      ];
      for (final sample in samples) {
        final rows = await db.rawQuery(
          'SELECT ${faSearchSql('?')} AS folded',
          [sample],
        );
        expect(
          rows.single['folded'],
          normalizeFaSearch(sample),
          reason: 'SQL and Dart folding diverged for «$sample»',
        );
      }
    });
  });
}
