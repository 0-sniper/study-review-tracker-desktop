/// App-wide constants. Kept dependency-free so it can be imported anywhere
/// without pulling in Flutter or database packages.
library;

class AppConfig {
  AppConfig._();

  static const String appName = 'ردیاب مرور مطالعه';
  // Display version shown in the UI. Keep in sync with pubspec.yaml
  // `version:`; [buildNumber] is the number after `+`. `test/version_test.dart`
  // fails when either drifts.
  static const String releaseVersion = '1.5.31';
  static const int buildNumber = 51;

  /// The installed version in the same shape as `pubspec.yaml` (`1.5.31+51`),
  /// so the updater can compare its own build number with a release tag such
  /// as `v1.5.32-52-abc1234`. Without the build number, a rebuild from the
  /// same pubspec version would never look newer.
  static const String installedVersion = '$releaseVersion+$buildNumber';

  /// GitHub repository whose releases are the update source. Override at
  /// build time with `--dart-define=UPDATE_REPOSITORY=owner/name`; the build
  /// workflow passes the Actions variable `RELEASE_REPOSITORY` when a public
  /// release-only repository is configured (a private repository cannot serve
  /// releases to the app, which carries no token). The default is the
  /// repository the build workflow publishes to.
  static const String updateRepository = String.fromEnvironment(
    'UPDATE_REPOSITORY',
    defaultValue: '0-sniper/study-review-tracker-desktop',
  );

  /// GitHub REST endpoint for the newest published release. The updater calls
  /// this only when the user opens the update dialog.
  static Uri get latestReleaseUri =>
      Uri.https('api.github.com', '/repos/$updateRepository/releases/latest');

  /// The releases page a user can open in a browser when the API is not
  /// reachable (for example a private repository without a token).
  static Uri get releasesPageUri =>
      Uri.https('github.com', '/$updateRepository/releases');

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
