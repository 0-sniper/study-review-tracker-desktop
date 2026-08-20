# Study Review Tracker (Flutter)

A Windows desktop app for tracking study review sessions: lessons, timed
review sessions, history, and statistics. This is a Flutter/Dart rewrite of
the original Python/PySide6 version, built after researching the current
(mid-2026) recommended Flutter desktop stack.

## A note on how this was built

Unlike the Python version, **this code has not been compiled or run.** The
sandbox this was written in has no Dart/Flutter SDK and no access to
`pub.dev` (the package registry), so `flutter pub get` and `flutter run`
were never possible here. Every package API used (sqflite_common_ffi setup,
the `excel` package's `CellValue` API, `file_selector`'s `getSaveLocation`,
Flutter's current theme class names) was verified against current official
docs and source rather than written from memory, and the code was checked
with custom static-analysis scripts (brace/import balance, null-safety
audit, cross-file signature consistency) - but none of that substitutes for
an actual compile. **Please run `flutter analyze` before `flutter run`** and
treat the first build as the real first test of this code.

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
├── config/app_config.dart       Constants
├── models/                      Lesson, ReviewSession, statistics DTOs
├── data/                        AppDatabase (schema/connection), repositories
├── services/                    StatisticsService, ExportService, Validators
├── view_models/                 AppViewModel, ActiveReviewViewModel
├── screens/home_screen.dart     Orchestrates sidebar + tabs + dialogs
├── widgets/                     Sidebar, three tabs, two dialogs
├── theme/app_theme.dart         Material 3 theme, indigo seed color
└── utils/time_utils.dart        Duration/date formatting
```

Database: SQLite via `sqflite_common_ffi` on Windows/Linux/macOS (the
`sqflite` plugin alone only covers iOS/Android), same two-table schema as
the Python version (`lessons`, `review_sessions`), stored in
`getApplicationSupportDirectory()`.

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

- **Charts** - `fl_chart` (pure Dart, no native deps) for the score-over-time
  and category-breakdown visuals in the Statistics tab.
- **Reminders** - local notifications via `flutter_local_notifications` for
  daily review reminders.
- **Window-close confirmation** - `window_manager` package to properly
  intercept the OS close button and warn about an in-progress review.
- **Cloud sync** - either point `sqflite` at a synced folder (Dropbox/OneDrive,
  with the caveat that SQLite doesn't handle concurrent multi-device writes
  well) or move to a small backend (Supabase/Firebase) for real sync.
- **Spaced-repetition scheduling** - use review history to suggest which
  lesson is "due" next, based on a simple spacing algorithm.
