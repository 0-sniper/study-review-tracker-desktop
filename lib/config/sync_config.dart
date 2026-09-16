/// Firebase project configuration for cloud sync, supplied at build time.
///
/// ```
/// flutter build windows \
///   --dart-define=FIREBASE_API_KEY=... \
///   --dart-define=FIREBASE_APP_ID=... \
///   --dart-define=FIREBASE_PROJECT_ID=... \
///   --dart-define=FIREBASE_MESSAGING_SENDER_ID=... \
///   --dart-define=FIREBASE_STORAGE_BUCKET=... \
///   --dart-define=FIREBASE_AUTH_DOMAIN=...
/// ```
///
/// There are deliberately **no default values**. A shared project's real keys
/// used to sit here as `defaultValue` strings, which meant any build that
/// forgot to configure Firebase silently joined that project - and the keys
/// shipped verbatim in every release binary's string table.
///
/// A Firebase Web API key is a client identifier rather than a secret, but it
/// only stays harmless while Firestore security rules restrict every document
/// to its owner. The rules this app assumes are in `firestore.rules` at the
/// repository root; deploy them before enabling sync for anyone.
///
/// Never put an account password in this file.
library;

class SyncConfig {
  SyncConfig._();

  static const String firebaseApiKey = String.fromEnvironment(
    'FIREBASE_API_KEY',
  );
  static const String firebaseAppId = String.fromEnvironment('FIREBASE_APP_ID');
  static const String firebaseProjectId = String.fromEnvironment(
    'FIREBASE_PROJECT_ID',
  );
  static const String firebaseMessagingSenderId = String.fromEnvironment(
    'FIREBASE_MESSAGING_SENDER_ID',
  );
  static const String firebaseStorageBucket = String.fromEnvironment(
    'FIREBASE_STORAGE_BUCKET',
  );
  static const String firebaseAuthDomain = String.fromEnvironment(
    'FIREBASE_AUTH_DOMAIN',
  );

  /// Whether this build was given a Firebase project at all. When false the app
  /// skips Firebase initialisation entirely and runs local-only, rather than
  /// failing somewhere deep inside the sync screen.
  static bool get isConfigured =>
      firebaseApiKey.isNotEmpty &&
      firebaseAppId.isNotEmpty &&
      firebaseProjectId.isNotEmpty;

  static const String notConfiguredMessage =
      'همگام‌سازی ابری برای این نسخه پیکربندی نشده است. داده‌های شما به‌صورت '
      'محلی ذخیره می‌شوند.';
}
