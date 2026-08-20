/// Credentials for the single-user Firebase account shared with the "Study
/// OS" recorder (Rec.html) - both sign in as the same account so Firestore
/// security rules can require auth without needing per-device accounts.
///
/// This is fine to hardcode for a personal app you build and run yourself,
/// but don't commit real credentials to a public repo. If this project
/// ever ends up on GitHub, move these into a gitignored file or
/// --dart-define values instead.
library;

class SyncConfig {
  SyncConfig._();

  static const String email = 'YOUR_EMAIL_HERE';
  static const String password = 'YOUR_PASSWORD_HERE';

  static const String firebaseApiKey = 'AIzaSyC0mZVtsTlyT_g-5V6xllqSE8lbPnxXK_s';
  static const String firebaseAppId = '1:229325050360:web:1853c71897eb6b481d860d';
  static const String firebaseProjectId = 'study-rec-2020';
  static const String firebaseMessagingSenderId = '229325050360';
  static const String firebaseStorageBucket = 'study-rec-2020.firebasestorage.app';
  static const String firebaseAuthDomain = 'study-rec-2020.firebaseapp.com';
}
