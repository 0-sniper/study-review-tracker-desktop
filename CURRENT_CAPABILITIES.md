# Current AI Capabilities

**Inventory as of 2026-11-18.** Capabilities below are algorithmic and local; no generative model is connected to the app.

| Capability | Implementation | Inputs and output | Current evidence / limit |
|---|---|---|---|
| Spaced-repetition scheduling | FSRS-6, pure Dart | Graded reviews and completion timestamps -> stability/difficulty, recall and next interval | Arithmetic and integration tests; simulation backtests. Personalization stays off unless the chronological holdout beats the fallback. |
| User/lesson personalization | Bounded deterministic optimizer | Graded review history -> parameters plus holdout verdict and reliability curve | Held-out log-loss and Brier gate tested; current synthetic calibration profiles did not earn a win. |
| Retention and lesson risk | FSRS replay, heuristic fallback | Recent graded/session history, current time -> retention estimates and at-risk lessons | Tested against deterministic examples; no real-user accuracy study in this environment. |
| “What to study next” | Weighted explainable ranker | Retention, neglect/balance, due status and streak -> ranked lessons, reason and confidence | Persona/weight/boundary tests. Explicitly unflagged study sessions do not create due-history signal; unknown legacy digest flags preserve prior behavior. The local recommendation log records shown/started/completed/dismissed lifecycles in `recommendation_events` (opt-out in the settings menu, 90-day retention, ids/codes only, never synced) and reports acceptance against shown exposures. The ranking reads decayed recent dismissals (30-day linear decay, clamped to 1 per lesson, at most 0.25 composite deduction; off with the opt-out) so a repeatedly rejected lesson drops in the order without being hidden; it does not learn from completions and makes no causal claim. |
| Queue risk ordering | Risk tiebreaking inside due class | Due plan and per-lesson forgetting risk -> deterministic within-class ordering | Tested; queue remains overdue-first, and upcoming remains chronological. |
| Burnout/disengagement hint | Weighted local heuristic | Streak/activity trends, zero days, session duration spread and goal -> level/factors/action | Tests pin rules and copy, not a validated burnout classifier/AUC. The duration sample is ordered deterministically and excludes known synthetic quick credits, and provenance survives a sync round-trip, so a second device cannot relabel a check-off as a measured sitting. |
| Study anomalies | Rules + deterministic isolation-forest score | Daily activity vectors -> bounded, rule-explained anomaly list | Deterministic behavior/wiring tests; forest-only flags are not shown. |
| Study archetype | Standardized vectors + seeded k-means and rules | Daily study pattern -> archetype/confidence or null | Deterministic tests; not a user-set preference and not a clinical/personality diagnosis. |
| Round completion estimate | Kaplan–Meier survival analysis | Review chain timing and censoring -> median and interval where evidence permits | Sparse/no-crossing cases remain null; unit tests. |
| Weekly insight/report and daily plan | Deterministic templates/rules | Existing statistics/risks/preferences -> Persian advice | Copy, number formatting and selection tests; usefulness not user-surveyed. |
| History search | Persian normalization (Path D) | Query/title/lesson metadata -> literal normalized keyword match | Dart/SQL equivalence and boundary tests. Synonyms/semantic embeddings are not supported and Path A is closed. |

## Runtime/resource profile

- Inference is on-device and synchronous except FSRS calibration, which is moved off the UI isolate.
- No new runtime model files, API keys, internet calls, or inference dependencies are used.
- Recommendation, prediction, and analytics results rely on the input logs and hand/model parameters. The only feedback in the ranking is the bounded dismiss penalty derived from the local log; completions and other outcomes are still only measured in the acceptance summary, with no causal claim.
- Windows app release builds depend on configured CI because the local machine lacks the native toolchain.
