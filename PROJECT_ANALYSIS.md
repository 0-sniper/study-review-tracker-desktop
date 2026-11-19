# Project Analysis — Study Review Tracker

**Snapshot:** 2026-11-18 · branch `feat/ai-trust-consistency-retention` · baseline commit `338b85e`

## Product and runtime

Study Review Tracker is a Flutter desktop app (Windows-first), not a web shell. Its UI is Persian/RTL; study records live in local SQLite; Firebase is optional sync. Flutter 3.47.9 / Dart 3.13.7 are installed in this environment. Windows native builds require a Visual Studio C++ toolchain that this environment does not have; use CI for a release build. See `AGENTS.md` for verified build, test, UI-test, data-safety, and line-ending rules.

## Structure and data flow

- `lib/screens`, `lib/widgets`, `lib/windows`: main desktop UI, review flow, charts and overlay.
- `lib/view_models`: application state and refresh orchestration.
- `lib/data`: SQLite schema, migrations, repositories, import/export, and sync-facing data access.
- `lib/models`: domain/value objects.
- `lib/services`: scheduling, analytics, predictions, recommendation, sync, and utility services.
- `lib/core`: formatting, Persian-aware normalization, logging and platform primitives.
- `test/`: deterministic unit/widget/integration tests; `tool/`: read-only model backtests and audits.

The analytics path reads active session digests and lessons from repositories, then passes the data through `AnalyticsService`. That service composes retention/review signals, FSRS replay, the smart recommender, burnout heuristic, anomaly detector and study-archetype classifier. Insights feed the statistics UI and daily plan. Separately, `ReviewScheduleService` builds due dates; `AppViewModel` shares fitted FSRS models and parameters with analytics and the queue. The review queue remains overdue-first by product decision. Optional Firebase sync is not an AI inference service.

Data integrity constraints: use `ReviewRepository._activeSessions` for stats; deleted sessions and their deleted lessons must not leak into outputs. Analytics uses local-time day boundaries. Never modify the live `%APPDATA%` database in tests. Schema changes need a migration and `AppConfig.dbVersion` bump. User-owned existing edits are present in the worktree; they are preserved.

## AI investigation scope

Inspected the AI architecture, relevant services, models, repository paths, project instructions, dependency configuration, model tests, calibration/backtest tools, and current Git diff. This was a targeted AI/data-flow investigation, not a line-by-line audit of every UI/native file. The project is primarily deterministic local analytics and ranking, not a generative-AI application.

## Baseline evidence before this iteration's code changes

- AI-focused regression command: 11 test files; **135 tests passed** in about 34 seconds.
- `dart run tool/fsrs_calibration_backtest.dart`: average, fast-forgetter, and durable synthetic learners all retained published defaults. The fast forgetter had 136 informative events and a 45-event held-out set (3 lapses), but the fit did not beat the fallback; prospective log-loss/Brier did not improve. Other profiles lacked a holdout with enough lapses. This is simulated evidence, not real-user validation.
- No private user history was exported or read. No live database was opened or changed.
- There is no fixed real-world burnout/recommendation ground-truth dataset. Their current tests pin deterministic behavior, not predictive accuracy.

## Active worktree warning

At discovery the worktree already contained user edits in app config, database/migration, session model, repository, backup service, view models, and tests, plus untracked evidence/config artifacts. Those are intentionally retained. The changes in `lib/data/review_repository.dart` during this iteration are limited to propagating the already-present nullable session provenance into analytics digests and a test for that projection.
