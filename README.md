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

## Window-close guard

Closing the main window during a running review asks first (commit
`0ea7fe2`). Flutter's `PopScope` only intercepts *navigation* pops, not the
OS window's X button, so the guard sits on the native close event:
`WindowService` calls `setPreventClose(true)` and `onWindowClose` asks
`confirmClose` - the shell's `_confirmCloseDuringReview` - which flushes the
session draft (`saveDraftNow()`) and, only while
`ActiveReviewViewModel.isRunning`, shows
`lib/core/platform/window_close_guard.dart` with the lesson name and the
time already recorded. Cancelling keeps the window open; confirming
releases prevent-close and closes once. A guard that throws, or no guard at
all, closes the window rather than trapping the user, and a close that
fails puts the guard back so the next X still asks.

Pinned by `test/main_window_close_test.dart` (guard answers and the close
path's window calls) and `test/close_during_review_test.dart` (the dialog's
copy, its cancel/confirm answers, and its layout at 760x520). What is
**not** verified: the native round trip itself needs a Windows build, which
this machine cannot produce - see the front matter.

## Future enhancements

- **Reminders** - local notifications via `flutter_local_notifications` for
  daily review reminders; the package is not a dependency yet.
- **System tray and menu bar** - no tray icon or native menu bar exists yet;
  `window_manager`'s tray APIs would cover the former, `PlatformMenuBar`
  the latter.
- **Feature-first reorganization** - `lib/` is still organized by technical
  layer (`widgets/`, `services/`, `view_models/`) rather than by feature.
  Not attempted in this rebuild.

### Recently completed (kept so the list above stays honest)

- **Persian-number input** - the session editor's duration boxes and the review
  interval steps read Persian (۰-۹) and Arabic-Indic (٠-٩) digits exactly like
  Latin ones through `parseFaInt`/`parseFaClock` in `fa_format`; a non-number
  is refused with the existing message instead of being read as zero. See
  `test/fa_number_input_test.dart`.
- **History sheet hierarchy** - the history page opens on the number of
  sessions in view (34 px, scoped by the active filter) with its name as the
  overline, the table header separates by a hairline instead of a wash, and a
  desktop row is clickable across its whole width with hover feedback. See
  `test/history_masthead_test.dart`.
- **CSV round trip** - the exported CSV keeps its nine human columns and now
  also carries the Study OS column names the importer reads, so an export can
  be restored on a fresh install with exact seconds, end time, queue flag,
  rating, round and queue badge. Older nine-column exports and untouched Study
  OS backups still import. See `test/csv_round_trip_test.dart`.
- **Lifetime streaks** - current/longest streak are counted from the whole
  session history, not the 90-day heatmap window, so runs longer than ninety
  days (and best runs older than the window) are reported correctly and the
  burnout estimate no longer compares two clipped numbers. See
  `test/streak_window_test.dart`.
- **Look-alike lesson titles** - `LessonRepository.create/update` refuse a
  title another live lesson already reads as (Arabic yeh/kaf, ZWNJ), using the
  history search's folding, so one subject cannot be stored twice with two
  spellings. See `test/lesson_name_lookalike_test.dart`.
- **Restore invalidates merge baselines** - `restoreBackup` clears every
  `sync_base:` row in the same transaction that replaces the data, so a restored
  snapshot cannot be pushed over the cloud as if it were a local edit; the next
  sync asks instead.
- **Stable history paging** - every `getPage` ordering ends in `r.session_id`,
  so pages read with `LIMIT/OFFSET` cannot repeat or drop a row when sessions
  tie on the sort column, and `getAll()` carries the same tiebreaker for
  repeatable exports.
- **Validated local snapshots** - every `sync_backups` payload now carries a
  format tag and a version, the untagged ones are upgraded in memory, and a
  restore that cannot be completed exactly is refused before anything is
  deleted (unknown or missing columns, duplicate ids, orphaned reviews, a
  newer version). See `lib/services/sync_snapshot.dart`.
- **Incremental sync** - the reviews read in `prepare()` is bounded by the last
  *applied* sync minus one day of overlap; lessons stay a full read, and a
  database with no applied sync, a watermark older than ninety days, or a
  backwards clock reads everything again. The Firebase query itself is still
  unverified end to end on this machine.
- **Field-level merge** - done in `173ab09`: `sync_field_merge.dart`
  attributes each changed field to the side that made it against the last
  successful sync, so unrelated concurrent edits both survive; a same-field
  clash still asks, and a remote deletion never merges silently.
- **Window-close guard** - done in `0ea7fe2` and hardened in this branch;
  see the section above.
