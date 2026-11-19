/// App-wide constants. Kept dependency-free so it can be imported anywhere
/// without pulling in Flutter or database packages.
library;

class AppConfig {
  AppConfig._();

  static const String appName = 'ردیاب مرور مطالعه';
  // Display version shown in the UI. Keep in sync with pubspec.yaml
  // `version:` (the build number after `+` lives only in pubspec).
  static const String releaseVersion = '1.5.31';
  static const String creatorName = 'علیرضا هنرور';
  static const String creatorNameEnglish = 'Alireza Honarvar';
  static const String dbFileName = 'study_tracker.db';
  static const int dbVersion = 11;

  /// Manual review entries are restricted to a single calendar day for
  /// simplicity - see ManualReviewDialog.
  static const int minSessionSeconds = 5;
}
