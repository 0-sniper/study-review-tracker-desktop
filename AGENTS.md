# AGENTS.md — Study Review Tracker

## What this project is and what it is built with

A **desktop** application (not web) for recording and reviewing study sessions. The UI is
**Persian and RTL**, data is kept locally in **SQLite**, and **Firebase** is used only for
optional sync.

**Technology: Flutter desktop (Windows-first), rendered natively — not a web shell.**

- `windows/runner/main.cpp` is a Win32 host that embeds the Flutter engine
  (`FlutterWindow`, `flutter_windows.dll`). This is a native renderer, not a WebView.
- **Not Electron, not Tauri, not Neutralino.** Therefore **playwright does not apply to this
  project** and must not be used to test it. The right tool for UI inspection is `cua-driver`
  (see the visual-testing section).
- The other platforms (`linux/`, `macos/`, `android/`) are at the root, but Windows is the
  primary target.
- Version: `pubspec.yaml` → `1.5.40+60`, constraint `sdk: ">=3.3.0 <4.0.0"`, Flutter stable.

## The real build / run / test commands

```bash
flutter pub get
dart format --output=none .        # what CI gates on
flutter analyze --no-fatal-infos  # exactly what CI runs
flutter test                       # 113 test files, 1184 tests (23 skipped on Linux with pwsh and dotnet, 26 without dotnet, 36 without either; 26 on Windows)
flutter test --coverage
```

To test one file or one specific test (the fastest loop in this project):

```bash
flutter test test/stats_dashboard_test.dart
flutter test test/stats_dashboard_test.dart --plain-name "the numbers band is the window total and nothing else"
```

### Building on this machine **does not work** — do not try it

This machine **has no Visual Studio C++ workload**, so both `flutter build windows --release`
and `flutter run -d windows` fail with:

```
Unable to find suitable Visual Studio toolchain. Please run `flutter doctor` for more details.
flutter doctor  →  [X] Visual Studio - develop Windows apps
```

**The real way to build and run: GitHub Actions.**

```bash
git push origin main
gh workflow run build-windows.yml --ref main -f build_android=false
gh run list --limit 3
```

Each successful build is published as its own release tagged `v<version>-<short-sha>` and
produces `StudyReviewTracker-Windows-x64.zip`. Build for the 1.5.40+60 code: run
`52662870448` (commit `efeccb7`, tag `v1.5.40-60-efeccb7`); a later docs commit rebuilds the
same code under its own tag. The window build job also runs the Flutter test suite on Windows.

- remote: `https://github.com/0-sniper/study-review-tracker-desktop.git` (main branch `main`);
  public since 2026-12-22 so the anonymous in-app updater can read its releases.
- `ci.yml` runs on every push to `main` (format + analyze + test + coverage) and has a separate
  assertion for Android permissions.
- `build-windows.yml` runs on every push to `main`, on version tags, and on manual dispatch.

### Current source location on this machine

- The source is kept at `C:\Users\Administrator\Desktop\New folder\analysis\study-review-tracker-source`
  and has `.git`. Version `1.5.31+51` / commit `46c4f16`.
- The local folder `%TEMP%\opencode\srt-desktop` was a working copy and is **temporary**; it is
  not the source of truth.
- `build/` and `.dart_tool/` are not kept in the source; `flutter pub get` recreates them.
  After a local change, run `flutter pub get` before `flutter test`.

## Installed version and real data locations

- Active install on this machine: `D:\software\Study\StudyReviewTracker.exe`
  (the release bundle contains `flutter_windows.dll`, the plugins, and a `data/` folder).
  SHA-256 of `v1.5.31-51-808f9e1`:
  `1CD5F729C5390BBD39D66DC6671A805BF7A8360D80757047B4E86A6C66FDED0F`
  (asset size: `23313968` bytes). To verify that the installed exe matches this source, compare
  that hash with `Get-FileHash -LiteralPath $exe -Algorithm SHA256`.
- The user's live database:
  `C:\Users\Administrator\AppData\Roaming\Study Review Tracker\Study Review Tracker\study_tracker.db`
  (file name and schema version come from `AppConfig`: `study_tracker.db`, `dbVersion = 11`; the
  path comes from `getAppDatabasePath`, not from beside the exe).
- The window title is set from Dart (`main.dart:136` → «ردیاب مرور مطالعه») and overrides
  `L"Study Review Tracker"` in `main.cpp`. When searching for the window, search by the Persian
  string, not the English one.

## Conventions extracted from the existing code

1. **The analyzer does not type-check the whole codebase.** That is why
   `test/entry_points_compile_test.dart` exists: it imports every entry point. **Every new
   widget/service file that is an entry point must be added to that test's import list**, or its
   failure stays hidden until the first real build.
2. **`analysis_options.yaml` is strict**: `strict-casts: true`, and the enabled lints
   `unawaited_futures`, `prefer_const_constructors`, `prefer_const_constructors_in_immutables`,
   `require_trailing_commas`. So trailing commas and `const` are mandatory.
   `analysis_options` excludes `build/`, `windows/`, `macos/`, `linux/`, `android/`, `web/` —
   native code there is **never** covered by analyze.
3. **Semantics is part of the UI, not decoration.** Every clickable control has `Semantics` and
   can be targeted from the accessibility tree (next section). When adding a new control, give
   it a meaningful Persian label; the dashboard tests depend on visible text.
4. **Persian digits**: every displayed number comes from `core/formatting/fa_format.dart`. Tests
   check that Latin digits do not leak. Calendar and months are **Jalali**
   (`core/formatting/jalali.dart`).
5. **Stats always count every active session**, regardless of `counts_as_review`. That column
   only decides whether a session enters the review queue (the cards, heatmap, and trend chart
   are independent of it).
6. **Stats queries use the shared precondition `ReviewRepository._activeSessions`**, which
   checks both `review_sessions.deleted_at` and `lessons.deleted_at`. Every new stats query
   must use it, or deleting a lesson will again leak out of the cards/heatmap and out of the
   history.
7. **The day boundary is the local calendar**, not UTC (Iran's 3:30+ offset shifts days). The
   week starts on **Saturday** (`startOfIranianWeek`).
8. **Every schema change needs a migration and a bump of `AppConfig.dbVersion`.**
9. Timer: the database stores **wall-clock** time (not Stopwatch). This is an open product
   decision.
10. The timer overlay window (`lib/features/review/windows/review_overlay.dart`) is a **separate frameless
    window** that appears only during an active review flow; normally the app has one window.
11. `core.autocrlf=true` and the files are **mixed** (some CRLF, some LF).
    **Preserve each file's line endings exactly as they are.** Every commit must have an English
    subject message that explains *why*, not just *what*.

## How visual UI testing is done

There are two separate paths. There are **no** golden/screenshot tests in the project
(no `matchesGoldenFile` in any of the 63 test files); if you want to add one, ask first.

### A) Widget tests (fast, without running the app)

The dominant pattern in `test/stats_dashboard_test.dart`: `testWidgets` + `pumpWidget` with
`StatisticsTab`/`HomeScreen` and fixed data, then checking for the absence of overflow errors
at specific logical sizes (1080×2250, 1280×800, 1366×720 and 125%/150% scaling). This path
really measures layout and must be run before any visual change.

The same file pins **Windows accessibility text scaling** (not DPI) at 150% and 200% in the
`Windows text scaling` group. The convention behind it: any box whose height must hold text is
measured at the current `TextScaler`, never fixed - `LessonRadarChart.contentHeightOf`,
`_LessonTable.contentHeightOf` and `HudBar.heightFor` are the measured owners on the statistics
page. A new fixed-height box around scaled text will clip the moment the scaler moves past 1.0.

### B) Inspecting the real app with cua-driver (optional, for eyeball verification)

```text
list_windows              → StudyReviewTracker.exe  pid=13476  window_id=4523952
                            title: «ردیاب مرور مطالعه»
get_window_state(pid, window_id) → screenshot + UIA tree
```

**The accessibility tree is rich, but not for the charts.** Keep this explicit:

- **22 to 24 indexed elements** are returned (depending on the scrolled region). Every Button,
  range filter, navigation button, and the bottom bar has `actions=[invoke]` and can be
  **clicked via `element_token`**. This is the **preferred** rung.
- The whole page content sits under **one big Group**; the tree is shallow and element order is
  not always the visual order.
- **Inside the charts there is no element at all.** The heatmap, the hourly chart, and the
  forecast chart are each just a `Group` with a run-together accessibility name, and the axis
  labels come back as a single `Text` (for example «۰ ۲۵ ۵۰ میانگین ۴ ۰ ۳ ۶ ۹ ۱۲ ۱۵ ۱۸ ۲۱…»).
  Neither the bars nor the heatmap cells are targetable.
- **Practical consequence:** to hover a bar, click a heatmap cell, or do any interaction inside
  a chart you **need pixel coordinates** (`click` with `x`/`y` on that same capture). Use
  `element_token` only for real controls.
- The screenshot is taken on the physical surface and its coordinates are window coordinates,
  not screen coordinates.
- **Hover works with a real mouse and is not guaranteed with a click.** `Tooltip`s have
  `waitDuration: 250ms`; clicking a bar may not show a tooltip at all because the mouse is only
  over it for an instant. *Move* the mouse (`move_cursor`).

### Fixed cua-driver rules on this project

Installed version `cua-driver 0.32.0` (path
`C:\Users\Administrator\AppData\Local\Programs\Cua\cua-driver\bin\cua-driver.exe`).
These rules are **empirical and verified on this app**, not guesses:

1. **`session` on every call, or on none.** The parameter is *call-scoped*: "if a later call
   omits it, that call uses the authenticated transport's implicit session instead".
   If you take the capture with a label and send the action without a label, you get the error
   `No current snapshot for this window contains a screenshot owned by this session`, and this
   error **is not a bug** — there is no open or closed issue about it in `trycua/cua`.
   Practical default: pass no `session` at all.
2. **Take a fresh `get_window_state` before every action.** `element_token` is invalidated by a
   re-snapshot (`invalidated_snapshot_ids` / `stale_element_token`).
3. **A pixel action only works where the window is actually visible at that point.** If the
   window is behind another window, `background_unavailable` comes back with the reason
   `occluded by another window`. So pixel work requires the app window to be visible.
   **Important note:** on this Flutter app, `delivery_mode:"background"` click/input
   (PostMessage/WM_*) does **not route** into Flutter content and is a no-op (it claims
   "success" but the UI does not change). For real interaction with Flutter content, always use
   `delivery_mode:"foreground"` (SendInput) or `element_token` (UIA Invoke).
4. **`scroll` is a no-op on this window.** The `WM_VSCROLL`/`SB_LINEDOWN`/`SB_PAGEDOWN`
   messages are sent and the tool **returns success**, but Flutter does not see them and the
   page does not move. The working way: `drag` on the scrollbar thumb at `x ≈ 7` (the window's
   left edge). This way is **unconfirmed** in the official docs and is empirical only.
5. **The mouse wheel is refused in background for this window.** The window class is
   `FLUTTER_RUNNER_WIN32_WINDOW` and the driver requests foreground for `mouse_scroll`. Since
   the user does not allow foreground, choose the path without pixels.
6. **`modifier` with `delivery_mode:"background"` is ignored on Windows.**
7. **Coordinates = the pixels of that same PNG.** The screenshot is capped at a 1568px long
   edge, and the click coordinate space **is** the image space; send the same numbers you see in
   the image.
8. **`verify_state` is for proof, not for claims.** An `unknown` output is not success.
9. **Recording/replay is only evidence.** `element_token` actions are **not** replayed; only
   pixels and keyboard are. So recording is not a solution for an unstable target.

### Known limitations of this app with cua-driver

- **There is no Flutter guidance in `trycua/cua` docs or issues**, and the string
  `FLUTTER_RUNNER` is not even in the binary. From the driver's point of view the app is
  "undocumented territory".
- Background click/interaction on the tab buttons sometimes `timeout`s; prefer `element_token`,
  and if that fails, ask the user to open the tab by hand.
- **The docs on disk are four versions behind the binary** (0.28.2 vs 0.32.0). If a flag is not
  in the docs but is in the tool schema, **the tool schema is the reference**. Docs location:
  `C:\Users\Administrator\.cua-driver\skills\cua-driver\`, which is junction-exposed from
  `.agents\skills\cua-driver\` (one copy, not two).

### Practical warning: active review session

If the **review** tab shows an active session (a running timer), **do not send any click or drag
to the app** — a click may record a quality rating or save/close the session and change the
user's real data. Until the user confirms the session is closed, only read with
`get_window_state`.

### If the app crashes

A black window with an empty tree means the process is dead, not that the accessibility tree is
broken. Evidence from the Event Log:

```powershell
Get-WinEvent -FilterHashtable @{LogName='Application'; StartTime=(Get-Date).AddMinutes(-30)} |
  Where-Object { $_.Message -match 'StudyReviewTracker' } |
  Select-Object -First 4 TimeCreated, Id, Message
```

It was seen once on version `1.5.31.51` (commit `36f2050`):
`Application Error 1000`, module `flutter_windows.dll`, `exception code 0xc0000005`
(ACCESS_VIOLATION) at offset `0x8fe1c1`, and two seconds later `0xc000041d` at the same offset.
**It did not reproduce** — after a restart, 25 seconds idle, several accessibility-tree walks,
and the same click + scroll sequence on the chart, the app stayed healthy. So the cause is
unknown and the project code cannot confirm it; if you see it again, first grab this Event Log
and point to the source. SQLite data stays intact through such a crash.

## What must not be touched

- **The user's data.** The `study_tracker.db` file in `%APPDATA%` belongs to the real user. Do
  not write any reset/cleanup script or test that rewrites it; build a temporary database for
  tests (the existing pattern in `app_database_test.dart`).
- **`windows/`, `linux/`, `macos/`, `android/`** — they are excluded from the analyzer and no
  native toolchain exists on this machine, so their compile errors do not leak until CI. Touch
  them with caution.
- **The `ci.yml` workflow**: do not remove or neutralize the assertion about
  `INTERNET`; cloud sync depends on it. `MANAGE_EXTERNAL_STORAGE` was retired
  with the auto-import path and must not be reintroduced for a feature that
  does not read outside the app sandbox.
- **Line endings** — because they are mixed, a global conversion (e.g., normalizing everything
  to LF or CRLF) is forbidden.
- **High-risk performance refactors** until a "same output as before" test is written: full
  scan, `O(n²)`, paginated queries, the timer's wall-clock storage, overlay IPC, search
  debounce.
- **The three-dot menu** must not be removed and **relative dates** («۳ روز پیش») must not be
  added — both are explicit user decisions.
- **The month/forecast blue** — `ChartColors.monthBlue`/`monthBlueDark` on the month bars and
  on the forecast chart's history (columns, marks, now anchor, the ring around it) is an explicit user
  decision: they were shown a teal unification and chose the blue instead. Do not "unify" it
  to teal or any other hue; `ChartColors.monthBlueFor(brightness)` is the one owner of the
  light/dark choice.
- **Existing `Semantics`** must not be removed for "tidying" or shortening; the accessibility
  tree is this project's only automated visual-test surface.
- CRLF/LF lines and topical commit messages: follow item 11.

## UI issues (fix history)

**Open issues: none.** These were confirmed on `v1.5.31-51-808f9e1` with visual inspection and
measurement probes, and all were fixed later (fixes are committed: #1 in `c4aaa2e`, #2–#5 in
`46c4f16`, #6/#7 in `b0045c3`):

1. **HUD ring-to-sentence gap** — fixed in `c4aaa2e` (`Expanded` → `Flexible(fit:
   FlexFit.loose)` + a `Spacer()` after the ring; the ring hugs the sentence it measures).
2. **Radar vs. table card height mismatch** in `_ChartPair` — fixed in this batch: a computed
   shared height (`LessonRadarChart.contentHeightOf(context)` + `_Card.verticalPadding` handed
   to `_ChartPair.fixedHeightOf` — a builder that receives the pair's real width, see #8 — with
   `SizedBox` + `Row(stretch)`; the table pins its total row to
   the card bottom with a `Spacer`) and the radar's chip strip is now single-line and
   horizontally scrollable so the height cannot grow with the lesson count. `IntrinsicHeight`
   is still not an option (the charts measure themselves with a `LayoutBuilder`).
3. **Selected-lesson highlight in the sidebar** — fixed in this batch with the product decision
   "review tab only": `LessonSidebar.selectionActive` plus `home_screen` passing `index == 0`
   via `ListenableBuilder(listenable: _tabController)`; on statistics/history there is no tint
   and no accent color. (The `ListTile` layer also sits inside a `Material(type: transparency)`
   so the ink shows over the tint.)
4. **Blue month bars** — reverted, by explicit user decision: the teal unification of this
   batch was compared against the blue and rejected ("the blue was better"), so `_MonthRow`
   draws `ChartColors.monthBlue` (royal blue on light, `monthBlueDark` on dark, chosen once via
   `ChartColors.monthBlueFor`), and the forecast chart's history — columns, the «امروز» mark,
   the scrub dot, the now anchor and the ring drawn once around it — draws the same blue; today stays
   `amber`.
   Pinned by `test/period_charts_test.dart` and `test/forecast_fan_chart_test.dart`; see "what
   must not be touched".
5. **Duration display rounding** — fixed in this batch: `faDurationTotal`/`faDurationTotalPlain`
   return the sum of what the rows print (each part rounded first, seconds dropped from an hour
   up). Three places on the page (the total-study-time card, the table's total row, and the
   radar header) read from the same function, so `۴س۳۰د + ۲س۵۰د + ۱س۵۲د + ۱س` stands beside
   `۱۰س ۱۲د`. `faDuration` is untouched for the other surfaces (HUD, cards, tooltips).
6. **Heatmap accessibility label** — fixed in `b0045c3` (the label is measured to the visible
   window).
7. **Double/triple labels in the screen reader** — fixed in `b0045c3` (`excludeSemantics: true`
   in `range_selector.dart`, `chart_chip.dart`, `nav_pill.dart`, and
   `desktop_glass_navigation_pill.dart`; each control is read once).
8. **Windows text scaling at 150%/200%** (found later, on the same install) — six columns
   clipped at double text: the radar and the lesson table in the pair, the HUD bar, the hourly
   header, the weekly plot, and the sparkline's endpoint dates. Fixed with the measured-height
   convention above (`contentHeightOf`/`heightFor`; the pair's height is computed inside
   `_ChartPair` against its real width — the page sits beside a 300px sidebar, so the window
   width is not the card budget), wrapping headers, a scale-down value label, and ellipsized
   dates. Pinned at 1.5 and 2.0 by the `Windows text scaling` group (in this batch's working
   tree).

**Checked and healthy (not bugs):** weekly bars are centered (a probe across widths 700 to 1920
showed deviation of exactly `0.0px` and no overflow); the Jalali month, the heatmap footer, the
goal chip outside the forecast chart, the dashed average line, and the percentage shares
(largest-remainder) are all correct.

## Unknowns

- Real-world speed and behavior of sync against a real Firebase server is untested (no real
  key/credentials in the archive).
- Performance of `linux/`, `macos/`, and the Android path has not been examined in this
  environment.
- Digital-signature validity of the builds is unverified; `ARTIFACT_SIGNING_ENABLED` is `false`
  and builds are **unsigned**.

## Resolved user decisions (no longer unknowns)

- **The review queue keeps favoring overdue items in running mode** (2026-10-23):
  the behavior in `review_tab.dart` is the product decision; do not re-rank it toward a
  FIFO/insertion order because a test or report finds it surprising. It is overdue-debt
  by design. The calibrated risk order (`lib/features/review/services/queue_risk_order.dart`) does not
  weaken this: the due class is its first key and risk only breaks ties inside it, so an
  overdue item still precedes anything due today, however close it is to forgetting.
- **Path A (true semantic search) is closed** (2026-10-23): the stats report in AI.md §2.2
  stays as research history; `fa_search.dart` normalization-only search (Path D) is the
  final shipped state. Do not resurrect the ONNX/tflite path without a fresh explicit
  request.
