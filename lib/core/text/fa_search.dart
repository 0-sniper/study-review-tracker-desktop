/// Persian-aware normalization shared by the Dart side of the history search
/// and the SQL WHERE clause that runs the match.
///
/// Persian text as typed does not have one canonical byte form. The same word
/// arrives with an Arabic yeh (`ي`) or a Persian yeh (`ی`), an Arabic kaf
/// (`ك`) or a keheh (`ک`), hamza variants of alef, a half-space (ZWNJ), a
/// plain space, a hyphen, or nothing between its parts, and with Persian,
/// Arabic-Indic, or ASCII digits. A literal comparison treats each spelling
/// as a different word, so both the stored columns and the query are folded
/// through [faSearchFoldings]. [faSearchSql] is the SQL projection of that
/// same table, so the two sides cannot drift: the repository matches with
/// `instr(lower(<folded column>), lower(?))`, bound to [normalizeFaSearch]'s
/// output. `instr` keeps `%` and `_` literal, which `LIKE` did not.
library;

/// Ordered foldings applied to both sides of a search comparison.
///
/// No folding's output is another folding's input, so the order is a
/// convention rather than a dependency; it is fixed so [normalizeFaSearch]
/// and [faSearchSql] apply exactly the same sequence.
const List<(String, String)> faSearchFoldings = [
  // Arabic letter variants onto their Persian codepoints.
  ('ي', 'ی'),
  ('ى', 'ی'),
  ('ئ', 'ی'),
  ('ك', 'ک'),
  ('ة', 'ه'),
  // Heh with yeh above - the common ezafe spelling «خانۀ» → «خانه».
  ('ۀ', 'ه'),
  ('أ', 'ا'),
  ('إ', 'ا'),
  ('آ', 'ا'),
  ('ٱ', 'ا'),
  ('ؤ', 'و'),
  // Arabic combining marks: vowel diacritics that a typed query never
  // carries, plus the ezafe hamza and the maddah, which users omit when
  // typing («صفحهٔ» answers to «صفحه») and which also appear as decomposed
  // alef-madda sequences.
  ('\u064B', ''),
  ('\u064C', ''),
  ('\u064D', ''),
  ('\u064E', ''),
  ('\u064F', ''),
  ('\u0650', ''),
  ('\u0651', ''),
  ('\u0652', ''),
  ('\u0653', ''),
  ('\u0654', ''),
  ('\u0655', ''),
  // Arabic-Indic digits (U+0660-U+0669) and Persian digits (U+06F0-U+06F9)
  // onto ASCII, so «فصل ۵» answers to «فصل 5».
  ('٠', '0'),
  ('١', '1'),
  ('٢', '2'),
  ('٣', '3'),
  ('٤', '4'),
  ('٥', '5'),
  ('٦', '6'),
  ('٧', '7'),
  ('٨', '8'),
  ('٩', '9'),
  ('۰', '0'),
  ('۱', '1'),
  ('۲', '2'),
  ('۳', '3'),
  ('۴', '4'),
  ('۵', '5'),
  ('۶', '6'),
  ('۷', '7'),
  ('۸', '8'),
  ('۹', '9'),
  // Joiners and separators are removed entirely - half-space, space, dash
  // and elongation - which is what makes «می‌شود», «می شود» and «میشود»
  // one word again.
  ('\u200C', ''),
  ('\u200B', ''),
  (' ', ''),
  ('-', ''),
  ('–', ''),
  ('—', ''),
  ('ـ', ''),
];

/// Folds [input] into the single comparable form a search matches against.
///
/// A query that consists only of separators folds to the empty string; the
/// repository treats that as "no query" rather than as a filter.
String normalizeFaSearch(String input) {
  var folded = input;
  for (final (from, to) in faSearchFoldings) {
    folded = folded.replaceAll(from, to);
  }
  return folded;
}

/// [faSearchFoldings] expressed as nested `REPLACE()` calls over [column].
///
/// [column] is interpolated into SQL text, so it must be a column expression
/// written by the caller - never user input. The folding literals are quoted
/// by [_sqlLiteral], so they need no further escaping.
String faSearchSql(String column) {
  var expression = column;
  for (final (from, to) in faSearchFoldings) {
    expression =
        "REPLACE($expression, ${_sqlLiteral(from)}, ${_sqlLiteral(to)})";
  }
  return expression;
}

/// Single-quoted SQL string literal for a folding value. None of the current
/// foldings contain a quote, but doubling one costs nothing and keeps a
/// future table edit from becoming a SQL-injection hole.
String _sqlLiteral(String value) => "'${value.replaceAll("'", "''")}'";
