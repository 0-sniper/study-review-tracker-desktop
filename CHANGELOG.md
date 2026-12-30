# Changelog

Format loosely follows [Keep a Changelog](https://keepachangelog.com/). Dates
are when a change was made in this repository, not necessarily when it
shipped in a release build.

## [1.5.40+60] - 2026-12-29

### Added

- **Real old-install upgrade test** - `test/legacy_upgrade_1538_test.dart`
  starts from a flat 1.5.38 layout (real old release: exe, DLLs and `data/`
  at the root), launches the real published 1.5.38 `StudyReviewTracker.exe`
  on Windows and drives its own update dialog (menu, update check, download
  and install) with a compiled UI Automation driver
  (`test/fixtures/old_updater_ui_driver.cs`). Because the old executable's
  detached `powershell.exe` launch does not run the generated script on the
  Windows test runner, a transparent `powershell.exe` proxy
  (`test/fixtures/powershell_proxy.cs`) records the exact arguments the old
  executable passes and runs them unchanged with real Windows PowerShell; the
  old updater is not modified. The test then proves the install has the root
  `StudyReviewTracker.exe` launcher, the `app/` folder byte-identical to the
  latest release, the old files removed, no staging/backup/script leftovers,
  the new app window started, and a healthy result for the current startup
  recovery. Non-Windows systems take a documented fallback that checks both
  real published bundles because they cannot execute a Windows PE.
- **Launcher error-branch test** - the C# launcher tests now compile and run
  the real launcher on non-Windows machines through a `dotnet` SDK fallback
  (in addition to `csc.exe` on Windows) and cover the no-healthy-copy case:
  the launcher shows a clear Persian error, exits non-zero, removes a broken
  `app/`, incomplete `.app.backup-*`/`.app.staging-*` folders and stale
  apply scripts, and keeps complete copies and unrelated files intact.

### Fixed

- **Launcher error path and cleanup** - `tool/windows_launcher.cs` prints the
  Persian error to stderr as UTF-8 (so the windowed exe does not turn it
  into question marks) and shows a native `MessageBoxW` dialog on Windows
  (skipped when `SRT_LAUNCHER_NO_DIALOG=1` for automated tests) before
  exiting 1, instead of silently failing. It checks the real nested paths
  (`data/app.so`, `data/icudtl.dat`) so the same source builds and runs in
  the cross-platform launcher tests.

## [1.5.39+59] - 2026-12-29

### Fixed

- **Stable launcher closes the unlaunchable-app gap during updates** - the
  Windows ZIP now has a small launcher (`StudyReviewTracker.exe`, built from
  `tool/windows_launcher.cs`) at the installation root and the real Flutter
  bundle in the `app/` folder. Updates swap only `app/`, so the installation
  root and launcher never disappear at any point of the update cycle. If a
  crash leaves `app/` missing or incomplete, the next run of the launcher
  restores the newest complete `.app.backup-*` (or `.app.staging-*` when no
  backup survived) and starts the app; the existing startup recovery then
  removes the remaining staging, backup and script files.
- **Updater accepts both archive layouts** - the new release archive keeps the
  launcher at its root plus small compatibility placeholders at the old names
  (`flutter_windows.dll`, `data/app.so`, `data/icudtl.dat`) so updaters through
  1.5.38 can still validate, extract and start the new release. The new
  updater extracts only the `app/` subtree from that archive, validates its
  required files and PE headers, and still accepts legacy flat bundles.
- **Tests for the launcher layout** - unit tests cover extracting only the app
  subtree, rejecting an incomplete launcher archive, deferred apply targeting
  `app/`, and startup recovery beside an intact launcher. Real PowerShell
  tests swap the `app/` folder while checking the launcher stays
  byte-identical and reproduce a crash between the two folder moves; Windows
  tests compile and run the real C# launcher and verify backup restoration,
  staging promotion and that the restored app starts.

## [1.5.38+58] - 2026-12-29

### Fixed

- **Automatic recovery of a half-finished update at startup** - the app now
  repairs the installation folder before any window or database opens. A
  healthy installation is kept and stale staging folders, backups and helper
  scripts are removed; a missing or half-written installation is restored
  from the newest complete backup (or the newest complete staging folder when
  no backup survived), and only then are the remaining leftovers removed.
  Startup never fails because of a recovery error: the problem is logged and
  the app keeps opening.
- **Interrupted apply tests with real PowerShell** - startup recovery is
  covered for a healthy install, a crash before the swap, a crash between the
  two folder moves, a half-written install, a completed new install with a
  leftover backup, a missing backup, and an incomplete staging folder. The
  PowerShell helper tests also stop the real helper script before the swap
  and use real PowerShell folder moves to reproduce a crash between the swap
  moves, then verify that startup recovery restores a complete, repeatable
  result and removes every leftover.

## [1.5.37+57] - 2026-12-27

### Fixed

- **Staged files are verified against the archive before the swap** - after
  extraction each staged file is checked for its exact size and SHA-256
  against the archive entry, so a short or corrupted write can never become
  the running app. A mismatch removes the staging folder, leaves the old
  installation untouched and can be retried.
- **The Windows helper never drops the old copy before the new build starts** -
  the generated PowerShell script now checks that the staging folder has every
  required non-empty file before touching the installation, keeps the backup
  until `StudyReviewTracker.exe` actually starts, and if the new build cannot
  start it removes the broken folder, moves the backup back and exits non-zero.
  An incomplete staging folder fails before any folder move. In both failure
  cases the staging folder and the script are cleaned up and no partial
  install remains.
- **Automated PowerShell helper proof** - `test/windows_helper_apply_test.dart`
  runs the real generated helper script end to end: it waits for a process,
  swaps a complete staged bundle, starts the new build and checks that the
  old files were replaced and staging, backup and script are gone; it also
  checks an incomplete staging folder and a new build that cannot start
  (rollback), and on Windows a file locked by another process while the folder
  moves are retried.

## [1.5.36+56] - 2026-12-26

### Fixed

- **Download preflight and truthful write errors** - before any byte is
  requested the downloader checks that the disk has room for the remaining
  bytes (Windows `GetDiskFreeSpaceExW`, POSIX `df`, injectable in tests; an
  unknown value does not block). Disk-full and permission failures while
  creating the folder, opening or flushing the `.part` file now map from the
  OS error code (ENOSPC/ERROR_DISK_FULL/ERROR_HANDLE_DISK_FULL,
  EACCES/EPERM/EROFS/ERROR_ACCESS_DENIED) to specific Persian sentences
  instead of the internet-error message, and folder-creation errors are
  wrapped too. The `.part` file is written through an awaited
  `RandomAccessFile` instead of an `IOSink`, because a lazy sink reported a
  real read-only-folder error as an unhandled asynchronous error while the
  network stream was still awaited (found by the live probe). Failures leave
  no `.part` or target file behind.
- **Dropped connections resume instead of starting over** - when the stream
  ends early or fails mid-transfer, the next request sends
  `Range: bytes=<written>-` and appends to the same `.part` after checking
  the `206` `Content-Range`; a server that ignores `Range` (200) makes it
  restart the part from zero cleanly. A `.part` left by an earlier run is
  never trusted (it may belong to another release with the same name) and is
  deleted before the first request. Size and SHA-256 are verified over the
  finished file; a mismatch after a resume triggers one fresh attempt. Cancel
  and final failure still remove the partial file; the download folder and
  account name may contain spaces, Persian letters, apostrophes and brackets.

## [1.5.35+55] - 2026-12-26

### Fixed

- **Recovery after an interrupted update apply** - when a helper or the app
  is killed between the folder moves, the next attempt now checks whether the
  installation folder is a complete runnable app (all required bundle files,
  non-empty, valid PE headers for the executable and DLLs). A missing or
  half-written folder is replaced by the newest complete backup, or by the
  newest complete staging folder when no backup is complete, before the other
  staging folders, backups and helper scripts are removed. A broken archive
  then leaves that complete copy in place instead of a half-installed app,
  and the next attempt is not blocked. Tests cover a half-written install,
  a complete staging with no backup, and an interrupted helper with a broken
  archive.
- **Clear Persian errors for environment failures** - a disk-full or
  permission write during extraction is now mapped from the OS error code
  (ENOSPC/ERROR_DISK_FULL/ERROR_HANDLE_DISK_FULL, EACCES/EPERM/EROFS/
  ERROR_ACCESS_DENIED) to a specific Persian sentence; an unreadable archive
  gets its own message instead of "not valid". The old app stays untouched,
  no staging folder stays behind, and a retry after fixing the problem works
  (tested with injected OS errors, a real read-only folder and a real
  unreadable archive on POSIX, truncated/tampered archives). Duplicate entry
  names are now checked against the ZIP central directory before decoding,
  because the archive decoder replaces a same-name entry with the last one
  and would otherwise silently accept an archive with a hidden duplicate.
- **Truthful failure copy and version metadata** - `UpdateApplyException`
  carries `oldCopyIntact`; when the swap cannot roll back, the dialog no
  longer claims the old copy is untouched and instead tells the user to retry
  to restore it. `test/version_test.dart` now also pins that
  `latestKnownRelease` matches the installed version/build and reads as up to
  date while 1.5.31+51 reads as outdated.

## [1.5.34+54] - 2026-12-26

### Fixed

- **Update apply on hard Windows conditions** - `ZipUpdateApplier` now
  handles three real-world cases. (1) Paths with spaces, non-English letters,
  apostrophes or brackets: the PowerShell helper is written as UTF-8 with a
  BOM (Windows PowerShell 5.1 otherwise reads it in the ANSI code page and
  corrupts non-English paths), every path is single-quoted with doubled
  apostrophes, and folder moves use `[System.IO.Directory]::Move` instead of
  `Move-Item`/`Rename-Item` with `Split-Path`, and the new build starts via
  `ProcessStartInfo` instead of `Start-Process`/`Join-Path`, which treated
  brackets such as `[1405]` in the path as a wildcard and refused to launch
  it. Validated with the real PowerShell parser and a real `pwsh` run on a
  path with spaces, Persian letters, an apostrophe and brackets. (2) Retry after an interrupted or failed apply: before staging,
  leftovers for the installation (`.‹name›.staging-*`, `.‹name›.backup-*`,
  `.‹name›.apply-*.ps1`) are handled; when the installation folder is gone
  and a backup survived, the newest backup is restored first, then the
  stale folders and script are removed. (3) Locked executable/DLLs: folder
  moves retry (`swapAttempts`, `swapRetryDelay`) in the applier, and the
  helper script retries each move up to 40 times with a 500 ms pause after
  `Wait-Process` for the old app. The downloaded-bundle copy no longer tells
  the user to replace the ZIP by hand. Pinned by
  `test/update_applier_test.dart` and `test/update_dialog_test.dart`.

## [1.5.33+53] - 2026-12-22

### Added

- **In-app update application** - the updater no longer stops at saving the
  ZIP. `ZipUpdateApplier` checks the bundle before touching the installation
  (no absolute paths, drive letters, `..`, symlinks or duplicates; the
  executable, DLLs, `data/app.so` and `data/icudtl.dat` must be present and
  every executable/DLL must pass an `MZ`/`PE\0\0` header check), extracts it
  into a staging folder beside the installation, then swaps the folders while
  keeping the old installation as a backup; any failure rolls back to the old
  installation and removes staging, backup and helper script. The update
  dialog offers «نصب به‌روزرسانی» after a verified download and shows applied,
  deferred-restart and apply-failed states; after a failure the previous copy
  stays untouched. On Windows, where the running app locks its own files, the
  bundle is staged and a PowerShell helper waits for the app to exit, swaps
  the folders, restarts the new build and deletes itself; the app closes after
  the handoff. `archive` (already in the lock through `excel`) is now a direct
  dependency. Pinned by `test/update_applier_test.dart`,
  `test/app_updater_test.dart` and `test/update_dialog_test.dart`.

## [1.5.32+52] - 2026-12-22

### Added

- **In-app updater** - «بررسی به‌روزرسانی» in the three-dot menu opens a
  dialog that checks the newest GitHub release and compares it with the
  installed build. `AppConfig` now carries the pubspec build number
  (`buildNumber = 52`, `installedVersion = 1.5.32+52`), so a release tag such
  as `v1.5.32-52-abc1234` is correctly seen as newer even when the pubspec
  version did not change; `test/version_test.dart` fails if either number
  drifts from `pubspec.yaml`. The dialog has checking, unavailable (with
  retry and «صفحهٔ انتشار»), up-to-date, update-available (release notes and
  size), downloading (progress and cancel), downloaded (saved path and
  «باز کردن پوشه») and download-failed states. On Windows it downloads
  `StudyReviewTracker-Windows-x64.zip` into the Downloads folder, verifies the
  declared size and the SHA-256 digest when GitHub publishes one, and removes
  any partial file on failure or cancel; it does not replace running files,
  and the copy tells the user to close the app and replace the bundle. Every
  URL is restricted to GitHub hosts over HTTPS, asset names are reduced to a
  safe base name, and the check is the only network call, made only after the
  user opens the dialog. The source repository defaults to
  `0-sniper/study-review-tracker-desktop` and can be changed with
  `--dart-define=UPDATE_REPOSITORY=owner/name`. Wired through the new
  `lib/features/updates/` feature (`AppRelease`, `UpdateService`,
  `GitHubReleaseFeed`, `HttpReleaseDownloader`, `AppUpdater`,
  `UpdateDialog`), `lib/core/platform/external_opener.dart` and `HomeScreen`;
  `crypto` is now a direct dependency (pure Dart, already resolved).
  Pinned by `test/app_updater_test.dart` (local HTTP server, digest/size
  checks, cancel, unsafe URLs and names, opener arguments) and
  `test/update_dialog_test.dart` (all dialog states and the menu path). Real
  GitHub download and browser launch were not verified in this headless
  environment.

- **Feedback-aware smart ranking** - the smart "what to study next" ranking
  now reads the local recommendation log: recent dismissals demote their
  lesson in the composite score. Each dismissal counts 1 on its day and
  falls linearly to 0 over 30 days, sums per lesson, is clamped to 1, and
  subtracts at most 0.25 from the score - enough to reorder nearby lessons,
  never enough to hide one with a strong signal. Turning logging off stops
  the ranking from reading old rows as well; turning it on restores the
  penalties. The four-signal reasons and confidence stay unchanged, and an
  empty log gives the exact earlier ranking. New rows carry the
  `smart-recommender-v2` algorithm tag. Wired through
  `RecommendationEventService.dismissalPenalties`,
  `SmartRecommender.recommend(feedbackPenalties:)`,
  `AnalyticsService.calculateInsights(feedbackPenalties:)` and
  `AppViewModel` (loaded before the insights pass, refreshed on dismiss and
  on the opt-out switch); the log dialog copy now says so. Pinned by
  `test/recommendation_feedback_ranking_test.dart`.

- **Local recommendation feedback log** - the next open item in
  `IMPROVEMENT_BACKLOG.md` (P4) is implemented on the existing v11
  `recommendation_events` table, with no schema change. The statistics page's
  top smart suggestion now reports a `shown` exposure once per lesson per
  local day; starting a review session for that lesson records `started` and
  saving it records `completed`, while a new «رد کردن این پیشنهاد» action on
  the pick records `dismissed` and hides that lesson for the rest of the local
  day, including as the daily-plan fallback. The service serializes writes and
  checks the day's rows first, so outcomes happen once and only in order
  (`shown` before `started` or `dismissed`, `completed` only after `started`).
  Rows hold ids, rank, a reason code, the persona name and an algorithm tag -
  no lesson name, note or Persian explanation - never join the sync snapshot
  or JSON backup, and are pruned after 90 days. «ثبت پیشنهادها» in the
  three-dot menu is the opt-out switch (on by default) and shows acceptance
  as counts and rates against the shown denominator, with no causal claim;
  the ranking did not read the log in this item; the follow-up
  feedback-aware ranking above does. Wired through `AppViewModel`,
  `ActiveReviewViewModel`, `StatisticsTab`, `HomeScreen` and
  `RecommendationLogDialog`; pinned by
  `test/recommendation_events_test.dart` and
  `test/recommendation_log_widget_test.dart`.

- **System tray and macOS menu bar** - the next open item in README's Future
  enhancements list is implemented. The main shell mounts a tray icon
  (`TrayService` + `TrayManagerTrayAdapter`, wired from `main.dart` through
  `StudyReviewTrackerApp` to `HomeScreen`) whose context menu has «باز کردن
  پنجره»، «پنهان کردن پنجره» and «خروج از برنامه»; a left click on the icon
  shows the window and a right click opens the menu on Windows/macOS. Exit
  from the tray first shows the hidden window, then goes through the same
  active-review close guard as the OS close button, and restores the guard if
  closing fails. Install failures are logged without stopping the app, and
  the tray is removed when the shell unmounts. On macOS a `PlatformMenuBar`
  renders the same actions under «پنجره»; Flutter has no Windows/Linux
  platform menu bar, so the tray menu is the native entry point there.
  `tray_manager` 0.5.2 is used instead of 0.8+: the newer releases pull
  `nativeapi`, whose build hook needs GTK 3/X11 development headers and
  broke the Linux test run locally; 0.5.2 is the method-channel release and
  supports the pinned Flutter/Dart range. An `.ico` copy of the app icon is
  bundled for the Windows tray. Real native tray/menu behavior is not
  verified locally (no Windows build toolchain, headless Linux); the tray
  contract, real adapter method-channel calls, shell lifecycle and menu
  callbacks are covered by `test/tray_service_test.dart`,
  `test/tray_widget_test.dart` and `test/app_menu_test.dart`.

- **Daily reminder notifications from the settings menu** - the next open item
  in README's Future enhancements list is implemented. «یادآوری روزانه» in
  the three-dot menu opens a dialog with an on/off switch and a 24-hour time
  field that reads Persian and Arabic-Indic digits through `parseFaClock`.
  Invalid times and scheduler failures stay visible inside the dialog with
  the input intact; a successful save closes it and confirms the time in a
  snackbar. Settings persist in `SharedPreferences`, corrupt or out-of-range
  stored values fall back to 20:00 off, and validation rejects hours outside
  0–23 and minutes outside 0–59 before touching the scheduler or preferences.
  Windows does not repeat `zonedSchedule` calls and has no
  `periodicallyShow`, so `ReminderService` schedules a rolling 30-day window
  of one-shot notifications with stable ids and refreshes it at startup and
  on each save; changing the time or disabling cancels every old slot. A
  failed schedule restores the previous schedule and keeps the stored
  setting; a failed cancel keeps the reminder enabled; a failed startup
  refresh is shown in a snackbar. `flutter_local_notifications` and
  `timezone` are now dependencies, with initialization using the Windows
  `groupName` contract for unpackaged builds. Real Windows toast delivery is
  not verified locally because this machine has no Windows build toolchain;
  scheduling, rollback and the real menu/dialog path are pinned with an
  injected scheduler by `test/reminder_service_test.dart` and
  `test/reminder_widget_test.dart`, and both new entry points compile in
  `test/entry_points_compile_test.dart`.

### Changed

- **Build workflow can publish releases to a public repository** - the
  in-app updater could not work while the source repository was private:
  GitHub refuses the releases API and release assets of a private repository
  to an anonymous caller, and the app ships no token. The Windows and optional
  Android jobs now honor two repository settings: Actions variable
  `RELEASE_REPOSITORY` (`owner/name` of a public release-only repository) and
  secret `RELEASE_TOKEN` (fine-grained token with Contents: read and write on
  that repository). When the variable is set, the build compiles with
  `--dart-define=UPDATE_REPOSITORY=<RELEASE_REPOSITORY>` so the updater reads
  that repository, and the archive is published there with `gh release`
  (re-runs upload with `--clobber`); when it is unset, the workflow keeps the
  previous same-repository release path. README documents both setups, and
  `test/update_publish_workflow_test.dart` pins the workflow contract.
  Creating the public repository and storing the two settings are user-only
  steps; no GitHub credentials exist in this environment, so the real
  download was still not verified here.

- **Feature-first `lib/` reorganization** - the next open item in README's
  Future enhancements list is implemented. The old layer-first folders
  (`screens`, `widgets`, `services`, `models`, `data`, `controllers`,
  `view_models`, `windows`, `theme`, `config`, `utils`) are gone; all 110
  Dart files moved into `lib/features/` by domain (`home`, `lessons`, `review`,
  `history`, `statistics`, `sync`, `reminders`, `data_management`, `settings`),
  with shared application code under `lib/shared/` (data, models, services,
  theme, utils, widgets), foundations under `lib/core/` (config, formatting,
  layout, logging, painting, platform, text, version), central app state under
  `lib/app/`, and `lib/main.dart` kept as the bootstrap. Relative imports,
  every test and tool import, source-reading test paths and
  `test/entry_points_compile_test.dart` now point at the new locations. A new
  `test/feature_first_layout_test.dart` guards the structure and rejects the
  old layer folders. No feature, behavior, UI, theme, localization or
  Persian-digit rule changed. `pubspec.lock` and plugin-generated registrant
  files were restored after verification.

- **The history sheet now opens on its own number** - history was the last
  screen still written as a toolbar: the page's name at title size with the
  session count at caption size beside it, a grey-washed table header, and rows
  that answered nothing but their 20 px checkbox. It opens like the other
  sheets now: «تاریخچهٔ مرور» is the quiet overline, the number of sessions in
  view is the 34 px headline (and follows the active filter), a hairline
  closes the masthead, and the table header separates by the same hairline
  instead of a tint. On desktop the whole row is the selection target - hover
  tint, click cursor, and a click toggles it - so marking a run of sessions no
  longer means hitting a small box. The page's margins line up with the
  statistics sheet (24 px). Pinned by `test/history_masthead_test.dart`; the
  refreshed renders are `test/goldens/history_review_badge_*`.

- **The queue tabs and the daily goal joined the study screen's visual system**
  - the tab counts were 22 px, larger than the panel's own title, and selection
  was a 3 px rule under a label painted in the bucket colour, so an unselected
  overdue tab looked like an error. Counts are 14 px tabular now, labels keep
  ink when selected and recede otherwise, the indicator is 2 px, and each tab
  has a hover tint at the design system's radius. The goal is a bordered card
  (the rule above it was a second separator), its bar is 8 px, and it prints
  floored minutes - «۴۵ از ۶۰ دقیقه» - instead of a raw duration, which made a
  brand-new goal read «۰ث از ۳۰ دقیقه». The study ring's arc had only ever been
  seen at zero: it now switches to a butt cap at 100 % so the two round ends
  cannot pile up into a dark spot, and compact mode was tightened (156 px ring,
  12 px gaps) so a 640 px-high window no longer clips the goal card. Renders
  with a 75 % and a 100 % goal are in `previews/`.

- **The study screen now reads as an instrument instead of a form** - the
  lesson title was one more 20 px line above a hollow 208 px ring, so the screen
  had no focal point and the queue panel floated beside a column that never said
  what it was for. The header is a masthead now («درس جاری» overline, 24 px
  lesson name, an accent-haloed initial); the ring carries the daily goal as a
  warm track in the lesson's accent, with the clock on a paper disc inside and
  the caption «زمان این جلسه», so the circle's empty space states progress
  instead of framing a number; the start button grew to 54 px at the design
  system's radius; and every queue row gained a 3 px state rail (overdue /
  today / upcoming) and a hover tint. Scheduling, data and every existing string
  are untouched; the before/after frames at 1366x720 and 1400x1600 are in
  `previews/`.

- **The review plan no longer replays each lesson once per review** - building
  the schedule asked the adaptive model for an interval at every session with a
  fresh prefix of the history, and every call replayed the lesson's entire rated
  chain: 1,667 flagged sessions cost 516 ms on every refresh (and after every
  interval change). One pass over the lesson now emits the same intervals, and
  the equivalence is pinned index by index against the old per-prefix call for
  the FSRS path, the legacy path and a per-lesson fitted model
  (`test/adaptive_memory_batch_test.dart`). Measured: 516 ms -> 11 ms at 5,000
  sessions; a full refresh 1,055 ms -> 570 ms with the same 1,667-item plan.
  No formula, parameter, or ordering rule changed.

### Fixed

- **A backward wall-clock jump no longer loses a running review session** -
  `ActiveReviewViewModel` measures study time from the wall clock, so an NTP
  correction that moved the clock back could corrupt it. A negative segment
  was subtracted from the time already accumulated in earlier segments, and
  `stop()` then sent the earlier `now` as the session end, which the
  repository refuses (`زمان پایان باید بعد از زمان شروع باشد`) until the clock
  caught up - so the measured studying could not be saved at all. A negative
  segment now counts as zero in `pause()` and `stop()`, and when `now` is at
  or before the session start, `stop()` keeps the measured active time and
  derives an end from it (`start + active`), the same fallback the CSV
  importer uses. Pinned by `test/active_review_view_model_test.dart` with the
  fake clock (one test for the segment, one for saving behind the start).

- **Out-of-range rating, round and badge read as unknown on restore and sync**
  - the CSV importer already clears an invalid `quality`, `reviewRound` or
  `queueReviewNo` to null with `isValidQuality`/`isValidReviewRound`, but the
  JSON backup restore and the Firestore receive path stored whatever number
  the file or the other device carried. A rating outside 0–3, a round of 0 or
  a badge below 1 could then enter the FSRS replay and the history badge as a
  real link. Both paths now normalize those three optional controls to null
  the same way the importer does, while the session itself is still restored
  or received and valid values are kept. Pinned by `test/backup_service_test.dart`
  and `test/firestore_sync_service_test.dart`.

- **Sync receive path refuses a review whose end time is not after its start**
  - the CSV importer and the JSON backup restore reject an inverted review
  time, but `FirestoreSyncService._applyRemoteReview` still accepted one from
  the cloud and stored it locally. A row with `endTime` before or equal to
  `startTime` cannot be trusted because its completion timestamp feeds the FSRS
  replay and the learning velocity. The receive path now skips such a row and
  counts it as skipped, like an unparseable time, while a valid remote review
  still applies. Pinned by `test/firestore_sync_service_test.dart`.

- **CSV import refuses a row whose end time is not after its start** - the
  JSON backup restore already skipped a review whose `endTime` was not after
  its `startTime`, but the CSV importer stored such a row (from a hand-edited
  sheet or a broken export) as a real session. Its completion timestamp feeds
  the FSRS replay and the learning velocity, so the stored sitting counted as
  if it ended before it began. The machine-format row is now skipped with the
  same Persian reason the backup restore gives, reported by row number, while
  a row with no end time still derives one from its duration. Pinned by
  `test/csv_round_trip_test.dart` against both the CSV path and a JSON backup.

- **The tray adapter test follows the host's icon file** - the Windows
  release build failed its test step because
  `test/tray_service_test.dart` pinned `app_icon.png` for the installed
  icon while `TrayManagerTrayAdapter` correctly loads `app_icon.ico` on
  Windows. The test now expects the same icon asset the adapter chooses
  for the host (`icoIconAsset` on Windows, `pngIconAsset` elsewhere), so
  it passes on both the Ubuntu CI runner and the Windows build runner.

- **The reminder off switch no longer needs a readable time** - opening the
  daily reminder dialog, typing something the time box cannot read and then
  switching the reminder off used to show the time error and keep the dialog
  open, even though a disabled reminder does not use the time at all. Now the
  off switch always saves with the last valid time stored, while an unreadable
  time still blocks turning the reminder on. Pinned by
  `test/reminder_widget_test.dart`.

- **Closing the shell during tray setup no longer leaves an orphan icon** -
  `TrayService.dispose` used to return immediately when the native install was
  still in flight, so the install could finish after the shell was gone and
  leave a tray icon with no owner. Dispose now waits for an in-flight install
  and removes the icon that install created; an explicit later `start()` still
  installs again. Pinned by `test/tray_service_test.dart`.

- **README architecture map matches the feature-first layout** - the tree in
  the Architecture section still listed the old layer folders
  (`config/`, `models/`, `data/`, `services/`, `screens/`, `widgets/`,
  `windows/`, `theme/`, `utils/`), which the reorganization removed. It now
  shows `app/`, `core/`, `shared/` and the nine feature folders.

- **JSON backup restore now shows every skipped row with its reason and validates row types**
  - a backup restore used to silently treat a missing or non-list `lessons` /
  `reviews` array as empty, coerce wrong-typed fields (`category`,
  `isArchived`, `countsAsReview`, `quality`, `source`, dates) or crash on the
  cast, and drop invalid rows with only a bare count. Incomplete arrays and
  wrong array types now fail with a clear Persian `ValidationException`
  before any write; every skipped row is returned as a `BackupIssue` with its
  section, original 1-based array row number and Persian reason, for both
  preview and apply. Lesson rows validate their name, metadata flags and
  dates, review rows validate their duration, dates, flags and field types,
  and an orphan review names its missing lesson. The confirm dialog and the
  post-restore snackbar list the same counts and first five row reasons, so an
  invalid row never disappears silently and re-applying the same file reports
  the same reasons on an empty or already-filled database. A v1 backup still
  imports, and an unknown but textual `source` stays unknown rather than
  rejecting the row. The sync centre's separate local snapshot restore keeps
  using `decodeSyncSnapshot` (still the single snapshot decoder), and its
  error line now also renders in the local-only and prepare views instead of
  being dropped. Pinned by `test/backup_service_test.dart`,
  `test/backup_restore_widget_test.dart` (real settings menu → file picker →
  preview dialog → snackbar, plus a newer-version error case) and
  `test/sync_center_dialog_local_test.dart`.

- **CSV import now shows its row errors on the real screen and has one entry path**
  - a widget test (`test/csv_import_widget_test.dart`) drives the settings
  menu's «ورود CSV» dialog with a mocked file picker on a mixed file: the two
  valid rows are saved and the snackbar reports the error count plus
  «ردیف ۳: …» / «ردیف ۴: …» numbered from the header as row 1. The stale
  unused `AppViewModel.importCsvContent` auto-sync wrapper was removed, leaving
  the menu → `DataActionsController` → `AppViewModel.importCsv` →
  `ImportService` path as the only CSV reader; JSON backup restore stays in
  `BackupService`. The unknown session-type rule is pinned per format: an app
  CSV with an unrecognised `review_source` keeps the row with unknown
  provenance, and the Study OS and old nine-column sheets (which have no
  session-type column) keep every row with unknown provenance. Pinned also by
  `test/import_service_test.dart` and `test/csv_round_trip_test.dart`.

- **Re-importing a CSV left stale lesson details and did not say which rows failed**
  - three import defects were fixed together. First, a restore was not fully
  idempotent: an existing lesson ignored the file's `lesson_category`,
  `lesson_notes` and `lesson_archived`, so a second import could leave stale
  lesson details behind. Existing lessons now take those values from the file
  (only when the cell is non-empty), while an empty cell - or an old Study OS
  file without those columns - leaves the lesson's current category,
  description and archive state untouched. Second, invalid rows disappeared
  with only a count: wrong column count, a review row missing its id or start
  time, an unreadable date, an unreadable duration, and a too-short legacy
  minute cell are now returned in `ImportResult.invalidRows` with a 1-based
  file row number (the header is row 1) and a Persian reason, while the valid
  rows of the same file still import. Third, the post-import summary lists
  those row numbers and reasons (first five, then the remaining count). Study
  OS files without the new columns still import unchanged. Pinned by
  `test/import_service_test.dart` and `test/csv_round_trip_test.dart`.

- **The CSV backup dropped session provenance and lesson details on restore**
  - the export's machine columns carried the session fields but not `source`
  (a timed sitting vs a queue check-off), and no lesson column beyond the
  name: restoring an export into a fresh install lost whether a row was a
  measured session or a synthetic quick credit, and lost every lesson's
  category, description and archived flag. The export now appends
  `lesson_category`, `lesson_notes`, `lesson_archived` and `review_source`
  (all optional on import, so Study OS files and older exports read as
  before), the CSV export loads archived lessons too, and a lesson with no
  sessions gets one lesson-only row instead of vanishing from the file.
  Pinned by `test/csv_round_trip_test.dart`.

- **Notes and lesson names that begin with a formula character came back
  changed** - the CSV formula guard prefixes `=`, `+`, `-`, `@`, tab and CR
  with `'`, which protects a spreadsheet reader but was not reversed on
  import: `=1+1` returned as `'=1+1`, and a value that itself starts with an
  apostrophe could not round-trip at all. Machine columns now use a
  reversible guard - a value is guarded when it starts with a formula
  character or an apostrophe, and the importer drops exactly one leading
  apostrophe only from files that carry this version's `review_source`
  column. Study OS files and the human columns keep their existing text.
  Pinned by `test/csv_round_trip_test.dart`.

- **Old CSV sheets dropped the review-queue choice and read impossible dates
  as real ones** - importing an old nine-column sheet ignored the
  «جلسات واردشده در صف مرور محاسبه شوند» switch, because the legacy path
  never passed the dialog's flag on: a row with an empty queue column stayed
  unflagged. It now uses the same rule as the Study OS path (the row's own
  «بله»/«خیر» wins, an empty cell takes the dialog choice). An impossible
  Jalali date such as «۱۴۰۵/۰۷/۳۱» or «۱۴۰۵/۱۲/۳۱» is now counted as an
  invalid row instead of silently rolling into the next month, and a far year
  no longer throws out of the whole import. Minute values of `Infinity`/`NaN`
  are refused by `parseFaDouble` (and counted invalid) instead of crashing at
  the first round. Pinned by `test/csv_round_trip_test.dart` and
  `test/fa_format_input_test.dart`.

- **The Jalali date picker spoke only day numbers** - each calendar cell was a
  bare `InkWell` around the visible number, so the accessibility tree offered
  «۲۹» with no month, no year and no state; a screen-reader user could not
  tell which month was open or which day was chosen. Every day is now one
  `Semantics` button labelled with its full date (`faDateLong`), with
  selected and disabled state, and an explicit tap action so assistive
  technology can still pick a day. The visible number is excluded from
  semantics so the date is announced once. Pinned by
  `test/jalali_date_picker_test.dart`.

- **Clickable lesson rows on the statistics page were not buttons** - the
  row's `InkWell` exposed a tap action but never the button role, so a screen
  reader did not announce the row as openable. The row is wrapped in
  `Semantics(button: true)` when it opens the lesson sheet; non-clickable
  rows stay plain. Pinned by `test/stats_dashboard_test.dart`.

- **A backup CSV that passed through a Persian spreadsheet lost rows** - the
  Study OS columns (`review_durationSeconds`, `review_durationMinutes`,
  `review_quality`, `review_round`, `review_queueNo`, the timestamps and
  `review_countsAsReview`) were read with `int.tryParse`/`DateTime.tryParse`
  on the raw cell, so Persian (۰-۹) or Arabic-Indic (٠-٩) digits, spaces
  around a cell, or `TRUE` in capitals made the row invalid and skipped; the
  legacy sheet's minute column also failed on the Persian decimal separator
  «٫». The Study OS reader now trims those columns, reads whole numbers
  through the shared `parseFaInt` and the legacy minutes through the new
  `parseFaDouble` (both in `fa_format`), and folds the queue flag without
  regard to case. A legacy sheet whose header is recognized but whose rows
  are all invalid now reports the invalid-row count instead of the «not a
  Study OS backup» message. The legacy sheet also drops an impossible
  round («۰») the way the Study OS reader already does, instead of storing a
  0-based chain link. Pinned by `test/csv_round_trip_test.dart` and
  `test/fa_format_input_test.dart`.

- **Persian and Arabic-Indic digits were unreadable in the app's number
  fields** - the session editor's hour/minute/second boxes and the review
  interval steps ran `int.tryParse` on the raw text, so a learner typing on a
  Persian keyboard was told «مدت باید عدد معتبر…» for a perfectly valid
  duration, and «افزودن مرحله» silently seeded its new step with 7 because it
  could not read the number already in the last box. The reader now lives in
  `core/formatting/fa_format.dart`: `toWesternDigits` folds both Persian (۰-۹)
  and Arabic-Indic (٠-٩) digits, `parseFaInt` answers a whole number and null
  (never zero) for anything else, and `parseFaClock` reads «۱۲:۳۴» as hour 12,
  minute 34. The CSV importer's `HH:mm` columns use that clock reader
  instead of their own copy, so the app and the files it restores cannot
  disagree about what a clock is. Persian output is untouched (`faNum` still
  prints ۱٬۲۳۴). Pinned by `test/fa_number_input_test.dart`,
  `test/fa_format_input_test.dart` and the interval cases in
  `test/review_tab_queue_test.dart`.

- **The CSV the app wrote could not be read back by the app** - export
  emitted nine human-facing Persian columns (Jalali date, `HH:mm`, rounded
  minutes), while the importer speaks the Study OS backup format and rejected
  the file with "این فایل شبیه پشتیبان CSV برنامهٔ Study OS نیست". So a user
  could export their whole history and had no way to restore it on a fresh
  install. The CSV now keeps those nine columns exactly as before for people
  (and Excel) and appends the machine vocabulary the importer already reads -
  `lesson_id`, `lesson_name`, `review_id`, `review_startTime/EndTime`,
  `review_durationSeconds`, `review_durationMinutes`, `review_notes`,
  `review_countsAsReview`, `review_quality`, `review_round`,
  `review_queueNo` - so one file is both a readable sheet and a complete
  backup. Every appended column is optional on the import side: Study OS files
  (which carry none of them) behave exactly as before, and the nine-column
  sheets written by earlier versions of this app are now parsed too (Jalali
  date, Persian digits, `بله/خیر`, rating labels). Seconds, the real end time,
  the queue flag, the rating, the round and the queue badge all survive the
  round trip; re-importing the same export only reports duplicates. Pinned by
  `test/csv_round_trip_test.dart`, which failed before this change with the
  format error above and now restores every field.

- **The streak stopped at ninety days because the heatmap window did** - the
  current and longest streak were counted from the 90-day `dailyActivity` list
  the heatmap needs, so a learner active for 120 consecutive days was told the
  run was 90 days, a run that ended yesterday was reported as 89, and a best
  run that finished before the window disappeared entirely - while
  `burnout_predictor` compared those two clipped numbers
  (`longestStreakDays - studyStreakDays`). `AnalyticsService` now builds the
  active-day set from the full session history as well as the window (day
  indices are DST-proof), keeping the same "an empty today does not end the
  run" rule and still breaking at a real gap. Pinned by
  `test/streak_window_test.dart`; before the change it failed with
  `Expected: <120> Actual: <90>`, `Expected: <100> Actual: <89>` and
  `Expected: <60> Actual: <12>`.

- **One subject can no longer become two lessons because of how it was typed** -
  `lessons.name` is `UNIQUE COLLATE NOCASE`, and SQLite's NOCASE folds the 26
  ASCII letters and nothing else, so «ریاضی» with an Arabic yeh, a keheh written
  as an Arabic kaf, or a half-space between «ریا» and «ضی» passed the index as a
  different title and the editor stored a second lesson that reads exactly like
  the first - two histories, two queue entries and two rows in every statistic
  for one subject, while the history search already treated those spellings as
  one word. `LessonRepository.create` and `update` now refuse a title that
  another live lesson already reads as, using the search's own folding, and name
  that lesson in the message («درسی با نام مشابه «...» از قبل وجود دارد»); an
  exact duplicate is left to the index so its message still quotes what the user
  typed, a lesson re-saving its own title is untouched, and archived lessons
  keep their claim. Pinned by `test/lesson_name_lookalike_test.dart` (Arabic
  yeh, Arabic kaf, ZWNJ, archived owner, rename, and the two allowed cases);
  five of its eight tests failed before this change.

- **A restore now invalidates the merge baselines it replaced** - every
  successful sync stores one `sync_base:<entity>:<syncId>` row per record: the
  field values both devices agreed on. `restoreBackup` replaced the lessons and
  reviews and left those baselines untouched, so the next sync compared the
  restored rows against an agreement about data that no longer existed. The
  comparison then saw one changed side where two sides genuinely differed and
  uploaded the restored - possibly older - values over the cloud without asking;
  measured on a lesson, the same two rows produce an unconfirmed change with the
  stale baseline and a change that needs explicit approval without it. The
  restore now deletes every `sync_base:` key inside the same transaction that
  replaces the rows, so the next sync asks instead of assuming. Pinned by the
  `restore and merge baselines` group in
  `test/firestore_sync_service_test.dart`.

- **A page of history can no longer serve one session twice** - the paged
  history query reads the table with `LIMIT/OFFSET`, but every sort ended on a
  column full of ties (a shared start time, the same duration, the same lesson,
  no note) and nothing unique after it. SQLite is free to break those ties
  differently between two queries, so a row could appear on page one and page
  two while another never appeared at all; measured on six sessions sharing one
  start time, a descending start-time read returned the ids ascending
  (`[1, 2, 3, 4, 5, 6]` where the tiebreaker asks for `[6, 5, 4, 3, 2, 1]`).
  Every ordering now ends in `r.session_id`, following the sort's own
  direction, and the unpaged export order carries the same tiebreaker so an
  export of tied sessions is repeatable. Pinned by the `history paging` group in
  `test/review_repository_test.dart` (paging every sort in both directions
  never repeats or drops a row, the id decides inside ties, and two identical
  page reads agree).

- **A sync preview no longer downloads the whole review history every time** -
  `prepare()` read both remote collections in full on every pass, so the cost of
  checking for changes grew with every session ever recorded. The reviews read
  now asks only for rows changed since the last *applied* sync, minus one day of
  overlap so a row written while the previous sync was running cannot fall
  behind the cursor. Lessons stay a full read - they are few, and a lesson
  missing locally must always come back - and a database with no applied sync on
  record, a watermark older than ninety days, or a clock that moved backwards
  reads everything again rather than risk missing a row. Pinned by
  `test/firestore_sync_service_test.dart` (no watermark, the overlap, the cap,
  its inclusive edge, a future watermark, and the newest-applied-only rule).
  The Firebase query itself is not exercised here: this machine has no project
  credentials, so the live read stays unverified end to end.

- **A refused database open no longer keeps the file locked** - the health pass
  runs after the file is open, so refusing a damaged database left the handle
  alive for the rest of the process. On Windows that keeps the file locked,
  which made the recovery the new message recommends impossible («فایل
  آسیب‌دیده را جابه‌جا کنید») and failed the schema test's temp-dir cleanup with
  `errno 32`, reddening the build. Every failure after the open now closes the
  handle first, best effort, without masking the startup error.

- **Session provenance survives a sync round-trip** - `source` was persisted,
  backed up (format v2) and read by the analytics digest, but the sync payload,
  the conflict comparison, the per-field merge, the conflict label and the
  receive path all ignored it. A review pulled from another device therefore
  arrived with no provenance, and the burnout duration signal scored a queue
  check-off's synthetic fifteen minutes as a measured sitting again - the same
  guessing the column exists to prevent, just on the other machine. It now
  travels with the row under the chain badge number's additive contract: an
  older client's silence never erases the local value. Pinned by
  `test/firestore_sync_service_test.dart` (an upload on a differing value, an
  approval conflict on equal timestamps, a received value applied, and absence
  kept).

- **A corrupt database now says so, and names the file** - a truncated or
  damaged file surfaced as «باز کردن پایگاه داده انجام نشد» followed by a raw
  `database disk image is malformed` dump: no path, no next step, and no hint
  that the data was still on disk. Opening now runs `PRAGMA quick_check`
  (measured 1 ms on a 1.3 MB file with 5,000 sessions, inside an 8 ms open) and
  classifies corruption out of the open error, so the startup screen states that
  the file is damaged, names its path, and says to keep a copy and restore the
  JSON backup instead of deleting anything. Pinned by
  `test/app_database_test.dart` with a truncated file and a file whose middle
  page was zeroed (that one opens, and only the health pass catches it).

- **A study note can no longer become a spreadsheet formula** - the CSV export
  wrote lesson names and notes verbatim, so a note beginning with `=`, `+`, `-`
  or `@` was evaluated when the file was opened in Excel or LibreOffice
  (`=HYPERLINK(...)` in a synced note is an outbound request). Cells with those
  prefixes - and the tab/CR forms that smuggle one past a naive check - now
  carry the standard leading quote, so the spreadsheet reads them as text. The
  exporter's own figures are Persian digits or non-negative numbers and are
  untouched, and the Excel path was already text-typed. Pinned by
  `test/export_service_test.dart`.

### Added

- **A local restore can no longer replace the database with a payload it
  cannot read back** - the snapshots in `sync_backups` were bare JSON with no
  version and no validation, so `restoreBackup` cast the payload straight into
  rows: a truncated payload threw a raw `TypeError`, a snapshot from another
  build could name columns this one lacks, and a review whose lesson was absent
  was inserted regardless. Every payload now carries a format tag and a version
  (`sync_snapshot.dart`), the untagged version-0 payloads every existing install
  already holds are upgraded in memory instead of being refused, and the
  snapshot is decoded and checked *before* the first delete: unknown columns,
  missing required columns, non-object rows, duplicate ids, orphaned reviews,
  a foreign format and a version from a newer build all leave the current data
  exactly as it was, with a Persian message the dialog shows as it stands.
  Pinned by `test/sync_snapshot_test.dart`, which also pins the accepted column
  sets to the live `PRAGMA table_info` so a migration cannot drift from them.

- **The database is copied aside before a schema upgrade rewrites it** - every
  other backup in the app lives inside the database it protects, so a migration
  that drops a column would take its own rescue copy with it. The production
  open now probes the file's recorded version and, when it is older than
  `AppConfig.dbVersion`, copies it to `study_tracker.db.pre-v<old>.bak` (after a
  normal open/close checkpoints any leftover WAL, so the snapshot is one
  consistent file) before `onUpgrade` runs. One copy per source version,
  overwritten if a failed upgrade is retried, so a permanently failing
  migration cannot fill the disk. Pinned by `test/pre_migration_backup_test.dart`
  (old version, current version, missing file, retry, and the full
  copy-then-upgrade sequence).
- **Continuous retention with workload preview** - the four retention presets now sit beside a 70–97% slider; moving it previews the next seven days' review count and minutes/day from the current schedule, and the committed target still rebuilds the queue through the same FSRS path. The preview is estimated from the current plan (rated items scale with the retention curve; legacy items keep their interval), so it never claims a reschedule that has not happened.

- **Daily plan in the review tab** - the review tab now answers what to do today instead of only listing due rows: `daily_plan_service.dart` budgets the queue against the daily goal, preserves the overdue-first / risk order, lightens the plan when burnout is high, adds a recovery tone after a recent sudden drop, and falls back to the top smart recommendation when nothing is due. A one-line plan under the queue title opens a sheet with the reasons and a single start action; the empty state offers the fallback lesson. No scheduling formula, weight, or stored data changed.

- **Queue order by forgetting risk** - a calibrated memory model now orders the review queue inside each due class by how close each lesson is to being forgotten (`queue_risk_order.dart`, fed by the ranking's own `forgettingRiskByLesson`). The overdue class still comes first - that policy is unchanged - and within one lesson the older debt still wins. The reorder speaks only when the calibration is this user's own and at least five items are due; otherwise the plan's `dueAt` order is served untouched. No FSRS formula, parameter, or recommendation weight changed.

- **Predicted completion date per lesson** - the lesson detail sheet now answers "when does this lesson's review plan finish": the Kaplan-Meier medians of the steps up to the configured round count are summed as calendar days and shown as «تاریخ تقریبی اتمام» beside the existing round timing. A step the pool cannot answer silences the whole date instead of summing the parts it happens to have, and a lesson already at its configured round shows nothing.

- **Manual smart-recommendation persona** - the ranking's lean is now a
  real choice, persisted in `SharedPreferences` the way the daily goal and
  review schedule already are: «پیش‌تنظیم پیشنهادها» in the three-dot menu
  opens a picker over the four personas (پیگیر رشته / هدف‌گرا / متعادل /
  جبران‌گر) with each one's lever named in Persian, the choice survives
  restarts, and only the `"بعدی بخوان"` ranking recomputes afterwards - one
  shared insights call, so a refresh and a persona change cannot disagree
  about how the pass is built. The measured archetype appears in the picker
  as a hint about the picker's owner's own behaviour; it never overrides
  the choice, keeping the measurement and the preference separate as the
  clustering design stated.

- **Pattern section on the statistics page** - the anomaly window and the
  study archetype stop being insights-side-only data and get a card: the
  archetype's name with its vote share and Persian description, and the
  flagged days listed with their Jalali dates beside the reason each rule
  wrote. Every half hides when its data is missing, and a history the pass
  said nothing about hides the whole card instead of framing emptiness.

- **The weekly report on the statistics page** - three decisive Persian sentences about the current Iranian week, composed deterministically from the measurements the insights pass already makes: «تمرکز زمانی» (week total, peak hour, goal adherence against elapsed days), «دشمن اصلی هفته» (a this-week anomaly, else the top forgetting risk, else elevated burnout), and «عمل پیشنهادی» - where elevated burnout makes the burnout action the advice, and an empty smart-recommendation list contributes no line at all.

A week with zero flagged study time renders nothing instead of framing emptiness, and a Jalali week-range footer stays visible even collapsed, so the reader never has to remember which Saturday the window opened on. Determinism is the contract: the same week data always produces the same lines.

- **Round timing in the lesson detail sheet** - opening a lesson from the
  statistics table now answers "how long does this lesson's next round
  usually take": the lesson's latest recorded round, and the pooled
  Kaplan-Meier median with its 90% interval (from the `CompletionPredictor`
  over the same flagged sessions the refresh already loaded). A lesson with
  no recorded rounds keeps the sheet silent about rounds, and a step the
  pool cannot answer honestly says there is no trusting distance yet.

- **Anomaly detection on daily study patterns** - the statistics insights
  now report the days that genuinely broke the user's own baseline
  (`AnalyticsInsights.studyAnomalies`). A seeded, deterministic isolation
  forest scores each observed day and the published entries are rule-driven
  with the forest score attached: an unusually long day
  («مطالعهٔ غیرمعمول طولانی»), a session that starts before 6 am
  («مطالعه در ساعت نامتعارف»), or a sudden drop after a full 7-day streak
  («افت ناگهانی پس از یک رشتهٔ پیوسته»). A forest-only flag with no
  explaining rule is never shown - every entry carries its own Persian
  reason - and a history shorter than two weeks stays out of the business
  of calling anything anomalous.

- **Study-persona clustering** - the last window of activity is clustered
  with a seeded k-means over z-standardized per-day vectors and the winning
  cluster's human-scale rules name the user's recurring pattern
  (`AnalyticsInsights.studyArchetype`): «شتابان» for short bursts between
  wide gaps, «استوار» for long steady daily loads, «جنگاور آخر هفته» when
  Thursday and Friday carry the week, and «عادتی» for calm everyday study.
  The name deliberately differs from the user-chosen `StudyPersona`
  recommendation setting: one is a measurement, the other a preference. Too
  thin a history returns null instead of a guess.

- **Completion-time prediction per review round** -
  `CompletionPredictor.timelines()` answers "how long does this lesson's
  next round take?" with a Kaplan-Meier median and a 90% interval per step,
  pooled across every lesson's past chains. Lessons still sitting between
  rounds are censored at their current age rather than counted as slow, a
  step with fewer than three completions is not published at all, and a
  median that never crosses inside the observed horizon stays null. The
  question is per-lesson and query-shaped, so the UI will call the service
  directly, the same way it reaches the FSRS APIs.

- **Backtest card on the statistics page** - the calibration's own held-out
  evidence, shown to the user: default vs fitted log-loss and Brier on the
  most recent graded reviews, which the fit never trained on. The verdict is
  `FsrsCalibration.verdict` - one owner, three honest states: a
  personalized win, defaults confirmed, or (for a fit too thin to trust)
  "تفاوت قابل اندازه‌گیری نیست"; the card only renders the copy, so the
  message and the columns cannot disagree. A rejected fit shows
  "هنوز دادهٔ کافی برای شخصی‌سازی نیست" rather than a defaults-vs-defaults
  comparison. The footnote states the held-out count and lapses
  ("قضاوت روی N مرور اخیر که فیت آن‌ها را ندیده است").

- **Lesson-wise calibration** - lessons whose own graded history passes the
  same acceptance gates the aggregate fit answers to (at least 12 informative
  reviews, a forget and a recall in the held-out tail, a real improvement)
  now run memory models fitted only to their own reviews; a lesson with too
  little data honestly runs the aggregate fit - or the published defaults
  when even that was refused - instead of an unverifiable per-lesson curve.
  The scheduler resolves each lesson's model by id; the analytics and
  retention passes keep the aggregate fit, and everything still ships in
  one off-thread pass so the window never freezes.

- **History search now reads through Persian spelling differences** - a
  search for «شیمی» missed a session whose note said «شيمي»,
  «فصل ۵» missed «فصل 5», and a query pasted with a tab or
  a half-space missed the note that spelled the same words without it,
  because the filter compared strings as typed (LIKE) and only against
  the note and the lesson name. One folding table
  (`lib/core/text/fa_search.dart`) now canonicalizes both sides - Arabic
  letter variants (ي→ی, ك→ک, the ezafe heh ۀ→ه), combining
  marks, both digit families, and joiners/separators (ZWNJ, space,
  dashes, tatweel) - and the query column is built from that same
  table's SQL projection, so the two sides cannot drift. Search now also
  reaches the lesson's category and description, `%` and `_` match
  literally instead of as LIKE wildcards, and a query of only separators
  stays “no query”. Pinned by `test/fa_search_test.dart` (including
  Dart-vs-SQL folding agreement over real-style names) and a search
  group in `test/review_repository_test.dart`.

- **The statistics page stops disagreeing with itself** - four places where
  the page said one thing and showed another now agree. The radar card and
  the lesson table beside it share one computed height
  (`LessonRadarChart.contentHeightOf`, measured with the real `TextScaler`,
  handed to `_ChartPair.fixedHeightOf`) instead of the table stopping ~200px
  short, and the radar's lesson chips sit in one horizontally scrolling line
  so the card cannot grow taller with every lesson. Every printed total is
  the sum of what the rows print: `faDurationTotal` rounds each row the way
  its own text does, so «۴س ۳۰د + ۲س ۵۰د + ۱س ۵۲د + ۱س» now stands beside
  «۱۰س ۱۲د» in the table, the radar header and the window card. The month
  bars keep their own royal blue (`ChartColors.monthBlue` on light,
  `monthBlueDark` on dark) - the user compared it against the page teal and
  wants the blue, so it is pinned by test rather than "unified" again - and
  the forecast chart's history now draws the same blue: columns, the «امروز»
  mark, the scrub dot, the now anchor and its pulse ring, all through
  `ChartColors.monthBlueFor` so the two charts cannot drift apart. Today
  stays amber. The selected lesson
  is highlighted only where it means something - the review tab
  (`LessonSidebar.selectionActive`, driven by the tab controller), never on
  statistics or history. Pinned in `test/period_charts_test.dart`,
  `test/forecast_fan_chart_test.dart`, `test/fa_format_test.dart`,
  `test/lesson_sidebar_test.dart` and
  `test/stats_dashboard_test.dart`; AGENTS.md's test/build/commit facts and
  its UI-issue list were refreshed in the same pass.

### Removed

- **Android auto-import leftovers** - after the auto-import path was removed, the app no longer requested `MANAGE_EXTERNAL_STORAGE` or depended on `permission_handler`; the CI guard now asserts only the `INTERNET` permission that cloud sync actually uses.

### Fixed

- **The retention preview now matches the schedule it previews** - the
  workload readout scaled `DueReview.intervalDays`, but the scheduler had
  already clamped that value to `[0.25x, 4x]` of the base seed, so the
  preview could promise 67 days where the plan holds 28 and flip a review
  out of the horizon. `AdaptiveInterval`/`DueReview` now carry the raw FSRS
  projection and the base it was clamped against; the preview scales the raw
  projection and clamps it with the scheduler's own bounds. The readout also
  says what moved (`X مرور بیشتر/کمتر از هدف فعلی`), reports the legacy items
  whose base interval cannot follow the target, and says so when a moved
  target leaves the count unchanged.

- **Marginal calibrations are no longer announced as wins** - a fit can
  clear the optimizer's acceptance floor yet sit within noise on the
  held-out window (measured on the user's real database: ~0.2% log-loss,
  ~0.7% Brier). A documented significance threshold (2% relative on both
  penalties, owned by `FsrsCalibration.verdict` and untouched on the
  scheduler path) now separates "شخصی‌سازی‌شده بهتر پیش‌بینی می‌کند" from
  "تفاوت قابل اندازه‌گیری نیست".

- **Backtest replay correctness** - the in-sample replay (kept as a tested
  utility for the future A/B phase; the card no longer runs it) no longer
  scores each chain's first review (a fresh card has no elapsed-time
  information, and scoring it priced every recalled first review at -log(1e-15)
  for both models alike), clamps predictions two-sided to [1e-4, 1-1e-4]
  exactly like the optimizer instead of a one-sided floor, and skips
  malformed timestamps and out-of-range grades instead of aborting or
  miscounting them.

- **The memory model is now FSRS-5 end to end, not a blend** - the 19 default
  weights were already the FSRS-5 list, but the difficulty update still ran the
  FSRS-4.5 formulas. Initial difficulty now uses
  D0(G) = w4 - exp(w5*(G-1)) + 1 (D0(Good) is 5.28, not 7.19), the
  mean-reversion target is D0(4) = w4 - exp(w5*3) + 1, and a lapse is capped at
  min(S_f, S / exp(w17*w18)) so post-lapse stability can never exceed what the
  same-day formula would have produced. The lower D0 feeds the (11 - D) growth
  term directly, so stability after a recall grows about 1.5x.
  `optimalRetention` was inverted (it multiplied where the interval relation
  I = 1/desired demands dividing); it now returns
  1/sqrt(1 + FACTOR/(desired*S)). Pinned by a new reference-vector test file.
  Calibration profiles that were tuned to the FSRS-4.5 difficulty curve were
  re-derived: only the initial stabilities needed pushing down, not the growth
  shape.

- **The scheduler quoted a same-day interval after every rating** - projecting
  the next interval with `repeat(state, good)` ran on a replay whose
  `elapsedDays` is 0, so the short-term branch stretched every quoted interval
  by exp(w17*w18) (~1.41x) for a grade the user had not given yet. The interval
  is now read off the replayed state with `getInterval`, and the ease factor
  reads that same state - a three-good-review history used to quote 4 days
  where the curve owns 3.

- **New learners were judged on days they never lived** - the daily activity
  series is zero-filled back to the start of the window, and `observedDays`
  was its raw length, so the consistency "not enough data" guard never
  fired and the burnout pass read idle pre-history days as a collapsed
  habit: a three-week learner on a perfectly steady routine scored 0٪
  consistency. Observed days now start at the first active day -
  consistency is the coefficient of variation over that window - and the
  burnout zero-day and goal-adherence factors never reach behind it (a
  three-day-old learner is judged on three days, not on seven).

- **The burnout card read as a diagnosis** - uncalibrated weights produced
  flat verdicts («فرسودگی بالا») and bare commands. Factor copy now opens
  with «نشانهٔ» (an observed sign), the HUD voices the level as a
  likelihood («احتمال فرسودگی بالا/متوسط»), and every next step opens
  with «پیشنهاد:»; the calm-week line also no longer says «در مسیره».

- **The "what to study next" engine carried a dead signal and misread waiting time** -
  `goalAlignment` returned 0.0 for every lesson yet held a weight slot (and one
  of `_confidence` inputs), so every persona's live weights summed to 0.85, not
  1.0. It is gone outright - field, presets, score, explanations, confidence
  denominator - and the four live weights are re-declared per persona to sum
  to exactly 1.0. The streak signal that boosted already-studied lessons is
  capped at 0.20 everywhere (freed mass went to due-soon and retention urgency),
  and the legacy due score now measures elapsed time against the interval (25
  of 30 days reads nearly due; a review finished today owes nothing) instead of
  `1/interval`. Pinned by `test/smart_recommender_weights_test.dart` plus boundary
  probes for empty boards, future-stamped sessions, and NaN leaks.

- **The dead insight copy is gone** - `InsightGenerator` (`weeklySummary`,
  `lessonDetail`) had no production caller at all: no widget, view model,
  service or tool rendered its sentences, so its two tests were pinning
  advice the user could never read. The service and those string locks are
  deleted; the surfaces that do speak - the HUD fact, the recommender, the
  analytics recommendations - are untouched.

- **The heatmap's spoken totals now match the window they describe** - the
  screen-reader label claims the last `weeks * 7` days, but its totals folded
  the whole days feed, so a 90-day range announced ~3.8x the visible numbers
  (615 reviews on the live database against 162 in the 28-day window). The
  totals now fold over the same visible rows the cells and the tint scale
  already use; the wording is unchanged, only the numbers moved.

- **Each control now announces itself once** - the range selector, the chart
  chips, and both navigation pills set a `Semantics` label *and* left the
  visible `Text` under it, so a screen reader heard the name twice ("۷ روز،
  ۷ روز") and the top bar heard it three times once the Tooltip joined in.
  The duplicate label is gone from the wrappers - the inner text names the
  merged node once, while the button/selected flags and the tap action stay
  untouched - and a hover Tooltip is silenced where it repeats the node's
  own string; a tooltip that says something different still reaches the
  reader. Pinned through the semantics tree, taps included, in the four
  related test files.

- **The HUD's risk fact and burnout fact are one study-status fact** - the bar
  always carried the lesson count («همه امن»/«۳ درس») and raised a burnout
  fact only once the risk was elevated, so a calm week said nothing about
  where the study was heading and an at-risk week answered in two places.
  They are one `وضعیت مطالعه` fact now: high and medium keep their existing
  wording, a low level with a strong `efficiencyTrend` or `weekOverWeek`
  factor (severity over 0.5) reads as «روند مطالعه کاهشی», and anything
  calmer as «روال منظم است» - so the fact exists whenever an assessment
  does, instead of only on a bad week. Icon and tint follow the meaning (a
  positive check for calm, an amber warning for the trend watch, bedtime in
  amber or red for a raised level), the assessor's next step still travels
  in the tooltip with the count of at-risk lessons appended only when there
  are any, and the bar keeps its single 52px row.

- **The HUD's goal ring now sits against its sentence** - the today sentence
  lived in an `Expanded`, so in RTL the box swallowed the rest of the bar
  while its glyphs hugged the right edge and the ring floated away from the
  words it measures (measured: 644px of ink gap at 1600 wide, ~473px live at
  1366). The sentence now takes only its own width and a `Spacer` carries the
  leftover, so the ring keeps its intended 10px gap at every width; pinned
  with measured ink rects in the HUD widget tests.

- **A burnout warning no longer steps aside on a narrow window** - below the
  facts width the whole fact row collapsed, so the one reading a narrow window
  needs most - an elevated burnout assessment - was the one that disappeared.
  A warning now keeps its seat: it drops its label and the streak fact yields
  instead, and the reading renders at the width it reads at on a wide bar
  (pinned at 880) with its tooltip still carrying the assessor's next step and
  the risk count. The calm reading keeps the old behaviour and steps aside
  with the rest. The trend watch moved onto `BurnoutRisk` (`isTrendDeclining`),
  so the factor names are written once, where the assessment builds them,
  instead of being re-typed by the surface that reads them.

- **The statistics page now survives Windows text scaling, not just DPI
  scaling** - at 150% and 200% accessibility text six columns clipped: the
  radar and the lesson table (fixed card heights that never re-measured
  their wrapped headers), the HUD (a 52px bar around a two-line fact), the
  hourly header (مجموع/اوج in one intrinsic row), the weekly plot (a fixed
  132px box under a wrapped bar value), and the sparkline's endpoint dates.
  Every height that must hold text now measures it at the current scaler -
  `LessonRadarChart.contentHeightOf`, `_LessonTable.contentHeightOf` (the
  pair takes the taller of the two, computed against the pair's real width
  inside `_ChartPair`), and `HudBar.heightFor` - and the rest make room
  instead of clipping: the hourly header shares its row, the weekly value
  scales down inside its slot, the dates ellipsize. At 1.0 every height is
  exactly the old one; 150% and 200% are pinned by the `Windows text
  scaling` group in `test/stats_dashboard_test.dart`.

- **The concept heatmap no longer adds 365 tab stops** - every day cell had
  `tabindex="0"`, so the all-time grid put a whole year between the user and
  the next control. Cells are now `tabindex="-1"` and keep their spoken
  labels; the disclosure table below remains the complete keyboard path.

## [1.5.31+51] - statistics dashboard rebuild

### Fixed

- **The hourly chart's y axis was inverted** - 0, half and max were mapped
  onto `Alignment -1 / -0.5 / 0`, so the largest label sat in the *middle* of
  the plot, all three gridlines bunched into the top half, and the mean line
  (drawn against the centre) put a 4-minute mean next to the 30-50 band -
  while the bars themselves grew from the floor. Now `-1 + step * 2`, with
  the mean at `1 - 2 * share`.
- **Heatmap weekday letters missed their columns** - the header spanned the
  card while the grid was centred and capped at 44px per cell, so on a wide
  card every letter sat off by the leftover margin and only the middle one
  lined up. Header and grid now share one `LayoutBuilder`.
- **The forecast treated today as a finished day** - an in-progress day read
  as the "slowest day" and pulled the mean down with it, so the cautious
  scenario sat flat and the fan started under the user's real level. Every
  pace is now measured on completed days only.
- **The heatmap rendered an empty grid** - a day's share of the busiest day
  was computed in minutes and then divided by a busiest figure held in
  seconds, so every cell scored 1/60th of its real weight and painted as an
  untouched day. A full study week looked identical to an empty one.
- **تداوم ۹۰روزه showed 0% beside 27 active days** - a coefficient of
  variation over every day in the window, including the idle ones, bottoms
  out in the normal case. Below a week of history it now reads
  «داده کافی نیست» rather than scoring noise.
- **An all-clear tile wore the warning icon** - «درس‌های در خطر» showed a red
  triangle next to «همه امن». Risk lives in the sticky bar, where the icon
  follows the count.
- **Period cards did not state their window** - «این ماه» is a month-to-date
  and can exceed the dashboard's 28-day window, which read as a contradiction
  beside the window total. Each card now says how many days it covers.
- **Charts were cropped or padded to a fixed 320px** - the hourly chart was
  cut off mid-axis while the heatmap sat above ~100px of dead space. Cards
  take their natural height, and the tests scroll every band into view
  because slivers below the fold are never laid out otherwise - which is how
  the clipping reached a release build with a green suite.
- **Duplicate chart titles** - the cards printed «ساعات مطالعه» above a chart
  that already printed «ساعات مطالعه در روز». Cards no longer carry a title.
- **Ragged number tiles** - the bento was a `Wrap`, so tiles in one row had
  different heights and the short ones looked padded. Rows are laid out
  explicitly now and tiles in a row share the tallest one's height.

### Changed

- **Palette rebuilt around one rule**: teal is study data, amber is
  today/peak/goal, green and red are status, indigo is interactive chrome
  only. Cards are white on a `#F5F6FA` page separated by a hairline border
  rather than by a tint - the grey-green surface family on a lavender page
  is what made the palette read as mud.
- **Text greys are measured, not seeded** - 16.2 / 6.3 / 4.8:1 for primary,
  secondary and caption. The seed-derived grey measured ~2.9:1, under the
  4.5:1 floor.
- **The heatmap is five literal steps**, not one teal at five opacities: an
  alpha ramp bottoms out into the card, so every studied cell ended up the
  same tint and the grid said nothing about how much.
- **Nothing is set below 12px** (was 11px) and band titles are 20px against
  card titles at 16px; they were 17 and 17, which is not a distinction.
- **The HUD and the range selector are one pinned 56px row** instead of three
  stacked strips, and it measures its own width rather than the window's - the
  page sits beside a 300px sidebar.
- **One fact, one home** - the peak-hour, risk and streak tiles left the
  numbers band; the sticky bar owns them. Two new tiles replace them:
  average session and average active day.
- **The numbers band leads the page** and the window caption on every band
  header is gone with the selector above it.
- Breakpoints read the *content* width: a 1400px window has 1100px of content
  next to the sidebar, and deciding from the window kept the charts side by
  side when they should have stacked.
- The sidebar says what its selection does: choosing a lesson drives the
  review tab, and the statistics page is account-wide.
- The fan's x axis prints the day of the month rather than single weekday
  letters - «ج» and «چ» differ by one dot at that size.
- The goal ring carries its unit («۲۵٪»); Σ and ⬆ were text glyphs and are now
  icons; the decorative dashed rule is gone.

### Added

- **Range-scoped statistics** (`RangeStats`) - one source of truth per
  window, computed in memory from the session digests. The 7 / 28 / 90-day /
  all-time selector re-scopes every number and every chart at once, and the
  choice is remembered on the device.
- **Sticky HUD** - the current state (goal ring, today's running total,
  personal streak record, best hour, at-risk lessons) stays pinned while you
  read the page.
- **Lesson detail sheet** - a lesson's own story on one tap: its trend
  sparkline, active days, best hour, last review, and its share of the
  window.
- **Bento numbers band** - mixed tile sizes on one grid: a lead total with a
  90-day sparkline, two period cards with deltas and mini bars, and four
  insight tiles whose rates are drawn as rings.
- **Pinned band headers** - «ریتم / روند / اعداد / توزیع» pin to the
  top as their section is open, so the reader always knows which chapter
  they are in. Each band is a `SliverMainAxisGroup`, so a header can never
  pin over another band's content.
- **Type scale** for the page - one scale from 44px hero to 12px axis
  ticks, so seventeen elements stop sharing a single visual voice.
- **Minutes inside heatmap cells** on the busiest days, so a light day reads
  as a number and not only as a tint.
- **«مرور» tag on history rows** - a session born as a queue completion
  (a chain link, `reviewRound != null`) carries a small tag beside the
  lesson name in both history layouts, so a real review is never confused
  with a plain study reading - even after the anchor is settled and
  unflagged. Sits beside the existing flag icon, never instead of it.
  Seen honestly: rows numbered by the v9 migration or arriving with a
  round over sync wear the tag too; the model itself counts them as chain
  members, so they are indistinguishable from queue-born rows.

### Changed

- **Statistics page is a `CustomScrollView` of four bands** rather than a
  long list of identically-styled cards; the monolith
  `statistics_tab.dart` (1734 lines) is split into `lib/widgets/stats/`.
- Heatmap is a calendar now: seven weekday columns, one week per row, a
  month tag, colour by **minutes** (every other chart on the page speaks in
  minutes), and the newest day ringed rather than the last-filled cell.
- Hourly bars gained a y-axis with round gridlines and a **mean-hour
  reference line**, so "peak hour" is a comparison instead of a superlative.
- Forecast fan draws **per-day columns** with the three projected paces on
  the same axis, plus the daily-goal reference line; its instructional
  caption is gone (the axis labels the axis).
- `dailyActivity` now loads 90 days (one indexed query) so the 3-month
  window and the month-to-date comparison have history behind them, and it
  is bucketed against the view model's clock rather than the wall clock.
- Tile accents come from an explicit `StatRole` instead of matching Persian
  substrings in the label - renaming a tile can no longer silently change
  its colour.
- Minutes are formatted in minutes wherever they are read against a daily
  goal, never as `۳۷۲۰ث`; the `·` separator is one shared constant.
- **The four FSRS replays measure one interval now.** The review queue's
  scheduler counted elapsed days between review *completions* - the axis
  every due date is anchored on (`dueAt = session.end + interval`) - while the
  stats pass, the recommender and the calibration fit counted start-to-start.
  On the audited history the two axes disagreed on 2 of its 21 graded pairs,
  which moved one lesson's retention estimate by 0.078 (0.840 -> 0.762) and
  left the queue and the warnings describing different learners. All four go
  through `fsrsGapDays` now (`tool/ai_replay_contract_audit.dart` is the
  read-only evidence, `test/fsrs_replay_contract_test.dart` the lock). Seen
  honestly: the fit's input changed with it, so a history whose reviews can
  finish less than a whole day apart (this device: 11 informative graded
  reviews against the 12-review floor) keeps the published parameters instead
  of a personalized fit one same-day event used to carry.

### Removed

- The pulse strip, the standalone «today» period tile, the duplicated streak
  tile, the scope-less «ن نسبت به هفتهٔ قبل» tile, the fan's teaching
  caption, and the big «تمرکز امروز» hero card. No data was dropped: the
  week-over-week delta moved onto the week card, and today's total and goal
  live in the sticky bar.
- The peak-hour, risk and streak **tiles** in the numbers band - each is now
  stated once, in the sticky bar, instead of twice on the same screen.
- The stacked share bar that briefly replaced the radar. The radar is back,
  and the lesson table keeps the two columns it carried.

## [1.5.14+34] - deep review hardening (phases 0-4)

### Added

- **Lesson time radar** («نقشه زمانی درس‌ها») - one polygon for all
  lessons: each spoke is a lesson, the radius is time spent. Top 6 lessons
  by time get their own spoke, anything beyond folds into «سایر درس‌ها»;
  vertices wear each lesson's own color, hover/tap shows time + share.
- **Hourly study bars** - 24 bars per hour of day in the evilcharts
  monospace-block style (Σ total + peak hour over a dashed rule). Three
  pages - today (default), yesterday, active-day average - switch with a
  horizontal drag or the chips; sessions crossing an hour boundary split
  across the hours they cover.

- **Forecast fan chart** (replaces the 7-day trend line on the Statistics
  page) - a port of the beUI price-target-fan: trailing cumulative minutes
  walk into an «امروز» dot, then three dashed projections fan out to
  خوش‌بینانه/موردانتظار/محتاطانه targets 7 days ahead (best/mean/slowest
  day paces). The hot scenario owns the header readout; hover scrubs the
  history with a tooltip, chips switch scenarios for touch/keyboard, and
  screen readers get the full summary. `fl_chart` is gone (CustomPainter
  only).

- **Full-fidelity JSON backup** - menu entries «پشتیبان کامل (JSON)» and
  «بازیابی پشتیبان»: exports every lesson/session column CSV drops (sync
  ids, flags, ratings, chain rounds, tombstones) to a user-chosen file, and
  restores with a preview-then-confirm merge (sync-id keyed, newer
  `updated_at` wins, same-named lessons suffixed). The only copy that
  survives a lost database file.
- **Queue widget coverage** - the overdue debt renders with its interval and
  overdue age beside the upcoming item; check-off hands the exact row to the
  callback and undo pairs recorded + source ids.
- **Theme/nav coverage** - both brightnesses assert their surfaces; the
  narrow nav bar asserts Persian labels, callbacks, and screen-reader
  semantics.

### Fixed

- **Chain fork via timed start** - a timed session launched from a queue item
  settles that exact debt on save (cancel leaves it); the marker is
  single-consume.
- **Double-tap completion** - `recordCompletion` refuses an already-settled
  source and rolls its insert back instead of recording a duplicate link.
- **v9 backfill renumbering** - only NULL rounds are filled, so a
  downgrade-upgrade cycle never renumbers stable chains; v8 migrates first.
- **Sync blind spots** - `prepare` mints missing sync ids (pre-sync rows
  become syncable), review conflicts include lesson moves, unparseable remote
  dates skip the record instead of storing epoch 1970.
- **Queue sub-row overflow** - the detail line wraps instead of striping on
  narrow panels.
- **Version display** - UI shows 1.5.31 matching pubspec (was 1.5.30).

### Changed

- Single `assignChainRounds` rule shared by schedule builder and gap model;
  single overdue predicate (`dueItems`); single `AppBreakpoints`;
  `GlassNavTab` + semantics shared by both nav bars (`nav_pill.dart`);
  shortcuts/diagnostics/queue-remove share dialog shells; CSV/Excel gain
  queue/rating/round columns; overlay follows the saved theme; picker,
  drawer, bottom-sheet, and focus themes added; dead Roboto asset removed.
- `create()` validates quality/round and assigns `max+1` atomically;
  `update`/`setQuality` validate; lesson delete documents tombstone-by-join.
- Injectable clocks in both view models: timing tests advance fake time
  (~40s of real sleeps removed) and history tests freeze a Wednesday noon.

### Fixed

- Forecast header reads added minutes, not the cumulative total (the old
  «۱٬۶۰۸ دقیقه»-style readout looked exaggerated because it showed where
  the total lands, not what the scenario adds); the constant percent badge
  is replaced by a per-day pace chip, and a caption names the Y axis.
  Horizon stays 3 days; the cautious pace reads over active days only so
  one missed day no longer pins it flat.
- Forecast interaction fixes: hovering just past «امروز» no longer owns a
  random scenario (minimum-spread guard), hovering an empty chart no
  longer crashes, narrow cards no longer invert the geometry, and the
  pulse ring paints on its own layer instead of repainting the chart.
- Chart tabs keep their state (and finished entrances) when switching
  tabs; shared dash/chip/tooltip pieces extracted for all three charts.
- Heatmap facelift: five-step teal intensity scale, an amber today ring
  (the review accent, not the brand primary), and a surface edge on hot
  cells so their border reads on the dense fill. The less→more legend was
  removed again: it cost a full row of card height for information the
  scale already carries (grid height unaffected, fixed 4 rows).
- Hourly bars gained a 1px grounding line so sparse days no longer float.

## [1.5.14+34-draft] - superseded statistics draft (do not release)

### Added

- **Statistics tab redesign ("instrument" look)** - the stats page gets a
  distinct identity instead of generic cards: the "تمرکز امروز" hero has a
  dot-grid + glow backdrop, an instrument gauge with light-up tick marks, and
  a two-segment goal bar that separates study time from review time; stat
  tiles carry a gradient accent spine; section headers use a fading hairline
  rule; recommendation rows show an urgency rank pill; the trend chart gains
  an average line and a haloed peak marker; the heatmap gains a less→more
  legend and a ring around the latest day; lesson table rows carry a
  share-of-time wash in the lesson's own color.
- **Draggable scrollbar thumbs** - the Statistics and Review tabs and the
  lesson sidebar now wrap their scrollables in an explicit `Scrollbar` with a
  dedicated controller, so pages can be dragged with the mouse instead of
  wheel-only scrolling.
- **Statistics review pass** - removes the duplicate ✨ button (same
  destination as the آمار tab); adds a glanceable pulse strip (today, best
  streak, critical-risk count) under the hero; an untouched day gets a
  "شروع اولین مرور امروز" CTA jumping to the Review tab; trend labels name
  their windows ("روند مرور (بلندمدت)", "نسبت به هفتهٔ قبل (۷ روز اخیر)");
  the risk card counts only critical lessons and says so ("درس‌های در خطر
  بحرانی", "همهٔ درس‌ها امن‌اند" at zero); insight tiles are visually
  distinct from raw-total tiles and secondary numbers step down a size; the
  lesson table sorts risk-first with urgency dots and tappable rows; the
  trend chart marks today's point in amber and recommendation rank pills use
  the lesson's own color.
- **Indigo theme with pinned chart teal** - the seed moves to indigo while
  light/dark surfaces go near-neutral (the amber attempt proved tinted
  surfaces muddy the page); trend line, heatmap, and average line are pinned
  to the classic `ChartColors` teal so data visuals never follow the brand
  color again. Only the latest-day ring uses the brand primary.
- **Adaptive memory (SM-2-lite) + chained queue** - sessions carry an
  optional self-rating (0 = forgot, 1 = normal, 2 = easy, asked once after
  each flagged save, DB v8) and an explicit chain round (DB v9, backfilled).
  `AdaptiveMemoryService` scales the lesson's base intervals by an ease
  factor from ratings (or real review gaps when unrated). The plan is one
  item per flagged session on its own round: an overdue debt is never
  swallowed by newer reviews - it stays until checked off, and checking off
  round k records round k+1, so the next item always follows the configured
  schedule. Complete/undo run in single transactions; the queue shows each
  item's interval and its source, plus an overdue-age line.

Rebuild against `study-review-tracker-audit-v1.5.14.md`, the full desktop
audit of v1.5.14. Nothing in this entry has been compiled or run - there is
no Flutter toolchain in the environment that made these changes. Run
`flutter analyze && flutter test` before trusting any of it.

### Added

- **A recommendation engine for the "بینش‌های مطالعه" (study insights)
  section** - a new "چیکار کنم؟" card ranks lessons by an estimated
  retention score and surfaces the most urgent ones as tappable, plain-Persian
  recommendations (e.g. "«زیست‌شناسی» فقط ۱ بار مرور شده و آخرین بار ۸ روز
  پیش بوده..."). Tapping one selects that lesson and switches to the Review
  tab.
  - The estimate is a deliberately simple, fully local/offline heuristic - an
    exponential decay whose stability widens with prior review count (`stabilityDays
    = 2 * (1 + sqrt(reviewCount))`, `retention = exp(-daysIdle / stabilityDays)`).
    It is explicitly *not* a rigorous spaced-repetition model like SM-2/FSRS,
    which would need per-review recall-quality input this app does not collect;
    it exists to rank lessons by urgency, not to quote a memory percentage.
    See the doc comments in `AnalyticsService` for the exact model and its
    limits.
  - `forgettingRiskLessons` (the "at-risk lesson count" stat) now shares this
    same retention model instead of a flat "no review in 7+ days" cutoff -
    the old cutoff could not distinguish a lesson reviewed 20 times from one
    reviewed twice; both were flagged identically the moment either crossed
    7 days. Its label changed from "درس‌های غیرفعال ۷+ روز" to "درس‌های در
    خطر فراموشی" to match.
  - No network call, no API key, no per-request cost - this was a deliberate
    choice over calling an LLM API, to keep the app's local-first, fully
    offline design intact. A real LLM-backed version (send study data to
    Claude/GPT for generated advice) was discussed and explicitly deferred;
    it would need its own settings screen for a user-supplied API key (never
    hardcoded - see the Firebase-key fix below) and a decision about the
    app's offline guarantee.
- **A cross-lesson time-balance insight**, folded into the same "چیکار کنم؟"
  list rather than a separate card. Retention is about one lesson's own
  history; balance is about whether the last 7 days of actual study time were
  lopsided across lessons - a lesson can have fine retention (reviewed often
  historically, so it decays slowly) while still having been almost entirely
  ignored this week, which retention alone would not catch.
  - `SessionDigest` (the projection `AnalyticsService` reads) now also carries
    `durationSeconds`; `ReviewRepository.getSessionDigests()` selects one more
    column for it. Everything else about the digest - the "load only what
    analytics needs, not full session rows" reasoning - is unchanged.
  - Only fires with at least 20 minutes of *total* recent study time across
    all lessons (not enough signal below that) and only names a lesson whose
    share of that time is 10% or less; the message names both the neglected
    lesson and the one that took most of the time.
  - Never doubles up with a forgetting-based message for the same lesson - a
    lesson with its own retention concern keeps that message; balance only
    ever points at a lesson that is otherwise fine on its own history. One of
    the 3 recommendation slots is reserved for a balance insight when one
    qualifies, so a week full of forgetting-risk lessons does not crowd it
    out - if nothing qualifies for balance, the reserved slot goes back to
    the ranked forgetting list instead of sitting empty.
- **A longest-streak record and a precise week-over-week comparison**,
  alongside the existing current-streak and coarse overall trend stats.
  - "رکورد تداوم" is the longest run of consecutive active days anywhere in
    the 28-day window, shown next to "تداوم مطالعه" (the streak still going
    today) so a broken streak does not erase the personal best from view.
  - "نسبت به هفتهٔ قبل" compares total reviews in the most recent 7 days
    against the 7 before that - a precise number, unlike "روند مرور"'s
    coarser first-half-vs-second-half read of the whole window. Shows "داده
    کافی نیست" under 14 days of history, and is deliberately left null
    (rather than shown as some artificial spike) when the previous week had
    zero reviews and this week has more than zero, since a percent change
    from zero is not a meaningful number.
- **An adaptive-interval option for the review schedule** ("بازه‌های
  تطبیقی" toggle, next to the existing fixed interval fields in the review
  tab's settings panel) - opt-in and off by default, so nothing changes for
  anyone who does not turn it on. Instead of the same fixed day-list for
  every lesson, each lesson's next interval grows from its own review count:
  `interval(n) = 7 * 2^(n-1)` days, capped at 180.
  - This was checked against actual spacing/retrieval-practice research
    (an Australian Education Research Organisation practice guide, and a
    health-professions-education systematic review of 56 studies) rather
    than invented from scratch. The clearest finding across sources: the
    exact number of days between reviews matters far less than the fact
    that a growing gap exists at all. That is the reason the model stays a
    plain geometric sequence instead of a "days until X% retention" curve -
    dressing it up as more precise than that would misrepresent what the
    research actually supports, and a separate paper on learning-analytics
    tools specifically flags overclaiming precision as a pitfall to avoid.
    The toggle's in-app copy says this directly rather than implying a
    scientific guarantee.
  - The first few intervals are shown right on the toggle (e.g. "۷، ۱۴،
    ۲۸، ۵۶ روز و به همین ترتیب ادامه") so "grows automatically" is
    something the user can check, not just a claim to take on faith.
  - `ReviewScheduleService.buildSchedule`/`buildQueue` take a
    `useAdaptiveIntervals` flag; `ReviewSchedulePreferencesService` persists
    it (`review_schedule_adaptive_enabled`, default `false`) the same way
    the fixed interval list already was.

### Fixed

- **Release build could never reach Firebase.** `AndroidManifest.xml`
  declared zero permissions; `INTERNET` existed only in the debug/profile
  manifests. Added `INTERNET`, `ACCESS_NETWORK_STATE`, and
  `MANAGE_EXTERNAL_STORAGE` to the main manifest; added
  `network.client` and `files.user-selected.read-write` to both macOS
  entitlements files, which previously declared only `app-sandbox`.
- **Statistics disagreed with history after a lesson delete.**
  `getPeriodSummary` and `getDailyActivity` checked only
  `review_sessions.deleted_at`, not `lessons.deleted_at`, so a deleted
  lesson's sessions vanished from history and all-time totals but stayed in
  the today/week/month cards, the daily-goal ring, the heatmap, and the
  trend chart. All read paths now go through one shared predicate
  (`ReviewRepository._activeSessions`) that checks both.
- **The review queue was effectively unreachable.** `counts_as_review` was
  hardcoded to `false` in manual entry and CSV import, and `update()` never
  touched the column at all. Manual entry and the import dialog now expose
  a switch for it; `update()` accepts an optional `countsAsReview` and only
  touches the column when the caller actually means to change it; the
  history table's new multi-select lets existing sessions be flagged or
  unflagged in bulk, which is the only way to recover queue membership lost
  to the historical v5/v7 migrations that zeroed the column.
- **The daily-goal ring and duration/date text were unreadable or wrong**
  under RTL. `TextDirection.ltr` forced on mixed Persian/numeral strings
  reordered them (`"ث از 480 دقیقه٠٠"`, a time range showing end before
  start, a duration showing minutes before hours). Replaced with Unicode
  bidi embedding (`ltr()`/`rtl()` in `fa_format.dart`) that pins only the
  run that needs it.
- **Every date was Gregorian** in an otherwise fully Persian interface.
  Added a Jalali calendar (`lib/core/formatting/jalali.dart`) and a
  from-scratch Jalali date picker; history, statistics, exports, and every
  dialog now show Jalali dates.
- **Digits were inconsistent** - Persian-Indic in some places, Western via
  raw interpolation in others, `intl`'s `fa_IR` formatter in a third.
  `fa_format.dart` is now the one place that turns a number, date, or
  duration into text; nothing else should format one inline.
- **History was a `DataTable` inside a `SingleChildScrollView`** - every row
  rebuilt on every rebuild, and the header scrolled away with the body.
  Rewritten as a pinned header over a `ListView.builder`, fed one page at a
  time (`AppViewModel.refreshHistory`), with search, a lesson filter, a
  Jalali date range, and sorting all pushed into SQL (`ReviewRepository.getPage`
  / `countSessions`).
- **`AppViewModel.refresh()` reloaded everything on every mutation**,
  including a full unbounded `getAll()` of the session table. Split into
  `refreshAggregates()` (lessons, stats, heatmap, insights, the review plan)
  and `refreshHistory()` (the visible page only); callers reload only what
  actually changed. Analytics now consumes a two-column `SessionDigest`
  projection instead of full `ReviewSession` rows.
- **The timer repainted the whole review tab once a second.**
  `ActiveReviewViewModel` now publishes elapsed time on a separate
  `ValueNotifier`; only the timer readout subscribes to it, so
  `notifyListeners()` is reserved for state changes that actually change
  which controls are shown.
- **CSV import was one un-transacted `INSERT` per row**, and its parser
  split on newlines before handling quotes, so a quoted field containing a
  newline was torn across two rows. The whole merge is now one transaction
  with a batch per lesson, and the parser scans the document once,
  quote-state included.
- **A shared Firebase project's real API key shipped as a `defaultValue`**
  in `sync_config.dart`. Removed; every value now comes from
  `--dart-define` with no default, so a build that forgets to configure
  Firebase runs local-only instead of silently joining that project.
  Added `firestore.rules` at the repo root, since nothing previously
  declared who is allowed to read or write `users/{uid}/**`.
- **A release APK was always signed with the debug keystore.**
  `android/app/build.gradle.kts` now reads a release signing config from a
  git-ignored `key.properties`, falling back to debug signing only when
  that file is absent.
- **The Linux window title showed the raw package name**
  (`study_review_tracker`) instead of the app's name.
- Nine hardcoded hex colors in the review-plan panel (as low as 2.65:1
  contrast, below WCAG AA) replaced with `ColorScheme` roles.
- ~180 lines of dead code (`_DueReviewQueue`/`_DueReviewRow`, unused after
  an earlier UI change) removed from `review_tab.dart`.
- SQLite now opens with `journal_mode = WAL` and `busy_timeout = 5000`, so a
  transient lock (antivirus, backup software) surfaces as a short wait
  instead of a startup failure, and reads no longer block behind a write.

### Changed

- `home_screen.dart` split from 1,015 lines into the screen itself plus
  `ReviewOverlayController` (overlay window/IPC) and
  `DataActionsController` (import/export/auto-sync), landing at 897 lines -
  short of the report's ≤450 target, noted here rather than left silent.
- The two near-identical wide/narrow menu builders (a duplicated nine-case
  switch each) replaced with one `_MenuEntry` list rendered by both.
- `pubspec.yaml` version bumped from `1.5.10+33` to `1.5.14+34` to match
  `AppConfig.releaseVersion`, which had already read `1.5.14`.
- `analysis_options.yaml` gained `strict-casts`, `unawaited_futures`,
  `prefer_const_constructors`, and `require_trailing_commas`. `strict-casts`
  in particular is unverified - it may surface implicit-cast usages
  elsewhere in the codebase that predate this change.

### Known gaps in this pass

- Nothing in this entry has been compiled, analyzed, or run.
- `home_screen.dart` is 897 lines, not the ≤450 lines the audit targeted.
- Phase 3 items from the audit (local notifications, system tray, adaptive
  review intervals, a feature-first `lib/` reorganization, the
  window-close-during-active-review warning) were not attempted.
- `android/app/google-services.json` holds a real Firebase project's
  client config and is present in this working copy; see the note in
  `README.md` about checking whether it was ever committed to git history
  before `.gitignore` started excluding it.
