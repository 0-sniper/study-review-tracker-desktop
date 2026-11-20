# AI Enhancement Plan — Study Review Tracker

## Current State (v1.5.31)

The app already contains **two AI-adjacent systems**:

| System | File | Approach | Limitation |
|--------|------|----------|------------|
| **FSRS scheduler** | `lib/services/fsrs.dart`, `lib/services/adaptive_memory_service.dart` | FSRS-6 (21 parameters, trainable decay) with per-user calibration; legacy pseudo-SM-2 fallback | Personalization needs 48 informative graded reviews and a verified holdout |
| **AnalyticsService** | `lib/services/analytics_service.dart` | FSRS replay when graded history exists; Ebbinghaus exponential-decay fallback | Per-lesson models answer to the same 48-review floor, so most lessons run the aggregate model |

**Data available for ML/AI:**
- `ReviewSession`: `lessonId`, `startTime`, `endTime`, `durationSeconds`, `countsAsReview`, `quality` (0=forgot, 1=normal, 2=easy, 3=hard), `reviewRound`, `notes`
- `Lesson`: `name`, `category`, `description`
- `DailyActivity`: 90-day series of `reviewCount`, `totalSeconds` per day
- `SessionDigest`: `lessonId`, `startedAt`, `durationSeconds`
- `AnalyticsInsights`: `forgettingRiskLessons`, `recommendations`, `efficiencyTrend`, `studyStreakDays`, `learningVelocity`

---

## ✅ Phase 1: Core Algorithm Upgrades — **IMPLEMENTED**

### 1.1 FSRS (Free Spaced Repetition Scheduler) Integration ✅
**Files created/modified:**
- `lib/services/fsrs.dart` — Pure Dart port of FSRS-6 (~330 lines); `FSRSParameters.legacyFsrs5()` keeps the old curve for comparison
- `lib/services/adaptive_memory_service.dart` — Updated to use FSRS when available, falls back to legacy pseudo-SM-2
- `lib/services/smart_recommender.dart` — Uses FSRS for due-soon signals

**Key features:**
- Models **stability (S)** and **difficulty (D)** separately (FSRS-6, 21 parameters)
- FSRS-6's two new slots: `w19` (the same-day stability exponent) and `w20` (a **trainable forgetting-curve decay**, 0.1-0.8)
- Parameters optimized on 100M+ real reviews (public dataset)
- Predicts recall probability: `R(t,S) = (1 + factor·t/S)^(-w20)` with `factor = 0.9^(-1/w20) - 1`, so `R = 0.9` at `t = S` for every decay; `t` = days since review
- Updates S, D after each review based on grade (Again/Hard/Good/Easy)
- **Zero external dependencies** — pure Dart
- Falls back gracefully to legacy pseudo-SM-2 when quality ratings insufficient

### 1.0 Per-user FSRS calibration ✅
**File:** `lib/services/fsrs_optimizer.dart` (new)

FSRS shipped with the published parameter list — a fit to a public corpus, i.e.
one average learner — so every user's intervals, retention estimates and
"at risk" warnings came from the same population average. The app stores the
one thing needed to do better: the recall grades the user recorded, with real
timestamps.

- **Fit:** bounded coordinate descent (coarse scan + golden-section) on the
  log-loss of predicted recall against recorded recall, over at most 19 of the
  21 FSRS-6 weights: the fifteen support-ordered shape/stability terms the
  FSRS-5 fit already used, then `w20` (the trainable decay) and `w19` (the
  same-day exponent), plus `w1`/`w15` only when the training history holds
  enough Hard grades. `w17`/`w18` (same-day — carry no curve information) stay
  published. The two new slots come last so a thin history fits exactly the
  dimensions it fitted before the port.
- **Bounds for the new slots:** `w20` is searched over the published 0.1-0.8
  range and `w19` over 0.01-0.5. Both are absolute, not a multiple of the
  default: `w20`'s default (0.1542) sits near the floor of its range, so a
  multiplicative region could never reach the decays real learners show.
- **Trust region:** every parameter is searched inside 0.1×–4× (initial
  stabilities) or 0.5×–2× (shape parameters) of its published value, with the
  S0 values kept monotone in grade.
- **Gate:** a fit is accepted only if it beats the model it would replace on
  the most recent reviews it did not train on, by at least **2% on both
  log-loss and Brier**, and only if that held-out window contains at least 2
  forgets and 6 recalls (8 reviews minimum; the 33% tail is 16 reviews at the
  48-review floor) — a window of easy recalls scores near zero for any
  parameter set and would "verify" noise. Otherwise that fallback stays: the
  published parameters for the aggregate fit, the aggregate fit for a lesson.
  The same 2% is the card's display threshold, so the scheduler never runs a
  fit the card refuses to call a measurable win.
- **Activation floor:** 48 informative graded reviews (a whole-day gap behind
  them); the older tail trains the search and the most recent tail verifies it.
  Thin histories keep the defaults, which is the honest answer rather than a
  fit nobody can verify.
- **Wiring:** `AppViewModel` refits when the graded history changes (memoized
  by a digest of the grades), and the resulting per-lesson models drive the
  review queue, the analytics pass, and the recommender from the same source,
  so warnings and due dates cannot disagree. A lesson owns a curve only when
  its own held-out window beats the aggregate fallback it would otherwise run
  by the same 2% bar — not merely the population average that fallback may
  already have beaten.
- **Measured (simulated, 2026-11-07):** the shipped 48/8/2/6 gate keeps the
  published parameters for all three simulated learners in
  `tool/fsrs_calibration_backtest.dart`. The average and durable learners
  reach 78 informative reviews but no held-out window holds both a forget and
  a recall (47 recalled / 0 forgotten); the fast forgetter reaches 136
  informative reviews and a 45-review holdout (38 recalled / 7 forgotten) and
  moves 15 parameters, but misses the 2% improvement on both penalties, so the
  gate refuses it. That is the refusal path working as specified - a real
  history export is still required to demonstrate a calibration win.
- **Run it:** `dart run tool/fsrs_calibration_backtest.dart` (simulated
  learners) or `... <history.json>` (a real export). Read-only.

### 1.2 Burnout / Boredom Risk Model ✅
**File:** `lib/services/burnout_predictor.dart` (new)

**Signals implemented:**
| Signal | Source | Interpretation |
|--------|--------|----------------|
| `streakBreakCount` | `studyStreakDays` vs `longestStreakDays` | Frequent breaks = burnout risk |
| `efficiencyTrend` | `AnalyticsInsights.efficiencyTrend` | Declining = loss of momentum |
| `weekOverWeekChange` | `AnalyticsInsights.weekOverWeekReviewChangePercent` | Negative = disengagement |
| `sessionDurationVariance` | `SessionDigest.durationSeconds`, ordered deterministically and excluding rows explicitly marked as a synthetic queue check-off (`SessionSource.quick`) | High variance = inconsistent habit |
| `zeroDayRatio` | `DailyActivity` gaps | Too many zero days = fading habit |
| `goalAdherence` | Daily goal vs actual | Missed goals = demotivation risk |

**Output:** `BurnoutRisk { level: Low/Medium/High, factors: [], score: 0-1, recommendedAction: String, details: {} }`

**Integration:** Added to `AnalyticsInsights.burnoutRisk` and shown in the HUD as a likelihood (`احتمال فرسودگی`), not a verdict. The weights are hand-authored: no burnout-labelled outcome has been used to fit or validate them. See `AI_ARCHITECTURE.md` and `CURRENT_CAPABILITIES.md` for the current statement of what is and is not measured.

### 1.3 Smart "What to Study Next" Ranker ✅
**File:** `lib/services/smart_recommender.dart` (new)

**Multi-signal ranking (composite score):**
```
score = w1*retentionUrgency + w2*balanceNeglect + w3*dueSoon + w4*streakContinuity
```

**Persona-based weights:**
| Persona | Weights |
|---------|---------|
| `ConsistencySeeker` | retention=0.30, due=0.35, streak=0.20, balance=0.15 |
| `GoalOriented` | due=0.45, retention=0.30, balance=0.15, streak=0.10 |
| `CatchUp` | retention=0.45, balance=0.25, due=0.20, streak=0.10 |
| `Balanced` (default) | retention=0.35, due=0.30, balance=0.20, streak=0.15 |

**Signals computed:**
1. **Retention urgency** — from `AnalyticsService` forgetting risk
2. **Balance neglect** — from `AnalyticsService` balance recommendations
3. **Due soon** — from FSRS/AdaptiveMemoryService intervals
4. **Streak continuity** — lessons studied during current streak
5. (The former "goal alignment" placeholder is gone: it was never implemented, and the ranking's fifth weight is not a signal the app can compute.)

**Output:** `SmartRecommendation { lesson, score, signals, primaryReason, explanation (Persian), confidence }`

**Integration:** Added to `AnalyticsInsights.smartRecommendations` field

### 1.4 -2. Insight Generator — shipped for real (2026-10-21)
**File:** `lib/services/insight_generator.dart` + `test/insight_generator_test.dart`.
The earlier ✅ below was aspirational - the file did not exist until Phase 4.
What shipped is the **deterministic** weekly report (no LLM): three decisive
Persian lines composed order-priority style — one `focus`, one `risk`, one
`action` — plus a zero-time week that renders nothing instead of a set of
headings. `lib/widgets/stats/weekly_report_card.dart` renders the card under
the pattern card on the statistics page (collapsible; the week range footer
stays visible collapsed). Selection rules actually implemented:

- **Focus** = week total (from `stats.thisWeek`, the same `PeriodSummary` the
  numbers band prints), the window-wide peak hour, and goal adherence as a
  share of minutes actually elapsed in the week so far.
- **Risk** («دشمن اصلی هفته») = one priority order: an anomaly dated inside
  the current week, else the top forgetting-risk recommendation, else an
  elevated burnout signal. No winner → no risk line.
- **Action** = when burnout is elevated, burnout's own recommended action
  speaks (the smart ranking cannot tell a disengaging reader to study
  more); otherwise the top `smartRecommendations` explanation - an empty
  list produces no action line.
- All digits Persian via `fa_format`; a Latin digit in a line is a bug,
  pinned by tests.

**Template-based Persian summaries:**
- **Weekly summary:** Total time, sessions, goal adherence, top lesson, streak, trend, week-over-week change, top recommendation
- **Monthly summary:** Total time, velocity, consistency, peak hour, top 3 lessons, forgetting risk, longest streak
- **Lesson detail:** Total time, reviews, streaks, retention estimate, next interval
- **Recommendation explanations:** Ready-to-show Persian sentences

---

## 🔄 Phase 2: LLM-Enhanced Features (Optional, Requires API Key)

### 2.1 LLM-Polished Summaries
- Template-based (current) → fast, offline, zero cost
- Optional: LLM polish via local model (Gemma-2B/Phi-3-mini via `llama.cpp` Dart FFI) or cloud API

### 2.2 Semantic Search over Lessons + Notes

**✅ Shipped (2026-10-18): Path D — normalization-only search** (rationale in the spike below)

- `lib/core/text/fa_search.dart` — one folding table shared by Dart and its SQL
  projection (`faSearchSql`), so the two sides cannot drift: Arabic letter variants
  (ي→ی, ك→ک, …), combining marks, both digit families → ASCII, and joiners/separators
  (ZWNJ, space, dash family, tatweel) removed. «اکسیداسیون» / «اكسيداسيون»,
  «زیست‌شناسی» / «زیست شناسی», «فصل ۵» / «فصل 5» all collapse to one form.
- History search now matches note, lesson name, category and description with
  `instr(lower(…), lower(?))`; `%` and `_` are literal (LIKE treated them as wildcards).
- Tests: `test/fa_search_test.dart` (incl. Dart↔SQL folding agreement over real-style
  names) + a search group in `test/review_repository_test.dart`.

**CLOSED (2026-10-23): Path A is not pursued.** The feasibility report below stays as
the research record only; normalization-only search (Path D, shipped above) is the final
state of search in this app.
- Embedding: `sentence-transformers/paraphrase-multilingual-MiniLM-L12-v2` (384-dim) via its
  own int8 ONNX export (~118 MB, ships in the same HF repo — no conversion step) run through
  `flutter_onnxruntime` 1.9.0 (declares Windows, maintained, ORT 1.28.3 fetched from the
  official release at build time, offline at runtime). **Not tflite_flutter** — 0.12.1
  declares Windows but ships no Windows binary and presumes a hand-built
  `libtensorflowlite_c-win.dll` with a history of symbol-lookup failures.
- Tokenizer: the model is SentencePiece **Unigram** (XLM-R-style, 250k vocab, Precompiled
  normalizer + Metaspace), **not WordPiece** as the 2026-10-18 table assumed. Candidate:
  `dart_sentencepiece_tokenizer` (pure Dart, HF tokenizer.json pipelines) — must pass a
  tokenizer.json round-trip test on this exact model first.
- Index: brute-force cosine in memory (tens of lessons — no HNSW/vec0 infrastructure)
- Query: "شیمی آکسیداسیون" → finds "شیمی سازمانیک - اکسایش" (synonyms, which D cannot do)
- Still needs a real Windows CI build to verify: the plugin's link/runtime on our Flutter,
  the tokenizer round-trip, and measured load + per-embedding latency and bundle size.

---

## 🔄 Phase 3: Advanced Analytics (Local ML)

### 3.1 Anomaly Detection in Study Patterns ✅ (2026-10-20)
**File:** `lib/services/anomaly_detector.dart` (pure Dart) + pinned behavior in
`test/anomaly_detector_test.dart`, wiring in `test/ai_wiring_test.dart`,
surface: `AnalyticsInsights.studyAnomalies` (see the window on the statistics
page when built).

- Isolation Forest (pure Dart, seeded, deterministic) over per-day feature
  vectors `[minutes, gapDays, hourSpread, weekendFlag]` scores the days; the
  published entries are rule-driven and the forest attaches the score:
  >=2.5x baseline minutes -> «مطالعهٔ غیرمعمول طولانی», a session that starts
  before the 6 am cutoff -> «مطالعه در ساعت نامتعارف», and abruptly below
  baseline after a full 7-day streak -> «افت ناگهانی پس از یک رشتهٔ پیوسته».
  A forest flag alone is never reported: every published entry carries its
  Persian reason, so the UI can never show an unexplained day.
- Guards: needs at least a two-week history to deserve its opinion; at most
  five anomalies per pass; too-thin histories return an empty list.

### 3.2 Study Persona Clustering ✅ (2026-10-20)
**File:** `lib/services/study_archetype_service.dart` (pure Dart) +
`test/study_archetype_test.dart`, surface: `AnalyticsInsights.studyArchetype`.

- K-means (k=4, seeded k-means++, z-standardized per-day vectors
  `[minutes, gapToPrevActive, hourSpread, weekendFlag]`) labels each cluster
  by human-scale rules and the majority-cluster determines the archetype:
  «شتابان» (sprinter), «استوار» (marathoner), «جنگاور آخر هفته» (weekend),
  «عادتی» (habitual). The name deliberately differs from the user-chosen
  `StudyPersona` setting in `smart_recommender.dart` — one is a measurement,
  the other a preference.
- Iranian weekend: Thursday + Friday. Guards: span < 14 days, fewer than four
  active days, or a zero-minute window returns null instead of a guess.

### 3.3 Completion Time Prediction ✅ (2026-10-20)
**File:** `lib/services/completion_predictor.dart` (pure Dart) +
`test/completion_predictor_test.dart`. Not wired into `AnalyticsInsights`
deliberately: the question ("how many more days to finish round 5 of this
lesson?") is per-lesson and query-shaped, so the UI answers it by calling the
service, like the FSRS APIs.

- Kaplan-Meier per step over pooled review chains: observed gaps between
  rounds are deaths, lessons still sitting between rounds are censored at
  their current age (never counted as slow), chains keyed by the
  repository-authoritative `reviewRound`. Median = first S(t) <= 0.5; the 90%
  interval uses pointwise Greenwood read-off (sigma evaluated at each t).
- Honesty: steps with fewer than 3 completions are not published at all, and
  a median that never crosses inside the observed horizon stays null.

### 3.2.1 Manual persona override ✅ (2026-10-21)
**Files:** `lib/services/study_persona_preference_service.dart`,
`lib/widgets/persona_dialog.dart` (labels shared with the menu handler),
persisted in SharedPreferences via refresh + `AppViewModel.setStudyPersona`.

- The `StudyPersona` ranking weights become a real user choice: «پیش‌تنظیم
  پیشنهادها» in the three-dot menu, four options with Persian names, saved
  like the daily-goal and review-schedule preferences and loaded before the
  insights pass of every aggregates refresh.
- Discipline: only the smart ranking recomputes after a change (one shared
  `_recomputeInsights` owner of the parameter list, so refresh and persona
  change cannot drift); the measured `StudyArchetype` appears in the picker
  as a hint and never overwrites the choice - the preference/measurement
  separation stated in §3.2 stays true end to end.

## 🔄 Phase 4: Review-flow Intelligence (Local)

### 4.1 Queue order by forgetting risk ✅ (2026-10-23)
**Files:** `lib/services/queue_risk_order.dart` (pure) +
`test/queue_risk_order_test.dart`; wired in `AppViewModel._rebuildSchedule`.

- The score is borrowed, not invented: `SmartRecommender.forgettingRiskByLesson`
  (the public wrapper over the ranking's due signal - `1 - retrievability`
  under the shared FSRS parameters, or the spent interval share when no FSRS
  state can be replayed) supplies one value per lesson. The new service only
  sorts; it constructs no FSRS and changes no formula.
- The plan's `dueAt` order stays the recorded product decision («overdue
  first»): the due class (same local-midnight boundaries as the review tab's
  buckets) is the first sort key, risk only breaks ties inside it, and inside
  one lesson the older debt still comes first (`riskOrderSchedule`).
- Silence contract: an unpersonalized `FsrsCalibration`, fewer than five due
  items, or an empty score map returns null, and the view model keeps the
  plan's order untouched. Determinism: risk desc -> dueAt asc -> input index.
- `buildSchedule` / `dueItems` / `review_tab.dart` keep their behavior; the
  smart ranking's own order is deliberately unaffected (the map feeds it
  exactly as before).

### 4.2 Predicted completion date per lesson ✅ (2026-10-23)
**Files:** `CompletionPredictor.predictCompletion` (pure) +
`test/completion_predictor_test.dart`; surface: the lesson detail sheet
(`roundTimelines`, `targetRounds`) fed by `StatisticsTab.reviewIntervalRounds`.

- "Finished" is the end of the **configured plan**, not an empty queue: the
  review chain never ends (`AdaptiveMemoryService` keeps reusing the last
  interval past the configured list), so a lesson is done at round
  `targetRounds` = `reviewIntervalsDays.length` (three by default). The
  first draft used the queue length as the remaining count, which
  double-counted overdue links; the configured round count is the only
  honest target.
- Sums the Kaplan-Meier medians of the steps from `currentRound` to
  `targetRounds - 1` and adds them as calendar days (`addLocalDays`, so a DST
  transition cannot drift the date). The sheet prints «تاریخ تقریبی اتمام:
  ...» with `faDate` inside the existing round-timing block; a lesson at or
  past its configured round, or outside the chains, stays silent.
- Honesty: one step without a median (thin pool) silences the whole date -
  no total built from the steps that happen to have numbers.

### 4.3 Daily plan in the review tab ✅ (2026-11-06)
**Files:** `lib/models/daily_plan.dart`,
`lib/services/daily_plan_service.dart` (pure), and
`lib/widgets/daily_plan_sheet.dart`; wired through `AppViewModel.dailyPlan`
and `ReviewTab`.

- The review tab now receives the composed plan instead of only the queue:
  `DailyPlanService` reads the due rows the schedule already produced, the
day's goal, and the insights pass's `burnoutRisk`, `studyAnomalies`, and
`smartRecommendations`, then budgets a small ordered plan. It adds no model,
no weights, and no storage; every reason comes from data already on the page.
- Order is a contract: the service filters the input but never re-ranks it, so
`overdue -> today` and the `riskOrderSchedule` tie-break inside each due class
stay exactly as the product decided. A high burnout risk may cap the budget
at 60% and set the `light` tone, and a `suddenDrop` flagged today or yesterday
sets the `recovery` tone; neither moves the first overdue row.
- If one review alone exceeds the goal the first item still ships - hiding the
debt would be worse than exceeding the budget. If nothing is due, the top
smart recommendation becomes the fallback; with no fallback the old empty
state and its message remain untouched.
- Surface: one `DailyPlanLine` under the queue title (not a second boxed
surface) opens `DailyPlanSheet` with the total, the tone note, the reasons,
and a single start/select action that reuses `onDueReviewStarted` /
`onDueReviewSelected`. The empty queue offers the fallback lesson inline.
- Tests: `daily_plan_service_test.dart` pins order, budget, the minimum-one
rule, both tones, the fallback, the no-insights path, and determinism;
`daily_plan_widget_test.dart` pins the line/sheet at 200% text scaling, the
Persian digits, and the start/select actions. `entry_points_compile_test.dart`
imports the new model, service, and sheet.

### 4.4 Retention target presets ✅ (2026-11-07)
**Files:** `lib/services/review_schedule_preferences_service.dart`,
`lib/services/adaptive_memory_service.dart`, `lib/widgets/review_tab.dart`;
wired through `AppViewModel.targetRetention` and `HomeScreen`.

- The review settings expose the FSRS target retention as four presets -
  80%, 85%, 90%, 95%. A continuous slider with the reviews/day workload
  readout it needs is added in 4.5. 90% is the default, matching FSRS and the
  pre-feature behavior.
- `AdaptiveMemoryService.targetRetention` is passed into
  `FSRS.getInterval(state, targetRetention: ...)`, so the review queue's FSRS
  interval projection follows the preset. It does not move the recommender's
  risk map: "at risk" is defined by fixed 0.35/0.60 retrievability thresholds,
  which answer "when is a lesson at risk", not "when is it due" — the target
  and those thresholds are deliberately separate questions. The legacy ease
  path has no retention curve and is unchanged.
- Persistence keeps every stored or requested value inside the supported
  range (`review_schedule_target_retention`); the four presets remain exact
  choices. 4.4 originally snapped to the nearest preset, and 4.5 removes that
  snap once the slider makes the intermediate values explainable.
- Tests: `review_schedule_preferences_service_test.dart` pins defaults,
  continuous persistence and range clamping; `adaptive_memory_service_test.dart`
  pins that 95% schedules earlier than 90% and 80% later;
  `review_tab_queue_test.dart` pins the four Persian-digit chips and the saved
  pick; `app_view_model_test.dart` pins persistence and an immediate interval
  change on the queue.

### 4.5 Continuous retention with a workload preview ✅ (2026-11-08)
**Files:** `lib/services/retention_workload_service.dart`,
`lib/services/review_schedule_preferences_service.dart`,
`lib/widgets/review_tab.dart`.

- The four presets remain shortcuts, but the target is no longer snapped to
  them: the review settings now offer a 70–97% slider in 1% steps and persist
  the exact value. 90% stays the default.
- `RetentionWorkloadService` previews the next seven days from the current
  schedule. FSRS-rated items scale by the retention curve
  `I(r) = S/factor * (r^(-1/decay) - 1)`; legacy items keep their interval
  because they have no retention curve. The readout shows the review count,
  reviews/day, and minutes/day using the average session length (10-minute
  fallback when there is no history).
- **Corrected (2026-11-18): the curve's decay is the model's, not a constant.**
  4.5 hard-coded FSRS-5's fixed 0.5 decay (`r^-2 - 1`) while the queue already
  projected with FSRS-6, whose decay is the trainable `w20` (published default
  0.1542). Stability and the curve's factor cancel between two targets, so the
  only input the preview was missing is the decay - and it was taking the wrong
  one. A 90% -> 80% move on a raw 3-day projection stretched by 2.40x (7 days)
  under the old formula and by 3.32x (10 days) under FSRS-6's default, i.e. the
  preview could promise a review inside the horizon that the queue would place
  outside it. `estimate` now takes the same `fsrs` / `fsrsByLesson` pair the
  scheduler reads (resolved through `AdaptiveMemoryService.modelFor`, one owner
  for "which model does this lesson run"), so a lesson with its own verified
  curve is projected on its own decay. Pinned by two new tests: the same item
  answering 1 vs 0 reviews under FSRS-5 vs FSRS-6 parameters, and two lessons
  with different models in one schedule. `review_tab.dart` passes the models
  down from `HomeScreen` (`AppViewModel.fsrs` / `fsrsByLesson`).
  Still open, deliberately: counting the *next* review of the same chain inside
  the horizon needs an assumed grade, so the preview still reports one step per
  item rather than inventing a second.
- The preview is explicitly a preview: it never re-ranks the queue and never
  claims a reschedule that has not happened. The queue is rebuilt through the
  existing `AppViewModel.setTargetRetention` path only when the slider is
  committed.
- Tests: `retention_workload_service_test.dart` pins the curve ratio, the
  seven-day horizon, overdue items, legacy items, and the minutes estimate;
  `review_schedule_preferences_service_test.dart` pins continuous persistence
  and range clamping; `review_tab_queue_test.dart` pins the slider preview and
  the committed value; `entry_points_compile_test.dart` imports the new
  service.

### 4.13 Docs truth, and the close guard's one open hole ✅ (2026-11-14)
**Files:** `README.md`, `AI.md`, `lib/core/platform/window_service.dart`,
`test/main_window_close_test.dart`.

- Three documentation claims were false, and one of them was a whole section:
  README's «Known limitation: window-close warning» said the guard was not
  implemented, while `WindowService` has called `setPreventClose(true)`,
  registered `onWindowClose` and asked the shell's guard since `0ea7fe2`;
  «Field-level merge» sat under Future enhancements although `173ab09`
  shipped `sync_field_merge.dart`; and AI.md's architecture principle 3 read
  «weights, thresholds, opt-in/out in settings (planned) ✅», which is a
  contradiction - thresholds and retention targets are user-controlled, FSRS
  weights are not. All three are corrected in place, each with its commit, and
  the two finished items moved to a «Recently completed» block so the future
  list only names work that is actually missing (reminders, tray/menu bar,
  feature-first move, incremental sync cursor - each checked against the code).
- One real gap was hiding behind the stale section: when an approved close
  failed, `onWindowClose` had already released prevent-close and only logged
  the error, so the *next* X closed the window without asking. Measured before
  the fix, with the window calls faked:
  `Expected: ['prevent:false', 'prevent:true']` /
  `Actual: ['prevent:false']`. The catch now restores the guard (best effort)
  and logs if even that fails.
- Test seams only: `closeWindow` and `setPreventClose` are nullable
  `@visibleForTesting` hooks defaulting to `windowManager`, so the native path
  stays three lines and the contract is provable without a desktop build.
- Tests: three new in `main_window_close_test.dart` - a declined close touches
  the window zero times, an approved close releases the guard and closes once,
  and a failed close restores it. The first two describe behaviour that already
  held (they are guards, not fixes); the third was the red one. Test count
  827 → 830.
- **Not seen visually:** the native round trip (real X button -> window_manager
  event -> dialog -> close) is still unverified, because this machine has no
  Windows toolchain. Everything here is widget/unit level.

### 4.12 The reading says whose model produced it ✅ (2026-11-14)
**Files:** `lib/core/formatting/fa_format.dart`,
`lib/services/analytics_service.dart`, `test/difficulty_display_test.dart`,
`test/struggling_lessons_test.dart`.

- Per-lesson calibration has been running since 1.0: when a lesson's own graded
  history clears the optimizer's bar, `fsrsByLesson` gives that lesson its own
  curve and the difficulty comes from it instead of the aggregate fit. Neither
  the card nor the sheet said so - the same sentence printed an aggregate
  reading and a personal one, so a learner could not tell whether the number
  was tuned to them.
- `LessonMemory` and `StrugglingLesson` now carry `personalized`, set once in
  `_memoryByLesson` from `fsrsByLesson.containsKey(id)`; the card copies it
  from the same record. `faDifficultyNote(value, {personalized})` appends
  « · مدل شخصی» only when it is true, so the phrasing and the range still have
  one owner.
- Before: every reading ended at «از ۱۰». After: a lesson with its own curve
  reads «سختی مدل برای این درس: ۹٫۶ از ۱۰ · مدل شخصی»; an aggregate reading is
  byte-for-byte what it was, and the no-history sentence is untouched.
- No ordering, weight, threshold or `AnalyticsService` formula changed - this
  only labels where the existing number came from.
- Tests: three new, all red first (`No named parameter with the name
  'personalized'`): the formatter and both models agree on the labelled
  sentence; the service marks a lesson that has its own curve and leaves the
  aggregate one unlabelled; the card and the memory record still print the same
  string. Test count 824 → 827.
- **Not seen visually:** the new suffix is only pinned in widget tests. How
  « · مدل شخصی» wraps in the card and the sheet at 150%/200% Windows text
  scaling on the real desktop is unverified.

### 4.11 find-skills pass: the note through the real entry point ✅ (2026-11-14)
**Files:** `test/difficulty_display_test.dart` (no production file changed).

- Skills considered (searched with `npx skills find`):
  `flutter/agent-plugins@flutter-accessibility-audit` (1.5K installs) - the
  best conceptual fit for this repo, where the accessibility tree is the only
  automated visual surface, but the skill is listed by the index and **absent
  from flutter/agent-plugins itself** (`No matching skills found for:
  flutter-accessibility-audit`, 25 skills in the repo), so it cannot be
  installed. `iml1s/flutter-claude-skills@flutter-windows-ui-testing` (9
  installs, unknown author) is the only Windows-UI skill and is rejected on
  trust. `flutter/agent-plugins@flutter-add-integration-test` would fit the
  desktop gap but its tests cannot run here: this machine has no Visual Studio
  C++ toolchain, so no red-to-green proof is possible. Chosen:
  `flutter/agent-plugins@flutter-add-widget-test` (official Flutter source),
  installed to `.agents/skills/` and followed as-is (pumpWidget → settle →
  assert → re-run until green).
- What it found: the previous tests pumped `LessonDetailSheet` directly, never
  `LessonDetailSheet.show()` - the entry point the app actually uses - and
  never asked the accessibility tree for the sentence. Probes before writing
  the tests (sheet alone, card alone, and the heavy sheet with a round
  timeline, at 240/320dp × 1.5/2.0/3.0) were all clean, so this pass found no
  product defect to fix; the tests are the improvement.
- Red actually observed, quoted:
  `A SemanticsHandle was active at the end of the test. All SemanticsHandle
  instances must be disposed by calling dispose() on the SemanticsHandle.` -
  three of the four new tests failed on it because `ensureSemantics()` was
  released in a tear-down, which Flutter checks after the test body. Fixed by
  disposing inline; the suite went from `+9 -3` to `+14`.
- Tests now pin: the sheet opened through `show()` at 1.0/1.5/2.0 text scaling
  on 320dp shows the note once with no exception; the same sentence is one
  semantics node whose label equals it; and with the struggling card behind
  the modal, the page and the sheet print the same string twice.
- Test count: 820 → 824. No row, field, ordering, weight, threshold, formula
  or `AnalyticsService` code changed in this pass.
- **Not seen visually:** still widget-test only. Nothing here proves how the
  modal, the card and the note look on the real Windows build at 150%/200%
  system text scaling; that needs the CI build or `cua-driver` on the
  installed app.

### 4.10 One difficulty reading, one clamp, one sentence ✅ (2026-11-14)
**Files:** `lib/core/formatting/fa_format.dart`,
`lib/widgets/stats/lesson_detail_sheet.dart`,
`test/difficulty_display_test.dart`.

- 4.7/4.8 gave the card and the sheet one sentence, but the sentence printed
  the value it was handed: nothing clamped it to the 1-10 scale and nothing
  guarded a non-finite value. Measured before: `faDifficultyNote(0.4)` printed
  «۰٫۴ از ۱۰», `12.7` printed «۱۲٫۷ از ۱۰», and `double.nan` printed
  «NaN از ۱۰» - a Latin-bearing, invented measurement on both surfaces.
- `clampDifficulty` is now the single owner of the range: finite values clamp
  to 1..10, a non-finite value is not a reading at all (null).
  `faDifficultyNote` formats from the clamped value, and the no-reading
  sentence moved to `faNoDifficultyNote` in the same file; the sheet's
  `noMemoryText` aliases it, so the string is unchanged but no longer a second
  copy of the wording.
- After: 0.4 → «۱٫۰ از ۱۰», 12.7 → «۱۰٫۰ از ۱۰», 9.66666 → «۹٫۷ از ۱۰»,
  NaN/Infinity → the unchanged no-history sentence. Card, sheet and any direct
  caller go through the same function, so a lesson cannot read one number in
  the sheet and another on the card.
- No weight, threshold, ranking, queue order or `AnalyticsService` formula
  changed: the stored `difficulty` stays raw, only the reading is clamped.
- Tests: `difficulty_display_test.dart` (new, 10 tests) pins clipped/whole
  values with independent worked examples, out-of-range and multi-decimal
  inputs, NaN/Infinity, card↔record↔formatter agreement, the sheet at 1.0/1.5/
  2.0 text scaling on 320dp, a corrupted stored reading, the no-memory state,
  and that no Latin digit or «NaN» reaches any of them.
- **Not seen visually:** widget tests only; no real window at 150%/200% text
  scaling, so how the clamped sentence sits in the card and sheet on the
  actual desktop is still unverified.

### 4.9 No number is cut in a narrow, scaled window ✅ (2026-11-14)
**Files:** `lib/widgets/stats/lesson_detail_sheet.dart`,
`test/lesson_detail_sheet_test.dart`.

- 4.8 added the memory row and left one open question: what happens at
  Windows text scaling on a narrow window. The answer was not the new row -
  `_Fact` already wraps inside an `Expanded` - but the three metrics above it:
  their values were `maxLines: 1` with an ellipsis, and the bidi marks that
  `faDuration` emits make the paragraph wider than its third of a 320dp sheet.
  Measured before the fix: «۹د ۲۳ث» was cut even at 100% text scaling, and
  «۱۰۰س» at 150% and 200%.
- Fix is presentation only: the value `Text` no longer caps its lines, so a
  number that does not fit wraps instead of showing an ellipsis. No row was
  removed, no number rounded or shortened, no field or ordering changed, and
  `AnalyticsService` is untouched.
- Tests: a 320dp × text scaling 1.0 / 1.5 / 2.0 matrix renders the sheet with
  a long-named, long-running lesson and a real `LessonMemory`; it asserts no
  `RenderFlex` overflow, that the three metric values are whole
  (`RenderParagraph.didExceedMaxLines == false`), that the difficulty line is
  present, and that it keeps its ۴.۷/۴.۸ rules at every scale (Persian digits,
  «٫», ۱–۱۰ wording, no Latin digit).
- **Not seen visually:** still widget-test only. No run of the real window at
  150%/200% Windows text scaling, so how the wrapped metric row sits beside
  the header and the memory row on the actual desktop is unverified.

### 4.8 The same difficulty in the lesson sheet ✅ (2026-11-14)
**Files:** `lib/services/analytics_service.dart`,
`lib/core/formatting/fa_format.dart`, `lib/widgets/stats/lesson_detail_sheet.dart`,
`lib/widgets/stats/statistics_tab.dart`.

- 4.7 put the model's difficulty on screen only behind the struggling bar: a
  lesson had to collect two lapses *and* drop under the moderate-retention
  line before its number was printed. The lesson sheet - the one place a
  learner opens a specific lesson - said nothing about it.
- One replay, two consumers. `_memoryByLesson` now returns `LessonMemory`
  per lesson and the map is published as `AnalyticsInsights.lessonMemory`;
  `_buildStrugglingLessons` filters that same map and
  `StatisticsTab._openDetail` looks the opened lesson up in it. No second
  replay, so the card and the sheet cannot describe different memory states.
- The map no longer drops lessons whose lapse count is zero (the card's own
  `lapses >= 2` filter does that), which is what lets a well-studied lesson
  get a difficulty in the sheet instead of a false "no data".
- No-history state: a lesson the replay never reached (fewer graded reviews
  than FSRS needs) gets `noMemoryText` - «برای سختی این درس هنوز مرورِ
  ارزیابی‌شده‌ای ثبت نشده.» - never 0.0 or a silent blank.
- The sentence has one owner, `faDifficultyNote` in
  `core/formatting/fa_format.dart`; both the card and the sheet print it, so
  the Persian digits, the ۱–۱۰ range and the «٫» separator cannot drift.
- No weight, threshold, ranking or queue order changes: difficulty is read
  from the state the existing replay already produced.
- Tests: `struggling_lessons_test.dart` pins the map↔card agreement, the
  zero-lapse case, the absent case, and prints both surfaces for one lesson
  to prove they show one string; `lesson_detail_sheet_test.dart` pins the
  printed line, the no-history copy, and no Latin digit in either.
- **Not seen visually:** the sheet was exercised in widget tests only; no
  run against the real window, so the new `_Fact` row's spacing beside the
  existing facts at 150%/200% text scaling is unverified.

### 4.7 The model's difficulty, not only its lapse count ✅ (2026-11-14)
**Files:** `lib/services/analytics_service.dart`,
`lib/widgets/stats/ai_pattern_panels.dart`.

- `FSRSState.difficulty` is recomputed by every replay and was read by
  nothing. `StrugglingLesson` now carries it and prints it as one Persian
  line inside the same card («سختی مدل برای این درس: ۹٫۶ از ۱۰»).
- The value comes from the same `_memoryByLesson` replay that counts
  lapses, so the card can never describe two different memory states;
  no weight, threshold, ranking or queue order changes.
- Tests: `struggling_lessons_test.dart` pins the range, the Persian
  decimal separator, and that no Latin digit reaches the card.

### 4.6 Struggling lessons from `lapses` ✅ (2026-11-10)
**Files:** `lib/services/analytics_service.dart`,
`lib/widgets/stats/ai_pattern_panels.dart`.

- `FSRSState.lapses` was computed by every replay and read by nothing - the
  app counted forgetting and never showed it. `AnalyticsInsights` now carries
  `strugglingLessons`: a lesson with at least two forgotten reviews **and** a
  retrievability under the moderate-risk line, worst first, capped at three.
- The count comes from the same replay the retention estimate runs
  (`_replayFsrs`), so a lesson cannot be "at risk" for one and "fine" for the
  other. No model, weight, ranking, or queue order changes: this reads a
  number the scheduler already produced.
- Surface: a panel inside `StudyPatternSection` beside the archetype and the
  anomaly days, with the Persian reason («۳ بار فراموش شده…») and the next
  step (shorten the interval or split the note). Empty hides the panel and,
  when it is the only content, the whole section.
- Tests: `struggling_lessons_test.dart` pins the two-lapse bar, the
  at-risk bar (a lesson reviewed today is not named), the copy, and that no
  Latin digit leaks into the card.

## ✅ Engine note (2026-11-10)

FSRS-7 exists (34 weights, `stabilityFast`, fractional-day intervals) but its
own reference implementation calls it a research direction, not a stable
release; Anki and `fsrs-rs` remain on FSRS-6. The app therefore ports
**FSRS-6** and stops there. Revisit only after a stable reference release.

`tool/fsrs_version_backtest.dart` scores FSRS-5 and FSRS-6 on the same graded
history (mean log-loss and Brier, whole-day gaps only) and refuses to call the
difference a win below the optimizer's own 2% bar.


---

## Architecture Principles (Enforced)

1. **Pure Dart first** — no Python, no external services for core features ✅
2. **Explainable** — every AI output has a `reason` field shown in UI ✅
3. **User-controlled** — shipped for thresholds and retention targets (the
   risk line and the retention slider/presets); **FSRS weights are still
   not user-editable** - the fix is stored per user but never written by
   the user.
4. **Offline-first** — all core AI runs locally; cloud optional ✅
5. **Incremental** — each phase ships independently ✅

---

## ✅ Implementation Status Summary

| Feature | Status | Files | Tests |
|---------|--------|-------|-------|
| FSRS-6 engine | ✅ Done | `fsrs.dart`, `fsrs_optimizer.dart`, `tool/fsrs_version_backtest.dart` | Pass (`fsrs_test.dart`, optimizer/gate tests) |
| Close guard: failed close restores prevent-close | ✅ Done | `window_service.dart` | Pass (`main_window_close_test.dart`) |
| Docs match the code (window guard, field merge, weights) | ✅ Done | `README.md`, `AI.md` | - |
| Difficulty provenance (personal vs aggregate) | ✅ Done | `fa_format.dart`, `analytics_service.dart` | Pass (`difficulty_display_test.dart`, `struggling_lessons_test.dart`) |
| Difficulty note through `show()` at scaled text | ✅ Done | `difficulty_display_test.dart` | Pass (`through the real entry point`) |
| One clamped difficulty reading | ✅ Done | `fa_format.dart`, `lesson_detail_sheet.dart` | Pass (`difficulty_display_test.dart`) |
| Sheet metrics in narrow + scaled text | ✅ Done | `lesson_detail_sheet.dart` | Pass (`lesson_detail_sheet_test.dart`) |
| Lesson difficulty in the detail sheet | ✅ Done | `analytics_service.dart`, `lesson_detail_sheet.dart`, `statistics_tab.dart`, `fa_format.dart` | Pass (`struggling_lessons_test.dart`, `lesson_detail_sheet_test.dart`) |
| Struggling lessons (lapses) | ✅ Done | `analytics_service.dart`, `ai_pattern_panels.dart` | Pass (`struggling_lessons_test.dart`) |
| Per-user FSRS calibration | ✅ Done | `fsrs_optimizer.dart`, `app_view_model.dart` | Pass (`fsrs_optimizer_test.dart`, `fsrs_calibration_wiring_test.dart`) |
| Burnout Predictor | ✅ Done | `burnout_predictor.dart` | Pass (new logic tested via analytics) |
| Smart Recommender | ✅ Done | `smart_recommender.dart` | Pass (new logic tested via analytics) |
| Insight Generator | ✅ Done | `insight_generator.dart` | Pass (template-based) |
| AnalyticsInsights extensions | ✅ Done | `analytics_service.dart`, `statistics.dart` | All 751 tests pass |
| FSRS fallback in AdaptiveMemory | ✅ Done | `adaptive_memory_service.dart` | Pass |
| Smart Recommender integration | ✅ Done | `analytics_service.dart`, `smart_recommender.dart` | Pass |
| Daily plan in the review tab | ✅ Done | `daily_plan.dart`, `daily_plan_service.dart`, `daily_plan_sheet.dart`, `app_view_model.dart` | Pass (focused tests) |
| Continuous retention with workload preview | ✅ Done | `retention_workload_service.dart`, `review_schedule_preferences_service.dart`, `review_tab.dart` | Pass (`retention_workload_service_test.dart`, `review_schedule_preferences_service_test.dart`, `review_tab_queue_test.dart`) |
| Persian search normalization (2.2 path D) | ✅ Done | `fa_search.dart`, `review_repository.dart`, `history_tab.dart` | Pass (`fa_search_test.dart`, search group in `review_repository_test.dart`) |

**Total new files:** 4 (`fsrs.dart`, `burnout_predictor.dart`, `smart_recommender.dart`, `insight_generator.dart`)
**Modified files:** 2 (`adaptive_memory_service.dart`, `analytics_service.dart`)
**All 751 tests pass** ✅

---

## Dependencies to Add (Future Phases)

```yaml
# pubspec.yaml additions (Phase 1: zero deps ✅)
# Phase 2 optional:
#   ffi: ^2.1.0           # for llama.cpp local LLM
#   hnswlib: ^0.1.0       # vector index (if pub package exists)
#   vec0: ^1.0.0          # SQLite vector extension (via FFI)
```

---

## Success Metrics (Phase 1 Targets)

| Metric | Target | Status |
|--------|--------|--------|
| FSRS recall prediction RMSE | < 0.15 | Framework ready, needs user data |
| Burnout prediction AUC | > 0.75 | Framework ready, needs validation |
| Recommender click-through | > 40% | Surface shipped in the review-tab daily plan; click-through is not instrumented |
| Summary helpfulness (user survey) | > 4/5 | Template-based, ready for feedback |
| All existing tests pass | 751/751 | ✅ Pass |

---

## References

- FSRS: https://github.com/open-spaced-repetition/fsrs4anki
- Ebbinghaus forgetting curve: https://en.wikipedia.org/wiki/Forgetting_curve
- TypeSafe primitives (Choice/Score/Noul) for structured AI judgments: https://docs.typesafe.ai
- Isolation Forest: https://scikit-learn.org/stable/modules/outlier_detection.html#isolation-forest

---

## Spike Report: Semantic Search Feasibility (Task 4, report-only, no product code)

**Question:** How can lessons/notes be searchable by meaning (e.g. «شیمی آکسیداسیون» finds «شیمی آلی — اکسایش») under the repo's offline-first principle?

**Research status:** Direct internet research was blocked in-session (DuckDuckGo rate-limited, pub.dev returns 403 to the fetcher). The table below is training knowledge with explicit confidence — every row ends with the concrete verification step the implementer must run before committing to that path.

| Path | Offline | Persian quality | Cost/risk | Confidence | Verify first by |
|------|---------|-----------------|-----------|------------|-----------------|
| A. `tflite_flutter` + multilingual MiniLM → TFLite (384-dim, mean pooling) | ✅ fully on-device | Good (multilingual MiniLM handles Persian) | Model file ~80–400MB depending on variant; WordPiece tokenizer must be hand-rolled in Dart (~100 lines, no mature package); Windows desktop support of the plugin must be confirmed | Medium | `flutter pub add tflite_flutter` then a Windows CI build; convert the model in Python and check Persian query similarity **offline in Python before** writing any Dart |
| B. API embeddings (e.g. text-embedding-3-small) or local Ollama server | ❌ needs network/server | Best | Breaks offline-first; API key + cost + notes leave the device; needs new INTERNET-adjacent consent copy | High (it works, but violates principles) | Only if the user explicitly opts into cloud AI |
| C. SQLite `vec0`/`sqlite-vec` via FFI for the index | ✅ | N/A (index only — still needs embeddings from A or B) | Needs `SQLITE_ENABLE_LOAD_EXTENSION` through the `sqlite3` package on Windows; high complexity for tens of lessons | Low value | Skip unless corpus grows 100x — brute-force cosine in memory is trivial at this scale |
| D. Pure-Dart hybrid: normalized keyword match (ي→ی, ك→ک, ZWNJ folding) + category/description weighting, no embeddings | ✅ zero deps | Decent, not true semantics | No Persian stemmer in Dart limits recall; ships immediately | High | Prototype against the existing `LessonRepository` search path |

**Recommendation:** Ship **D now** (one focused task: Persian normalization + weighted fields, red-green tested against real lesson names), keep **A as a follow-up spike** with the verification steps above, take **B only on explicit user opt-in**, drop **C** at current scale (no HNSW/vec index needed — brute-force cosine over precomputed vectors is O(lessons), i.e. free).

**Status update (2026-10-18): D shipped** — `lib/core/text/fa_search.dart` plus the
history-search wiring, red-green tested against real lesson names (the example lesson
name, «شیمی سازمانیک - اکسایش», folds to one canonical form; synonym pairs like
آکسیداسیون/اکسایش remain out of reach without embeddings). "Weighted fields" shipped as
field *coverage*: note, lesson name, category and description all match through the same
folding. A relevance *ordering* was deliberately not added — the history page has
user-controlled sorts and silently overriding them is a product decision, not a spike one.
A remains the follow-up spike.

**Scale note:** The corpus is tens of lessons and short notes. The expensive half of semantic search is *producing* embeddings on-device, not *indexing* them — do not build vector-index infrastructure for this size.

---

## Spike Report 2: Path A Verified (2026-10-20, report-only, no product code)

**Question (from the 2026-10-18 spike's follow-up):** can Path A actually run on this app's
**Windows** target, and is the "TFLite + hand-rolled WordPiece" plan the right one?

**Method:** a throwaway `flutter create`/`pub add` probe in Temp (never the repo) +
live package inspection + web research (pub.dev pages, plugin sources, GitHub issues,
HF model card). Local `flutter build windows` is impossible on this machine (no VS C++),
so nothing below was *linked* — but package-level facts are verified, not guessed.

**Findings:**

1. **tflite_flutter 0.12.1 — Windows declared, not shipped.** The plugin declares
   `windows: ffiPlugin: true` and the loader opens `<exe_dir>/blobs/libtensorflowlite_c-win.dll`,
   but the package ships **no Windows DLL** (only the macOS dylib is bundled); its README
   says to build that DLL yourself (Bazel/CMake) and its changelogs never mention Windows.
   GitHub issue #152 documents repeated `TfLiteModelCreate` symbol-lookup failures (error 127)
   on Windows. Verdict: workable only with a self-maintained native build job — the exact
   heavyweight the old table warned about.

2. **The right Windows route is ONNX, and it is off-the-shelf.** `flutter_onnxruntime` 1.9.0
   (published 2026-10-06, verified publisher) declares Windows with a real plugin class and
   working CPU inference; on Windows it downloads ONNX Runtime 1.28.3 from the official
   release at **build** time (version-pinned in the plugin's CMake), so CI needs only the
   standard Flutter Windows toolchain and the app stays fully offline at runtime. The model's
   own HF repo ships ready int8 ONNX exports (~118 MB) — **no model conversion step at all**
   (the 2026-10-18 "convert in Python" step is obsolete for this route).

3. **The WordPiece assumption was wrong for this model.** MiniLM multilingual v2 tokenizes
   with SentencePiece **Unigram** (250,037 scored tokens, Precompiled normalizer + Metaspace
   pre-tokenizer) — a hand-rolled port is the riskiest piece (~600–1,000 lines of trie/DP).
   Candidate escape hatch: `dart_sentencepiece_tokenizer` 1.4.1 (pure Dart, zero deps,
   handles HF tokenizer.json Unigram pipelines); acceptance test = a round-trip against this
   model's own tokenizer.json. (WordPiece itself is trivial to hand-roll, but it is the wrong
   algorithm here.)

4. **Model facts:** 117.65M params; 384-dim confirmed; max seq 128; fp32 470 MB → int8
   ~118 MB; Apache-2.0 (bundling OK with attribution); Persian explicitly covered.

**Feasibility verdict:** Path A on Windows is **feasible** by the ONNX route: managed native
dependency + existing pure-Dart Unigram tokenizer + a no-conversion 118 MB asset + mean-pooling
glue. The TFLite route is technically reachable but strictly worse on Windows (DIY DLL +
wrong-tokenizer assumption + symbol history). Bundle cost (~118 MB model + ORT runtime) and
per-embedding latency remain the real product questions.

**Deferred to an approved CI probe (branch + `gh workflow run build-windows.yml` on a
non-main ref — needs the user's go-ahead):** plugin link/runtime on our exact Flutter;
the tokenizer round-trip test compiled and run; measured load/latency/installer size.
- FSRS-6 algorithm (and the FSRS-5 section it builds on):
  https://github.com/open-spaced-repetition/awesome-fsrs/wiki/The-Algorithm
- FSRS-6 published default weights (`fsrs-rs` / Anki):
  https://github.com/open-spaced-repetition/ts-fsrs/blob/main/packages/fsrs/src/constant.ts