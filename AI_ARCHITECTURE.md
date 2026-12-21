# AI Architecture — Study Review Tracker

## Summary

The app's intelligence is deterministic, local Dart code. It has no LLM, embedding model, inference API, or external AI service in the application dependencies. Firebase is optional data sync, not inference. This architecture protects offline use and user data and makes most behavior reproducible with unit tests.

## Main model and recommendation flows

```text
SQLite
  └─ ReviewRepository (active session/lesson precondition)
      ├─ full graded history ──> FsrsOptimizer
      │                           └─ verified global + per-lesson parameter sets
      │                               ├─ ReviewScheduleService -> due queue
      │                               └─ AnalyticsService -> retention/memory
      └─ SessionDigest + lessons + daily activity
          └─ AnalyticsService
              ├─ retention estimates and risk recommendations
              ├─ SmartRecommender (retention, balance, due, streak)
              ├─ BurnoutPredictor (behavioral heuristic)
              ├─ StudyAnomalyDetector (rule-visible anomaly + forest score)
              ├─ StudyArchetypeService (k-means + interpretable archetype rules)
              └─ insight generation / daily plan -> Persian RTL UI
```

### FSRS memory and scheduling

- `lib/services/fsrs.dart`: pure Dart FSRS-6 state, recall curve, grade updates and intervals.
- `lib/services/fsrs_replay.dart`: shared elapsed-time contract and replay helpers.
- `lib/services/fsrs_optimizer.dart`: bounded deterministic per-user/per-lesson calibration, with a minimum informative-history floor and a chronological held-out acceptance gate. The model only switches when held-out log-loss and Brier both clear the improvement threshold and the holdout contains enough recalled and forgotten examples.
- `lib/services/adaptive_memory_service.dart`: selects a lesson's own verified model, aggregate model, or legacy fallback and bounds intervals against user seed intervals.
- `lib/services/review_schedule_service.dart`: produces queue dates. `lib/services/queue_risk_order.dart` may order by risk inside due classes only; overdue-first remains the product rule.

### Analytics and recommendation

`AnalyticsService.calculateInsights` is the aggregation/orchestration boundary. It receives repository session digests and optionally full graded sessions, timestamps, FSRS models and preferences. Digests preserve persisted completion time, nullable review-queue status and provenance; recommender replay excludes explicitly unflagged rows while keeping unknown legacy digests compatible. Provenance is not local-only: it travels in backup v2 and in the sync payload, the per-field merge, its conflict label and the receive path, with the same additive contract as the chain badge number (an older client sends no `source`, and that silence keeps the local value). The same calibration is shared across queue and analytics. `SmartRecommender` combines explainable normalized signals: retention urgency, neglected-balance, due soon, and streak continuity, with persona-specific hand-authored weights. Persian reasons are composed from the signal(s) that contributed to rank. A local-only feedback log (`recommendation_events`) records `shown -> started -> completed` or `shown -> dismissed` for the statistics top pick once per lesson per local day, with an opt-out setting and 90-day retention. Rows carry ids, rank, reason code, persona and an algorithm tag only - never lesson names, notes or explanations - and never join sync snapshots or backups. Acceptance is reported against shown exposures. The ranking reads the log only as a bounded dismiss penalty: `RecommendationEventService.dismissalPenalties` turns each `dismissed` row into a linear 30-day weight (1 today, 0 at the window edge), sums and clamps it to 1 per lesson, and `SmartRecommender.recommend(feedbackPenalties:)` subtracts up to 0.25 from the composite score. The penalty is loaded before `AppViewModel._recomputeInsights`, refreshed on dismiss and on the opt-out (off means no reading), leaves the four-signal reasons and confidence unchanged, and an empty log reproduces the earlier ranking exactly. New rows store `smart-recommender-v2`. Completions are not read by the ranking and no causal improvement is claimed.

### Burnout, anomaly, persona, forecasts, search

- `BurnoutPredictor`: hand-weighted heuristic over study streak gaps, efficiency, week-over-week activity, zero days, session duration variance, and goal adherence. Its scores/thresholds are not trained against burnout labels; UI copy frames it as a likelihood/hint.
- `StudyAnomalyDetector`: deterministic seeded isolation-forest scoring supports rule-explained anomalies; a forest score alone does not create an unexplained UI report.
- `StudyArchetypeService`: standardized day vectors + seeded k-means, then human-scale rules name clusters; explicit guards return no result with insufficient data.
- `CompletionPredictor`: Kaplan–Meier timing from review-round chains; sparse steps and unobserved medians remain absent rather than guessed.
- `InsightGenerator`: deterministic Persian templates select and explain existing measurements; there is no LLM summarizer.
- `fa_search.dart`: Persian normalization/folding for literal SQL search. True semantic embeddings/ONNX Path A are explicitly closed by `AGENTS.md`; do not reopen without a new explicit product request.

## Data, privacy, configuration, and reliability

- Persistent user data is local SQLite. Firebase is optional and must preserve the INTERNET permission assertion.
- Derived analytics are computed on refresh; FSRS optimization runs off the UI isolate and is memoized by exact history signature.
- Timestamps are used as local calendar data in aggregate charts, while review replay timing uses its shared completion-to-completion whole-day contract. Keep the distinction explicit.
- No AI inference dependencies are present in `pubspec.yaml`; the model components use standard Dart/Flutter code.
- Tests use in-memory/temp DBs; never point them at the live app database.
- All new analysis must preserve Persian digits, local-day/Saturday-week conventions, RTL, semantics, and soft-delete filtering.

## Validation and limitations

- Tests cover model arithmetic, boundaries, wiring, output copy, deterministic simulations, and held-out calibration behavior.
- The calibration and retention tools can evaluate against simulated or explicitly supplied history exports; there is no export available here and no real-world dataset was consumed in this run.
- Production risk quality, burnout accuracy/AUC, user usefulness and recommendation acceptance cannot be claimed from rule tests alone.
- Benchmarks and a prospective/held-out comparison are required before claiming a model is more accurate. Simulated ground truth is useful for deterministic behavior, not a substitute for validation on private, representative users.
