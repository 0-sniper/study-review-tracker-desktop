# Study Review Tracker (Flutter)

A Windows desktop app for tracking study review sessions: lessons, timed
review sessions, history, and statistics. This is a Flutter/Dart rewrite of
the original Python/PySide6 version, built after researching the current
(mid-2026) recommended Flutter desktop stack.

## Status

`flutter analyze` is clean and `flutter test` passes. The Windows binary has
not been produced in this environment (no Visual Studio C++ toolchain), so
`flutter build windows` is still unverified - the CI workflow in
`.github/workflows/build-windows.yml` covers it.

## Prerequisites

1. **Flutter SDK** (3.44 or later) - https://docs.flutter.dev/get-started/install
2. **Visual Studio 2022** with the "Desktop development with C++" workload
   (required to build the Windows desktop target, separate from the Flutter
   SDK itself)
3. Run `flutter doctor` and confirm the Windows toolchain shows a checkmark

## Setup

```bash
flutter pub get
flutter config --enable-windows-desktop   # one-time, if not already enabled
flutter run -d windows
```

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
├── theme/app_theme.dart         Material 3 theme, indigo seed color
└── utils/time_utils.dart        Duration, local-calendar, and date helpers
```

Database: SQLite via `sqflite_common_ffi` on Windows/Linux/macOS (the
`sqflite` plugin alone only covers iOS/Android), stored in
`getApplicationSupportDirectory()`. Schema version 4; migrations are additive
and idempotent, and a downgrade handler keeps an older build from failing to
open a newer file.

### Dates and time zones

Every timestamp is stored as UTC ISO-8601. Anything the user sees - the
activity heatmap, the trend chart, the "today / this week / this month" cards,
the peak-study-hour insight - is bucketed in **local** time, and the week
starts on Saturday to match the Iranian calendar. `lib/utils/time_utils.dart`
holds the calendar helpers (`localMidnight`, `addLocalDays`,
`startOfIranianWeek`); prefer them over `DateTime.add(Duration(days:))`, which
drifts across a DST transition.

### Cloud sync

Sync is explicit and reviewable: `prepare()` snapshots the local database,
downloads the remote collections, and returns a preview of every change.
Nothing is applied until the user confirms, remote deletions and genuine
conflicts require an explicit opt-in, and local writes run inside a single
transaction. Snapshots are restorable from the sync dialog
(`FirestoreSyncService.restoreBackup`).

Firebase values come from `--dart-define` with the current project as the
default - see `lib/config/sync_config.dart`. **The security model depends on
Firestore rules restricting `users/{uid}/**` to its owner**; those rules live
in the Firebase console, not in this repository. Never put an account password
in source: `const` strings appear verbatim in the release binary.

## Known limitation: window-close warning

The original spec's "warn before closing during an active review" was
implemented in the Python/WPF-style version via a window close-event
handler. Flutter's `PopScope` widget, which is the obvious-looking tool for
this, only intercepts *navigation* pops (the Android back button, in-app
back gestures) - it does **not** intercept the OS window's X button on
desktop. Doing this properly needs the `window_manager` package to
intercept the native close event. That package wasn't added here to keep
the dependency list minimal and because its API wasn't part of this
session's verified research - listed below as a future enhancement instead.

## Future enhancements

- **Reminders** - local notifications via `flutter_local_notifications` for
  daily review reminders.
- **Window-close confirmation** - `window_manager` package to properly
  intercept the OS close button and warn about an in-progress review.
- **Jalali dates** - the UI is Persian, but dates are still Gregorian ISO
  (`2026-08-29`) in the history table, heatmap tooltips, exports, and the
  date pickers. `shamsi_date` + `persian_datetime_picker` would finish the
  localization.
- **Incremental sync** - `prepare()` reads both remote collections in full on
  every preview, so cost grows with history. A `where('updatedAt', '>', last)`
  cursor would bound it.
- **Field-level merge** - conflicts are resolved by replacing the whole record.
  Merging per field would avoid discarding an unrelated concurrent edit.
