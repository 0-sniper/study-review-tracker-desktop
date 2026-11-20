# Study Review Tracker (Flutter)

A Windows desktop app for tracking study review sessions: lessons, timed
review sessions, history, and statistics. This is a Flutter/Dart rewrite of
the original Python/PySide6 version, built after researching the current
(mid-2026) recommended Flutter desktop stack.

## Status

The Windows binary has not been produced in this environment (no Visual
Studio C++ toolchain, and no Flutter SDK at all in the environment the last
round of changes was made in), so neither `flutter analyze`/`flutter test`
nor `flutter build windows` have been verified locally since. Treat any
change that touched more than a few lines as unverified until you've run
`flutter analyze && flutter test` yourself; the CI workflow in
`.github/workflows/ci.yml` runs both on every push and pull request so this
should surface quickly either way.

## Prerequisites

1. **Flutter SDK** (3.50 or later; window_manager 0.7 and its nativeapi build
   hook need Dart 3.14) - https://docs.flutter.dev/get-started/install
2. **Visual Studio 2022** with the "Desktop development with C++" workload
   (required to build the Windows desktop target, separate from the Flutter
   SDK itself)
3. Run `flutter doctor` and confirm the Windows toolchain shows a checkmark
4. **Linux only** (for `flutter test`, which builds window_manager's native
   core through its build hook): the GTK 3, X11 and Xi development headers -
   `sudo apt-get install libgtk-3-dev libx11-dev libxi-dev`. CI installs them
   in `.github/workflows/ci.yml`; a Windows build needs nothing extra.

## Setup

```bash
flutter pub get
flutter config --enable-windows-desktop   # one-time, if not already enabled
flutter run -d windows
```

### Web visual preview (not a shipping target)

The shipping application remains the desktop app. A separate entry point exists
only so the real review page can be rendered in a browser for visual review:
it uses the same `ReviewTab`, `ActiveReviewViewModel`, theme, Persian locale and
font, but replaces the SQLite repository with an in-memory stub. It does not
open or write the desktop database and `lib/main.dart` is untouched.

```bash
flutter build web --release -t lib/main_web.dart
python3 -m http.server 8080 --directory build/web
# open http://localhost:8080
```

For a running timer without waiting, the harness starts a representative
six-minute session when you press «شروع مرور»; the data is disposable. Do not
rely on this target for persistence, sync, files or desktop window behaviour.

## Building a release .exe

```bash
flutter build windows
```

The output lands in `build/windows/x64/runner/Release/`. **Important:**
`sqflite_common_ffi` needs an actual `sqlite3.dll` next to the executable at
runtime. Debug builds usually resolve one automatically; release builds may
not. If the app fails to start with a database error after building, copy a
`sqlite3.dll` (e.g. from https://sqlite.org/download.html, the
"precompiled binaries for Windows" `.dll`) into that `Release` folder next
to `study_review_tracker.exe`.

## Architecture

Same layered structure as the Python version, adapted to Flutter's official
app-architecture guide (docs.flutter.dev/app-architecture): Views and
ViewModels in place of Views and ViewModels, Repositories in place of
Repositories, Services for cross-cutting logic. No state-management package
(Provider/Riverpod) is used - ViewModels are plain `ChangeNotifier`s
consumed via Flutter's built-in `ListenableBuilder`, which is what Flutter's
own architecture docs demonstrate for apps of this scope.

```
lib/
├── main.dart                    Entry point: opens the DB, then runs the app
├── config/                      Constants, Firebase config (--dart-define)
├── models/                      Lesson, ReviewSession, statistics DTOs
├── data/                        AppDatabase (schema/migrations), repositories
├── services/                    Statistics, analytics, import/export, sync
├── view_models/                 AppViewModel, ActiveReviewViewModel
├── screens/home_screen.dart     Orchestrates sidebar + tabs + dialogs
├── widgets/                     Sidebar, three tabs, dialogs, charts
├── windows/review_overlay.dart  Always-on-top desktop timer window
├── theme/app_theme.dart         Material 3 theme, teal seed color (#0E6E63)
└── utils/time_utils.dart        Duration, local-calendar, and date helpers
```

Database: SQLite via `sqflite_common_ffi` on Windows/Linux/macOS (the
`sqflite` plugin alone only covers iOS/Android), stored in
`getApplicationSupportDirectory()`. Schema version 7; migrations are additive
and idempotent, and a downgrade handler keeps an older build from failing to
open a newer file. See `CHANGELOG.md` for what each migration changed.

### Dates and time zones

Every timestamp is stored as UTC ISO-8601. Anything the user sees - the
activity heatmap, the trend chart, the "today / this week / this month" cards,
the peak-study-hour insight - is bucketed in **local** time, and the week
starts on Saturday to match the Iranian calendar. `lib/utils/time_utils.dart`
holds the calendar helpers (`localMidnight`, `addLocalDays`,
`startOfIranianWeek`); prefer them over `DateTime.add(Duration(days:))`, which
drifts across a DST transition.

Every date and number the user sees is Jalali (Iranian) and Persian-Indic,
not Gregorian/Western - `lib/core/formatting/jalali.dart` does the calendar
conversion and `lib/core/formatting/fa_format.dart` is the only place that
should turn a `DateTime`, a `Duration`, or a number into user-facing text.
Widget code should call `faDate`/`faDuration`/`faNum`/etc. from there rather
than formatting inline, the same way it should go through `time_utils.dart`
for calendar arithmetic rather than reaching for `DateTime.add` directly.

### Cloud sync

Sync is explicit and reviewable: `prepare()` snapshots the local database,
downloads the remote collections, and returns a preview of every change.
Nothing is applied until the user confirms, remote deletions and genuine
conflicts require an explicit opt-in, and local writes run inside a single
transaction. Snapshots are restorable from the sync dialog
(`FirestoreSyncService.restoreBackup`).

Firebase values come from `--dart-define` only - see
`lib/config/sync_config.dart` - with **no default values**; a build that
doesn't supply them runs local-only rather than silently joining whichever
project used to be hardcoded there. **The security model depends on
Firestore rules restricting `users/{uid}/**` to its owner**; those rules are
now versioned at `firestore.rules` in this repository (deploy with
`firebase deploy --only firestore:rules`, or paste into Firebase Console ->
Firestore Database -> Rules). Never put an account password in source:
`const` strings appear verbatim in the release binary.

`android/app/google-services.json` in this repository holds a real Firebase
project's client config (project `study-rec-2020`). It is excluded going
forward by `.gitignore`, but if it was ever committed before that rule was
added, treat the project's API key as exposed: check `git log --all --
android/app/google-services.json`, and if it shows up, rotate the key's
restrictions in the Google Cloud Console and confirm `firestore.rules` above
is actually deployed - the rules, not the key, are what protects the data.

## Window-close protection

Flutter's `PopScope` only intercepts *navigation* pops (the Android back
button, in-app back gestures); it does **not** intercept the OS window's X
button on desktop. `WindowService` therefore calls
`windowManager.setPreventClose(true)` and owns an `onWindowClose` listener.
When a review is running or paused, the close becomes a Persian confirmation:
«بازگشت به مرور» leaves the timer exactly where it was, while «بستن بدون
ثبت» discards the session and closes the app. Closing with no session keeps
the old immediate behaviour, and window geometry is still persisted on the
confirmed close.

`lib/core/platform/window_close_guard.dart` holds the policy as pure Dart
(immediate close, ask, decline, confirm, re-entrant requests) so it is tested
without a window plugin; the dialog is tested separately. A confirmed
«بستن بدون ثبت» stops the autosave, waits for the recovery draft to be
removed, and only then destroys the window - so the next launch cannot offer
to recover the session the user just discarded. A minimized window is
restored before the question is shown.

## Future enhancements

- **Reminders** - local notifications via `flutter_local_notifications` for
  daily review reminders.
- **System tray and menu bar** - no tray icon or native menu bar exists yet;
  `window_manager`'s tray APIs would cover the former, `PlatformMenuBar`
  the latter.
- **Feature-first reorganization** - `lib/` is still organized by technical
  layer (`widgets/`, `services/`, `view_models/`) rather than by feature.
  Not attempted in this rebuild.
- **Incremental sync** - `prepare()` reads both remote collections in full on
  every preview, so cost grows with history. A `where('updatedAt', '>', last)`
  cursor would bound it.
- **Field-level merge** - conflicts are resolved by replacing the whole record.
  Merging per field would avoid discarding an unrelated concurrent edit.
