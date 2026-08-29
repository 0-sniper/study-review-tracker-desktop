/// Firebase project configuration for cloud sync.
///
/// Values come from `--dart-define` when provided, so a build can inject its
/// own project without editing source:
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
/// The defaults below are the existing shared project, kept so an ordinary
/// `flutter run` still works. A Firebase Web API key is a client identifier
/// rather than a secret, but it only stays harmless while Firestore security
/// rules restrict every document to its owner:
///
/// ```
/// rules_version = '2';
/// service cloud.firestore {
///   match /databases/{database}/documents {
///     match /users/{userId}/{document=**} {
///       allow read, write: if request.auth != null && request.auth.uid == userId;
///     }
///   }
/// }
/// ```
///
/// Without those rules, this key plus self-service registration is enough for
/// anyone to read and write the project's data. The rules are not part of this
/// repository, so they cannot be reviewed here - verify them in the Firebase
/// console.
///
/// Never put an account password in this file: `const` strings land verbatim
/// in the release binary's string table.
library;

class SyncConfig {
  SyncConfig._();

  static const String firebaseApiKey = String.fromEnvironment(
    'FIREBASE_API_KEY',
    defaultValue: 'AIzaSyC0mZVtsTlyT_g-5V6xllqSE8lbPnxXK_s',
  );
  static const String firebaseAppId = String.fromEnvironment(
    'FIREBASE_APP_ID',
    defaultValue: '1:229325050360:web:1853c71897eb6b481d860d',
  );
  static const String firebaseProjectId = String.fromEnvironment(
    'FIREBASE_PROJECT_ID',
    defaultValue: 'study-rec-2020',
  );
  static const String firebaseMessagingSenderId = String.fromEnvironment(
    'FIREBASE_MESSAGING_SENDER_ID',
    defaultValue: '229325050360',
  );
  static const String firebaseStorageBucket = String.fromEnvironment(
    'FIREBASE_STORAGE_BUCKET',
    defaultValue: 'study-rec-2020.firebasestorage.app',
  );
  static const String firebaseAuthDomain = String.fromEnvironment(
    'FIREBASE_AUTH_DOMAIN',
    defaultValue: 'study-rec-2020.firebaseapp.com',
  );
}
