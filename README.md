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

The code keeps the Python version's separation of Views, ViewModels,
Repositories and Services, adapted to Flutter's official app-architecture
guide (docs.flutter.dev/app-architecture), and is organized by feature rather
than by technical layer. No state-management package (Provider/Riverpod) is
used - ViewModels are plain `ChangeNotifier`s consumed via Flutter's built-in
`ListenableBuilder`, which is what Flutter's own architecture docs
demonstrate for apps of this scope.

```
lib/
├── main.dart                    Entry point: opens the DB, then runs the app
├── app/                         AppViewModel, DataActionsController
├── core/                        Config, formatting, layout, logging, painting,
│                                platform, text, version
├── shared/                      Data (schema/migrations, repositories), models,
│                                services, theme, utils, widgets
└── features/
    ├── home/                    Main shell, sidebar, tabs, dialogs
    ├── lessons/                 Lesson repository, editor and archive dialogs
    ├── review/                  Review queue, timer, overlay window, daily plan
    ├── history/                 Session history, search and paging
    ├── statistics/              Charts, analytics, insights, detail sheet
    ├── sync/                    Firebase sync, snapshots, sync centre dialog
    ├── reminders/               Daily reminder service and dialog
    ├── data_management/         CSV/Excel export, import, JSON backup
    ├── updates/                 In-app update check, download and dialog
    └── settings/                Theme, about, shortcuts and menu helpers
```

Database: SQLite via `sqflite_common_ffi` on Windows/Linux/macOS (the
`sqflite` plugin alone only covers iOS/Android), stored in
`getApplicationSupportDirectory()`. Schema version 11; migrations are additive
and idempotent, and a downgrade handler keeps an older build from failing to
open a newer file. See `CHANGELOG.md` for what each migration changed.

### Dates and time zones

Every timestamp is stored as UTC ISO-8601. Anything the user sees - the
activity heatmap, the trend chart, the "today / this week / this month" cards,
the peak-study-hour insight - is bucketed in **local** time, and the week
starts on Saturday to match the Iranian calendar. `lib/shared/utils/time_utils.dart`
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
`lib/core/config/sync_config.dart` - with **no default values**; a build that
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

## In-app updater

«بررسی به‌روزرسانی» in the three-dot menu opens a dialog that reads the
newest published release from the GitHub releases API
(`AppConfig.updateRepository`, overridable with
`--dart-define=UPDATE_REPOSITORY=owner/name`), compares its tag with the
installed version and offers the release page. The installed version carries
the pubspec build number (`AppConfig.installedVersion`, `1.5.40+60`), so a
rebuild from the same pubspec version is still seen as newer. On Windows the
dialog can also download `StudyReviewTracker-Windows-x64.zip` into the
Downloads folder, shows progress, verifies the declared size and the
SHA-256 digest GitHub publishes for the asset, and offers «نصب به‌روزرسانی».
The downloader checks free disk space before requesting bytes, resumes a
dropped stream with an HTTP `Range` request (restarting cleanly if the server
ignores it), drops any stale `.part` from an earlier run first, and maps
disk-full or permission write errors to clear Persian messages.
`ZipUpdateApplier` checks every entry first (no absolute paths, drive
letters, `..`, symlinks or duplicates; executable, DLLs, `data/app.so` and
`data/icudtl.dat` present; every executable and DLL carries a valid `MZ` and
`PE\0\0` header), extracts the bundle into a staging folder beside the
installation, swaps folders with the old copy kept as a backup, and rolls
back plus removes every staging/backup/helper file on failure. The running
app cannot replace its own locked files on Windows, so there the bundle is
staged and a PowerShell helper waits for the app to exit, checks the staged
files are complete, swaps the folders, starts the new build and deletes
itself. The helper keeps the old backup until the new executable starts and
restores it if the new build cannot start; staged files are also checked
against the archive size and SHA-256 before the swap. The helper script is saved as
UTF-8 with a BOM and all paths are single-quoted (apostrophes doubled), so
spaces, non-English letters, apostrophes and brackets in the install path
work; folder moves retry while Windows keeps an exe or DLL locked. A retry
after an interrupted apply replaces a missing or half-written install with
the newest complete backup (or the newest complete staging folder when no
backup is complete), removes stale staging folders, backups and helper
scripts, and maps disk-full or permission failures during extraction to
clear Persian messages while keeping the old app untouched and the next
retry unblocked. The same recovery runs automatically at startup (before the
window or database opens), so a crash or power loss mid-update is repaired on
the next start: a healthy folder is kept while stale staging, backups and
scripts are removed, and a missing or half-written folder is restored from the
newest complete backup (or complete staging when no backup survived).

Since 1.5.39 the published Windows ZIP uses a launcher layout: a small stable
launcher (`StudyReviewTracker.exe`, source `tool/windows_launcher.cs`) sits at
the installation root and the real Flutter bundle lives in the `app/` folder
beside it. Updates replace only the `app/` folder, so the installation root
and the launcher never disappear while folders are swapped. If a crash leaves
`app/` missing or incomplete, the next run of the launcher restores the
newest complete `.app.backup-*` (or `.app.staging-*` when no backup survived)
and starts the app; the app startup recovery then removes the remaining
leftovers. The ZIP root also carries small compatibility placeholder files
under the old names (`flutter_windows.dll`, `data/app.so`, `data/icudtl.dat`)
so updaters up to 1.5.38, which expect those names at the archive root, can
install the new release and start the launcher. The new updater extracts only
the `app/` subtree from such an archive; older flat bundles are still
accepted. The updater is the only code path
that contacts the network, only after the user opens the dialog. A 404 (private repository) or an
offline error reads as "بررسی به‌روزرسانی ممکن نشد" with a retry and the
releases page. Pinned by `test/app_updater_test.dart`,
`test/update_dialog_test.dart` and `test/update_applier_test.dart`. The
upgrade from an old flat 1.5.38 install is pinned by
`test/legacy_upgrade_1538_test.dart`: it downloads the real 1.5.38 release
and the real latest release, extracts the old flat layout, and on Windows
launches the real published 1.5.38 `StudyReviewTracker.exe` there and drives
its own update dialog (menu, update check, download and install) through
Windows UI Automation using the small compiled driver
`test/fixtures/old_updater_ui_driver.cs`. The old executable starts its
helper with a detached `powershell.exe` call; on the Windows test runner that
direct launch does not run the generated script, so the test puts a
transparent `powershell.exe` proxy (`test/fixtures/powershell_proxy.cs`) first
on the old app's PATH. It records the exact arguments the old executable
passes and runs them unchanged with real Windows PowerShell; the old updater
is not modified. The real helper then swaps folders and starts the new build. The test checks the root launcher and `app/` folder
match the latest release byte for byte, the old files and leftovers are
gone, the new app window opens, and the result is healthy for the current
startup recovery. Non-Windows systems cannot execute a Windows PE, so there
the test takes a documented fallback: it verifies both real published
bundles have the flat and launcher layouts the upgrade depends on.
The C# launcher tests compile and run the real `tool/windows_launcher.cs`
(`csc.exe` on Windows, a `dotnet` SDK on other machines when present) for
backup restore, staging promotion and the error branch: when no healthy copy
or complete backup exists, the launcher removes broken `app`, incomplete
backup/staging folders and stale apply scripts, writes the Persian error to
stderr as UTF-8 (and shows a `MessageBoxW` dialog on Windows unless
`SRT_LAUNCHER_NO_DIALOG=1` is set for tests), and exits non-zero. The real
download and helper apply ran on this machine, and the launcher was compiled
and run here through the dotnet fallback; a visible Windows message box and
the browser launch are not observed here.

### Publishing updates

GitHub serves the releases API and release assets of a private repository
only to an authenticated caller, and the app carries no token, so the update
check needs a public repository. Two ways to get one:

- **Release-only public repository (the source can stay private).** Create a
  public repository for releases (for example
  `Alireza-Honarvar/study-review-tracker-releases`) with at least one commit
  (a README is enough), then on the source repository add:
  - Actions variable `RELEASE_REPOSITORY` = `owner/name` of that public
    repository;
  - Actions secret `RELEASE_TOKEN` = a fine-grained token with
    `Contents: read and write` on that public repository.

  With both set, every build compiles with
  `--dart-define=UPDATE_REPOSITORY=<RELEASE_REPOSITORY>` and publishes
  `StudyReviewTracker-Windows-x64.zip` (and the Android APKs when requested)
  as a release tagged `v<version>-<sha>` in that public repository. The
  in-app updater then reads that public release.
- **Make the source repository public.** No variable or token is needed: the
  built-in default `0-sniper/study-review-tracker-desktop` is the repository
  the workflow already publishes to.

Without the variable the workflow behaves as before and publishes to its own
repository. Pinned by `test/update_publish_workflow_test.dart`.

## Future enhancements

No unblocked items remain in this list. Remaining research- or decision-gated
notes are listed in `AI.md`; schema/data-model work that needs a v11 migration
ruling stays on hold until the user decides.

### Recently completed (kept so the list above stays honest)

- **Feedback-aware smart ranking** - the smart "what to study next" ranking
  now reads the local recommendation log. Each recent dismissal of a lesson
  counts with a linear 30-day decay, sums per lesson, is clamped to 1, and
  subtracts at most 0.25 from that lesson's composite score: enough to
  reorder nearby lessons, too small to hide a lesson with a strong signal.
  The opt-out switch also stops the ranking from reading old rows, the
  four-signal explanations and confidence do not change, and an empty log
  gives the exact earlier order. Dismissing the current top pick updates the
  ranking at once. New log rows carry the `smart-recommender-v2` tag; the
  «ثبت پیشنهادها» dialog explains the effect. Pinned by
  `test/recommendation_feedback_ranking_test.dart`.

- **Local recommendation feedback log** - the statistics page's top smart
  suggestion («بعدی بخوان») now records a local shown → started → completed or
  shown → dismissed lifecycle in the existing v11 `recommendation_events`
  table. A shown exposure is logged once per lesson per local day when the
  pick renders, starting and saving a review session for that lesson moves it
  to started and completed, and the pick's new «رد کردن این پیشنهاد» action
  dismisses it for the rest of the local day (it also skips the daily-plan
  fallback). Rows carry only ids, rank, reason code, persona and an algorithm
  tag - no lesson name, note or explanation - stay on the device, are not part
  of the sync snapshot or JSON backup, and are pruned after 90 days.
  «ثبت پیشنهادها» in the three-dot menu is the opt-out switch (on by default)
  and shows acceptance as counts against shown exposures, with no causal
  claim. The feedback-aware ranking above reads the decayed dismissals. Pinned by
  `test/recommendation_events_test.dart` and
  `test/recommendation_log_widget_test.dart`.

- **Feature-first reorganization** - `lib/` is now split by feature instead of
  by technical layer: `lib/features/home`, `lessons`, `review`, `history`,
  `statistics`, `sync`, `reminders`, `data_management` and `settings`, with
  cross-feature code in `lib/core/` (config, formatting, layout, logging,
  painting, platform, text, version) and `lib/shared/` (data, models, services,
  theme, utils, widgets), app state in `lib/app/`, and `lib/main.dart` still as
  the bootstrap. All 110 files moved with their imports updated, the old
  layer-first folders removed, and test imports, tool scripts, source-reading
  tests and `entry_points_compile_test.dart` pointed at the new locations. No
  behavior, UI, theming, localization or Persian-digit rule changed.
  `test/feature_first_layout_test.dart` guards the layout and rejects the old
  layer folders.

- **System tray and menu bar** - a system tray icon starts with the main
  shell (not the review overlay) and stays reachable while the window is
  hidden. Left-clicking the icon shows the window; its context menu has
  «باز کردن پنجره»، «پنهان کردن پنجره» and «خروج از برنامه». Exit first shows
  the window so the active-review close guard is never hidden behind a hidden
  window, then passes through the same guard as the OS close button and
  restores the guard if closing fails. Tray install failures are logged and
  leave the main window working; the tray is removed when the shell unmounts.
  On macOS the native app menu bar (`PlatformMenuBar`, guarded to macOS)
  offers the same show/hide/exit entries under «پنجره». Flutter's
  `PlatformMenuBar` has no Windows or Linux renderer, so on Windows the tray
  context menu is the native entry point. Added `tray_manager` 0.5.2 (its
  0.8+ releases pull `nativeapi`, whose build hook fails on a Linux test
  host without GTK/X11 development headers) and an `.ico` tray icon asset
  for Windows. The native window/tray round trip is not verified locally
  (no Windows build toolchain and a headless Linux host); the tray contract,
  real method-channel adapter calls, shell lifecycle and menu callbacks are
  pinned by `test/tray_service_test.dart`, `test/tray_widget_test.dart` and
  `test/app_menu_test.dart`.

- **Daily reminder notifications** - the settings menu now has
  «یادآوری روزانه»: turn it on, enter a 24-hour time (Persian/Arabic-Indic
  digits accepted, validated with `parseFaClock`) and save. The preference is
  stored locally and the dialog stays open on invalid input or a scheduler
  error, showing the reason next to the field; success closes the dialog and
  confirms the time in a snackbar. Because Windows does not repeat
  `zonedSchedule` calls and has no `periodicallyShow`, the scheduler writes a
  rolling 30-day window of one-shot notifications with stable ids and
  refreshes that window at startup and on each save; disabling or changing
  the time cancels every old slot, and a failed schedule restores the
  previous one without changing the saved preference. A failing startup
  refresh is shown in a snackbar instead of being dropped. Added
  `flutter_local_notifications` and `timezone` as dependencies. The real
  Windows toast delivery is not verified locally (no Windows build
  toolchain); the scheduling rules, rollback and UI paths are pinned by
  `test/reminder_service_test.dart` and `test/reminder_widget_test.dart`
  with an injected scheduler.
- **JSON backup restore summary and validation** - restoring a saved JSON
  backup validates the file structure before writing (missing or non-list
  `lessons`/`reviews`, unknown/wrong versions and wrong field types now fail
  or skip with a clear Persian reason instead of being coerced), and lists
  every skipped row as a `BackupIssue` with its section, 1-based array row
  number and reason in both the confirm dialog and the result snackbar. The
  valid rows still restore, re-applying the same file is idempotent and
  reports the same skipped rows on an empty or already-filled database, and a
  v1 backup or unknown textual `source` keeps its unknown provenance. The
  separate local snapshot restore in the sync centre still decodes through
  `decodeSyncSnapshot`, and its error line is now visible in the local-only
  and prepare views. A widget test drives the real settings menu, file
  picker and confirm dialog on a mixed file and on a newer-version file. See
  `test/backup_restore_widget_test.dart`, `test/backup_service_test.dart` and
  `test/sync_center_dialog_local_test.dart`.
- **Screen-reader labels for picked dates and lesson rows** - Jalali calendar
  days now expose their full date as one labelled button with selected and
  disabled state, and a clickable lesson row on the statistics page is marked
  as a button beside its tap action. See `test/jalali_date_picker_test.dart`
  and `test/stats_dashboard_test.dart`.
- **Spreadsheet-safe CSV import** - the Study OS machine columns are trimmed
  and read through `parseFaInt` (Persian and Arabic-Indic digits), the queue
  flag ignores case, and the legacy minute column accepts the Persian decimal
  separator «٫» through the new `parseFaDouble` (which refuses `Infinity` and
  `NaN`). A recognized legacy sheet whose rows are all invalid reports the
  skipped-row count instead of the "not a Study OS backup" message. Old
  nine-column sheets now honor the import dialog's review-queue switch and
  skip impossible Jalali dates instead of rolling them over. See
  `test/csv_round_trip_test.dart` and `test/fa_format_input_test.dart`.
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
  rating, round, queue badge, session source, and the lesson's category,
  description and archived flag (`lesson_category`, `lesson_notes`,
  `lesson_archived`, `review_source`). A lesson with no sessions travels as a
  lesson-only row, and notes or lesson names that start with a formula
  character come back exactly as typed. Re-importing the same file changes
  nothing: existing lessons refresh category, description and archive state
  from non-empty cells (empty cells and old Study OS files leave them alone),
  and every invalid row is reported in `ImportResult.invalidRows` with a
  1-based row number and a Persian reason that the post-import summary shows,
  while valid rows still import. Older nine-column exports and untouched
  Study OS backups still import. An app CSV with an unrecognised
  `review_source` keeps the row with unknown provenance, as do the Study OS
  and legacy sheets that carry no session-type column. A widget test drives
  the real menu dialog and file picker on a mixed file and checks the shown
  summary plus the saved rows. See `test/csv_import_widget_test.dart`,
  `test/csv_round_trip_test.dart` and `test/import_service_test.dart`.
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
  newer version). See `lib/features/sync/services/sync_snapshot.dart`.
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
