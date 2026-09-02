/// App-wide constants. Kept dependency-free so it can be imported anywhere
/// without pulling in Flutter or database packages.
library;

class AppConfig {
  AppConfig._();

  static const String appName = 'ردیاب مرور مطالعه';
  static const String releaseVersion = '1.5.10';
  static const String creatorName = 'علیرضا هنرور';
  static const String creatorNameEnglish = 'Alireza Honarvar';
  static const String dbFileName = 'study_tracker.db';
  static const int dbVersion = 4;

  /// Manual review entries are restricted to a single calendar day for
  /// simplicity - see ManualReviewDialog.
  static const int minSessionSeconds = 5;
}
