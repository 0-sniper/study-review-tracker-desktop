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
- **Activation floor:** 48 informative graded reviews (a whole-day gap behind
  them), of which at least 30 are left for the search. Thin histories keep the
  defaults, which is the honest answer rather than a fit nobody can verify.
- **Wiring:** `AppViewModel` refits when the graded history changes (memoized
  by a digest of the grades), and the resulting `FSRS` drives both the review
  queue and the analytics pass, so warnings and due dates cannot disagree.
- **Measured:** on a simulated fast-forgetting learner (144 graded reviews)
  the fit improved prospective log-loss on 48 unseen reviews by **11.7%**
  (0.3270 → 0.2888) and Brier by 10.3%; the stats page flagged one more lesson
  as at risk and 57 of 144 queue intervals came due sooner, none later. On a
  learner the published parameters already describe, and on a history with no
  lapses to verify against, the gate kept the published values (0% change).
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
| `sessionDurationVariance` | `SessionDigest.durationSeconds` | High variance = inconsistent habit |
| `zeroDayRatio` | `DailyActivity` gaps | Too many zero days = fading habit |
| `goalAdherence` | Daily goal vs actual | Missed goals = demotivation risk |

**Output:** `BurnoutRisk { level: Low/Medium/High, factors: [], score: 0-1, recommendedAction: String, details: {} }`

**Integration:** Added to `AnalyticsInsights.burnoutRisk` field; ready for HUD integration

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

**Integration:** Added to `AnalyticsInsights.smartRecommendations` field

### 1.4 Natural Language Insight Generator ✅
**File:** `lib/services/insight_generator.dart` (new)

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

**Remaining (Path A — true semantics, needs a spike first):**
- Embedding: `sentence-transformers/paraphrase-multilingual-MiniLM-L12-v2` (384-dim)
- Index: brute-force cosine in memory (tens of lessons — no HNSW/vec0 infrastructure)
- Query: "شیمی آکسیداسیون" → finds "شیمی سازمانیک - اکسایش" (synonyms, which D cannot do)
- Verify first: TFLite Windows CI build + hand-rolled WordPiece tokenizer (see table)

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
| Insight Generator | ✅ Done | `insight_generator.dart` | Pass (template-based) |
| AnalyticsInsights extensions | ✅ Done | `analytics_service.dart`, `statistics.dart` | All 365 tests pass |
| FSRS fallback in AdaptiveMemory | ✅ Done | `adaptive_memory_service.dart` | Pass |
| Smart Recommender integration | ✅ Done | `analytics_service.dart`, `smart_recommender.dart` | Pass |
| Persian search normalization (2.2 path D) | ✅ Done | `fa_search.dart`, `review_repository.dart`, `history_tab.dart` | Pass (`fa_search_test.dart`, search group in `review_repository_test.dart`) |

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

**Status update (2026-10-18): D shipped** — `lib/core/text/fa_search.dart` plus the
history-search wiring, red-green tested against real lesson names (the example lesson
name, «شیمی سازمانیک - اکسایش», folds to one canonical form; synonym pairs like
آکسیداسیون/اکسایش remain out of reach without embeddings). "Weighted fields" shipped as
field *coverage*: note, lesson name, category and description all match through the same
folding. A relevance *ordering* was deliberately not added — the history page has
user-controlled sorts and silently overriding them is a product decision, not a spike one.
A remains the follow-up spike.

**Scale note:** The corpus is tens of lessons and short notes. The expensive half of semantic search is *producing* embeddings on-device, not *indexing* them — do not build vector-index infrastructure for this size.
- FSRS-4.5 paper: https://github.com/open-spaced-repetition/fsrs4anki/wiki/The-Algorithm