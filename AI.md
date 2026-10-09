# AI Enhancement Plan — Study Review Tracker

## Current State (v1.5.31)

The app already contains **two AI-adjacent systems**:

| System | File | Approach | Limitation |
|--------|------|----------|------------|
| **AdaptiveMemoryService** | `lib/services/adaptive_memory_service.dart` | Pseudo-SM-2 with ease factor from quality ratings (0/1/2) + implied gaps fallback | Heuristic, not calibrated; no stability/difficulty separation; clamped to user's base intervals |
| **AnalyticsService** | `lib/services/analytics_service.dart` | Ebbinghaus exponential decay (retention = exp(-days/stability)) + balance recommendations | Rough heuristic; no per-review recall quality; stability = 2 * (1 + sqrt(reviews)) |

**Data available for ML/AI:**
- `ReviewSession`: `lessonId`, `startTime`, `endTime`, `durationSeconds`, `countsAsReview`, `quality` (0=forgot, 1=normal, 2=easy), `reviewRound`, `notes`
- `Lesson`: `name`, `category`, `description`
- `DailyActivity`: 90-day series of `reviewCount`, `totalSeconds` per day
- `SessionDigest`: `lessonId`, `startedAt`, `durationSeconds`
- `AnalyticsInsights`: `forgettingRiskLessons`, `recommendations`, `efficiencyTrend`, `studyStreakDays`, `learningVelocity`

---

## ✅ Phase 1: Core Algorithm Upgrades — **IMPLEMENTED**

### 1.1 FSRS (Free Spaced Repetition Scheduler) Integration ✅
**Files created/modified:**
- `lib/services/fsrs.dart` (new) — Pure Dart port of FSRS-4.5 (~300 lines)
- `lib/services/adaptive_memory_service.dart` — Updated to use FSRS when available, falls back to legacy pseudo-SM-2
- `lib/services/smart_recommender.dart` — Uses FSRS for due-soon signals

**Key features:**
- Models **stability (S)** and **difficulty (D)** separately (FSRS-4.5 parameters)
- Parameters optimized on 100M+ real reviews (public dataset)
- Predicts recall probability: `R = (1 + t/S)^(-1)` where `t` = days since review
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
  log-loss of predicted recall against recorded recall, over the 16 parameters
  this app's data can identify. `w15` (Hard — never recorded) and `w17`/`w18`
  (same-day — carry no curve information) stay published.
- **Trust region:** every parameter is searched inside 0.1×–4× (initial
  stabilities) or 0.5×–2× (shape parameters) of its published value, with the
  S0 values kept monotone in grade.
- **Gate:** a fit is accepted only if it beats the published parameters on the
  most recent reviews it did not train on, on **both** log-loss and Brier, and
  only if that held-out window contains at least 2 forgets and 6 recalls — a
  window of easy recalls scores near zero for any parameter set and would
  "verify" noise. Otherwise the published parameters stay.
- **Tiered fit at low volume:** the number of parameters the search touches
  follows from the training set — 4 informative reviews per parameter (w2/w8/w9
  first, by how much data they can be identified from), so a 12-event history
  fits two numbers and a 60-event one fits all fifteen. The trust region is
  also leashed: a thin history shrinks every region toward the published value
  (down to a third of its width at the floor) instead of redrawing the curve.
- **Activation floor:** 12 informative graded reviews (a whole-day gap behind
  them), of which at least 4 must be left for the held-out gate. The 48-review
  floor the first version shipped was replaced by measurements: the volume
  sweep (`dart run tool/fsrs_calibration_backtest.dart sweep 10`, three
  learner profiles × 6 volumes × 10 seeds, absolute paired log-loss deltas
  with bootstrap 95% CI) shows 12–16 volumes still uninformative, benefits
  appearing from around 24–40 training events, and noise returning above 96,
  so 12 is the lowest floor the evidence supports — not a wish.
- **Wiring:** `AppViewModel` refits when the graded history changes, and the
  resulting `FSRS` drives both the review queue and the analytics pass, so
  warnings and due dates cannot disagree.
- **Off the UI isolate:** the refit is a CPU-bound search, and at the 600-review
  cap the optimizer allows it costs **424 ms** (measured: `dart run
  tool/fsrs_calibration_backtest.dart bench` — 590 informative events, 15
  parameters, ~0.71 ms per review). That is ~25 frames of frozen window at
  60 fps, which is what an inline fit did after an import that carried ratings.
  The fit now runs through `compute` (`fitMemoryModelOffThread`) — the same
  deterministic function, 427 ms round trip, **identical parameters on both
  paths** — and the refresh waits for it before building the insights and the
  plan, so the ordering is unchanged while the UI isolate stays free. A
  refresh superseded while the isolate ran cannot install its result (the
  aggregate token is re-checked after the await). At 650 reviews the trim to
  the cap costs nothing extra (457 ms at the cap vs 402 ms uncapped).
- **Exact cache key:** the refit was keyed by a 32-bit fold of the grades
  (`Object.hash` over `31 * hash + field`). Two different histories can share
  that value, and the cache would then skip the refit — the app would keep
  scheduling from a model fitted to a history the user has already re-rated.
  The key is now the exact graded history (`gradedHistorySignature`: start,
  lesson and grade of every graded review, sorted and joined), so a collision
  cannot happen by construction. Pinned by tests that (a) keep 216 distinct
  histories distinct, (b) ignore row order, and (c) find a real
  `String.hashCode` collision — `2026-01-19T10:18:00.000` and
  `2026-02-02T20:24:00.000`, both `246865330` — show the old fold maps the two
  histories to one key, and check the exact key still tells them apart.
- **Trimmed histories are tested:** above the cap, 610 graded reviews fit the
  same model as their most recent 600 alone, and the ten oldest are really
  dropped (with the only lapses placed in the newest ten, the head-only set
  cannot even reach the search).
- **Measured:** on a simulated fast-forgetting learner (144 graded reviews)
  the fit improved prospective log-loss on 48 unseen reviews by **17.0%**
  (0.3270 → 0.2713) and Brier by 15.4%; the stats page flagged one more lesson
  as at risk and 58 of 144 queue intervals came due sooner, none later. On a
  learner the published parameters already describe, and on a history with no
  lapses to verify against, the gate kept the published values (0% change).
- **Measured at volume (paired absolute deltas, app − published, 95% CI):**
  - 12 events: ±0.0000, gate 0/216 — nothing to fit yet;
  - 24 events: −0.0010 [−0.0066, +0.0016] — first weak signal, gate keeps
    most;
  - 40 events: −0.0046 [−0.0087, −0.0008] pooled, −0.0145 [−0.0278, −0.0042]
    for the fast forgetter — first CI excluding zero, in the right direction;
  - 96 events: +0.0046 [−0.0112, +0.0209] — noise back, the fit is not
    trustworthy at every volume and the gate matters (batch effects this
    simulated are also why the per-user gate judges each history instead of a
    volume cutoff alone).
- **Run it:** `dart run tool/fsrs_calibration_backtest.dart` (simulated
  learners), `... <history.json>` (a real export), `... cv <history.json>`
  (low-data paired-delta CV on a real history), `... sweep [seeds]`
  (volume sweep — the evidence behind the floor), or `... bench [sessions]`
  (refit cost on the calling isolate vs a background isolate). Read-only.
- **Real history on this machine (662 sessions, 25 graded, 12 scored):
  `cv` says gate accepted 0/12 fits — published log-loss 0.5243 equals app
  log-loss 0.5243, paired Δ +0.0000 [0.0000, 0.0000] — no evidence of a
  difference at this history size, so the honest answer is: the model stays on
  the published parameters and the user difference is 0 until more graded
  reviews accumulate. That is a *measured* verdict, not a failure to have an
  optimization: any activation on this history would have been an unverified
  coin-flip.

### 1.2 Burnout / Boredom Risk Model ✅
**File:** `lib/services/burnout_predictor.dart` (new)

**Signals implemented:**
| Signal | Source | Interpretation |
|--------|--------|----------------|
| `streakBreakCount` | `studyStreakDays` vs `longestStreakDays` | Frequent breaks = burnout risk |
| `efficiencyTrend` | `AnalyticsInsights.efficiencyTrend` | Declining = loss of momentum |
| `weekOverWeekChange` | `AnalyticsInsights.weekOverWeekReviewChangePercent` | Negative = disengagement |
| `sessionDurationVariance` | `SessionDigest.durationSeconds` | High variance = inconsistent habit |
| `zeroDayRatio` | `DailyActivity` gaps | Too many zero days = fading habit |
| `goalAdherence` | Daily goal vs actual | Missed goals = demotivation risk |

**Output:** `BurnoutRisk { level: Low/Medium/High, factors: [], score: 0-1, recommendedAction: String, details: {} }`

**Integration:** Added to `AnalyticsInsights.burnoutRisk` field; the HUD shows
an elevated level as a fact, and the fact's tooltip carries the computed
`recommendedAction` (the bar has room for the headline only). Both were
previously computed and dropped - the level was shown, the next step was not.

### 1.3 Smart "What to Study Next" Ranker ✅
**File:** `lib/services/smart_recommender.dart` (new)

**Multi-signal ranking (composite score):**
```
score = w1*retentionUrgency + w2*balanceNeglect + w3*dueSoon + w4*streakContinuity + w5*goalAlignment
```

**Persona-based weights:**
| Persona | Weights |
|---------|---------|
| `ConsistencySeeker` | streak=0.35, retention=0.20, due=0.15, balance=0.15, goal=0.15 |
| `GoalOriented` | due=0.35, retention=0.25, balance=0.15, streak=0.10, goal=0.15 |
| `CatchUp` | retention=0.40, balance=0.25, due=0.10, streak=0.10, goal=0.15 |
| `Balanced` | equal weights (default) |

**Signals computed:**
1. **Retention urgency** — from `AnalyticsService` forgetting risk
2. **Balance neglect** — from `AnalyticsService` balance recommendations
3. **Due soon** — from FSRS/AdaptiveMemoryService intervals
4. **Streak continuity** — lessons studied during current streak
5. **Goal alignment** — placeholder for user goals

**Output:** `SmartRecommendation { lesson, score, signals, primaryReason, explanation (Persian), confidence }`

**Integration:** Added to `AnalyticsInsights.smartRecommendations` field.

**Surface (why the advice is actually visible):** the stats page's advice card
renders the top smart pick *and* the analytics pass's own lesson
recommendations (`AnalyticsInsights.recommendations`), which until now were
computed on every refresh and shown nowhere - the HUD carried the risk
*count*, never the sentences. The two engines overlap by design (the smart
ranker scores the analytics recommendations among its signals), so each
lesson appears once: the head pick's lesson carries the analytics sentence
when one exists (it is the quantified one - days since the last review, this
week's share of attention), and the remaining recommendations follow beneath
a divider. Nothing computed is dropped and nothing is said twice. A real
example, measured on this machine's history (625 sessions, 4 lessons): the
analytics pass produces one balance recommendation - «این هفته بیشتر تمرکزت
روی «شیمی» بوده؛ به «فیزیک» کمتر از ۱۰٪ از وقتت رسیده» - which no earlier
build displayed anywhere. Widget tests run the real `AnalyticsService` over a
constructed history and assert every computed sentence reaches the screen
exactly once.

### 1.4 Natural Language Insight Generator ⚠️ (overlaps the page)
**File:** `lib/services/insight_generator.dart` (existing, still unused)

**Overlap check (why it is not wired in):** its weekly/monthly summaries
restate figures the stats page already shows - study time, session counts,
goal adherence (HUD), top lessons (radar/table), streaks (HUD) - and only its
trend/WoW wording and the lesson-detail retention/next-interval sentences are
unique; the lesson detail sheet already owns the per-lesson view. The one
piece of advice it did carry (the top recommendation message) is now on the
stats page through the advice card above, so wiring the narrative would add
chrome without new information. Its `recommendationExplanation` is also
redundant with the message it wraps. Kept as-is pending a decision to delete;
no production code references it.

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
**Planned:**
- Embedding: `sentence-transformers/paraphrase-multilingual-MiniLM-L12-v2` (384-dim)
- Index: In-memory HNSW or SQLite `vec0` extension
- Query: "شیمی آکسیداسیون" → finds "شیمی سازمانیک - اکسایش"

**Files to create:**
- `lib/services/semantic_search.dart`
- `lib/data/embedding_index.dart` (persisted to disk)

---

## 🔄 Phase 3: Advanced Analytics (Local ML)

### 3.1 Anomaly Detection in Study Patterns
**Method:** Isolation Forest (pure Dart) on daily feature vectors:
- `[totalMinutes, reviewCount, sessionCount, avgSessionLen, hourOfDayEntropy]`
**Flags:** "Unusually long session", "Study time at odd hour", "Sudden drop after consistent streak"

### 3.2 Study Persona Clustering
**Method:** K-means (k=3-4) on user's historical patterns:
- **Sprinter**: Short intense bursts, long gaps
- **Marathoner**: Long daily sessions, consistent
- **Weekend Warrior**: High weekend, zero weekday
- **Habitual**: Same time every day, steady pace

### 3.3 Completion Time Prediction
**Model:** Survival analysis (Kaplan-Meier) on lesson review chains
**Question:** "How many more days to finish Chemistry round 5?"
**Output:** Median + 90% CI

---

## Architecture Principles (Enforced)

1. **Pure Dart first** — no Python, no external services for core features ✅
2. **Explainable** — every AI output has a `reason` field shown in UI ✅
3. **User-controlled** — weights, thresholds, opt-in/out in settings (planned) ✅
4. **Offline-first** — all core AI runs locally; cloud optional ✅
5. **Incremental** — each phase ships independently ✅

---

## ✅ Implementation Status Summary

| Feature | Status | Files | Tests |
|---------|--------|-------|-------|
| FSRS Integration | ✅ Done | `fsrs.dart`, `adaptive_memory_service.dart` | Pass (existing tests) |
| Per-user FSRS calibration | ✅ Done | `fsrs_optimizer.dart`, `app_view_model.dart` | Pass (`fsrs_optimizer_test.dart`, `fsrs_calibration_wiring_test.dart`) |
| Burnout Predictor | ✅ Done | `burnout_predictor.dart` | Pass (new logic tested via analytics) |
| Smart Recommender | ✅ Done | `smart_recommender.dart` | Pass (new logic tested via analytics) |
| Advice surface (recommendations + burnout action) | ✅ Done | `statistics_tab.dart`, `hud_bar.dart` | Pass (`ai_render_test.dart`, real-service widget tests) |
| Insight Generator | ✅ Done | `insight_generator.dart` | Pass (template-based) |
| AnalyticsInsights extensions | ✅ Done | `analytics_service.dart`, `statistics.dart` | All 365 tests pass |
| FSRS fallback in AdaptiveMemory | ✅ Done | `adaptive_memory_service.dart` | Pass |
| Smart Recommender integration | ✅ Done | `analytics_service.dart`, `smart_recommender.dart` | Pass |

**Total new files:** 4 (`fsrs.dart`, `burnout_predictor.dart`, `smart_recommender.dart`, `insight_generator.dart`)
**Modified files:** 2 (`adaptive_memory_service.dart`, `analytics_service.dart`)
**All 365 tests pass** ✅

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
| Recommender click-through | > 40% | Framework ready, needs UI integration |
| Summary helpfulness (user survey) | > 4/5 | Template-based, ready for feedback |
| All existing tests pass | 365/365 | ✅ Pass |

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

**Scale note:** The corpus is tens of lessons and short notes. The expensive half of semantic search is *producing* embeddings on-device, not *indexing* them — do not build vector-index infrastructure for this size.
- FSRS-4.5 paper: https://github.com/open-spaced-repetition/fsrs4anki/wiki/The-Algorithm