# Changelog

Format loosely follows [Keep a Changelog](https://keepachangelog.com/). Dates
are when a change was made in this repository, not necessarily when it
shipped in a release build.

## [1.5.14+34] - Unreleased

Rebuild against `study-review-tracker-audit-v1.5.14.md`, the full desktop
audit of v1.5.14. Nothing in this entry has been compiled or run - there is
no Flutter toolchain in the environment that made these changes. Run
`flutter analyze && flutter test` before trusting any of it.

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
