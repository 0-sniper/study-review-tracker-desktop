# Changelog

Format loosely follows [Keep a Changelog](https://keepachangelog.com/). Dates
are when a change was made in this repository, not necessarily when it
shipped in a release build.

## [Unreleased] - statistics dashboard rebuild

### Fixed

- **The heatmap rendered an empty grid** - a day's share of the busiest day
  was computed in minutes and then divided by a busiest figure held in
  seconds, so every cell scored 1/60th of its real weight, fell below the
  first threshold and painted as an untouched day. A full study week looked
  identical to an empty one. Both sides are in seconds now, the lowest step
  is visibly above the empty fill, and the busiest day prints its minutes.
- **Charts were cropped or padded to a fixed 320px** - the hourly chart was
  cut off mid-axis because its own header, page chips and plot need more than
  the constant, while the heatmap sat above ~100px of dead space. Cards now
  take their natural height, and the tests scroll every band into view
  because slivers below the fold are never laid out otherwise - which is why
  the clipping reached a release build with a green suite.
- **Duplicate chart titles** - the cards printed «ساعات مطالعه» above a chart
  that already printed «ساعات مطالعه در روز». Cards no longer carry a title;
  each chart owns its own.
- **Ragged number tiles** - the bento was a `Wrap`, so tiles in one row had
  different heights and the short ones looked padded. Rows are laid out
  explicitly now and tiles in a row share the tallest one's height.
- **Forecast fan read effort backwards** - the history was a *cumulative*
  line, so a 241-minute day only showed up as a steep slope while a
  120-minute day drawn higher on the page looked like more study. The
  history is now one column per day at that day's own minutes, and the fan
  plus the goal line share the same per-day scale. The goal line was a
  3-day total drawn against per-day data, so it could never line up with
  anything; it is the daily goal now, with a dot marking the days that
  cleared it. Scrubbing a day reports that day's minutes and review count
  instead of a running total.
- **Heatmap was scoped by the range selector** - a 7-day window could only
  ever fill 7 of the 28 cells. It is always the last 4 weeks now, fed by
  the 90-day activity query and labelled «۴ هفتهٔ اخیر، مستقل از بازه».
  Cells are capped at 44px and centred so a wide card no longer stretches
  them past the card height, and the screen-reader summary counts the
  painted 28 days rather than the feed length.
- **Pinned band headers were see-through** - the fade meant content showed
  through a pinned header. They are opaque now, and each band is a
  `SliverMainAxisGroup` so a header can only ever be pinned over its own
  band.

### Changed

- **The today hero card is gone** - it repeated the HUD's running total,
  goal and review count at three times the size, and the «شروع اولین مرور
  امروز» button stretched the band it lived in. Today and the goal are read
  off the HUD; the band list starts at the rhythms.
- **The lesson time radar is back** in place of the stacked share bar, which
  left most of its card empty. The lesson table beside it keeps the two
  columns the radar carried (سهم, آخرین مرور) under a labelled header row.
- **The توزیع band is last on the page** - it is the drill-down, and it was
  pushing the numbers band below the fold.
- Minutes are formatted in minutes everywhere they are read against a
  daily goal (`۶۲ از ۲۵۰ دقیقه`), never as `۳۷۲۰ث`; new `faMinutes`.
- Range labels name their own window (`۷ روز اخیر` … `کل دوره`), tile labels
  follow one set of words (`رکورد ۹۰ روز اخیر`, `تداوم ۹۰روزه`, `اکنون`),
  and the footnote says plainly which numbers follow the selector.
- The HUD carries three facts (streak record, best hour, at-risk) instead of
  four.
- The `·` separator is one shared constant (`kMiddleDot`) instead of a
  literal in eleven files.
- Card padding and title spacing tightened so the bands give back the
  vertical space the charts need.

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
- **Type scale** for the page - one scale from 44px hero to 11px axis
  ticks, so seventeen elements stop sharing a single visual voice.
- **Minutes inside heatmap cells** on the busiest days, so a light day reads
  as a number and not only as a tint.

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
  the same axis, plus the daily-goal reference line and weekday letters on
  the x-axis; its instructional caption is gone (the axis labels the axis).
- `dailyActivity` now loads 90 days (one indexed query) so the 3-month
  window and the month-to-date comparison have history behind them, and it
  is bucketed against the view model's clock rather than the wall clock.
- Tile accents come from an explicit `StatRole` instead of matching Persian
  substrings in the label - renaming a tile can no longer silently change
  its colour.

### Removed

- The pulse strip, the standalone «today» period tile, the duplicated streak
  tile, the scope-less «ن نسبت به هفتهٔ قبل» tile, the fan's teaching
  caption, and the big «تمرکز امروز» hero card. No data was dropped: the
  streak now rides the HUD record's caption, the week-over-week delta moved
  onto the week card, and today's total and goal live in the HUD.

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

## [1.5.14+34] - Unreleased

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
