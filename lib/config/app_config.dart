/// App-wide constants. Kept dependency-free so it can be imported anywhere
/// without pulling in Flutter or database packages.
library;

class AppConfig {
  AppConfig._();

  static const String appName = 'ردیاب مرور مطالعه';
  // Display version shown in the UI. Keep in sync with pubspec.yaml
  // `version:` (the build number after `+` lives only in pubspec).
  static const String releaseVersion = '1.5.31';

  /// The newest published release this build knows about, updated by hand when
  /// a release goes out. The about dialog compares [releaseVersion] against it,
  /// so nothing on the startup path or on that dialog's path touches the
  /// network; leaving it empty makes the dialog report "unknown" instead.
  static const String latestKnownRelease = 'v1.5.31-51-a4e7d7a';
  static const String creatorName = 'علیرضا هنرور';
  static const String creatorNameEnglish = 'Alireza Honarvar';
  static const String dbFileName = 'study_tracker.db';
  static const int dbVersion = 11;

  /// Manual review entries are restricted to a single calendar day for
  /// simplicity - see ManualReviewDialog.
  static const int minSessionSeconds = 5;
}
