import 'package:study_review_tracker/features/lessons/widgets/archived_lessons_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/app/data_actions_controller.dart';
import 'package:study_review_tracker/features/review/controllers/review_overlay_controller.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';
import 'package:study_review_tracker/core/formatting/jalali.dart';
import 'package:study_review_tracker/core/logging/app_logger.dart';
import 'package:study_review_tracker/core/platform/app_menu.dart';
import 'package:study_review_tracker/core/platform/external_opener.dart';
import 'package:study_review_tracker/core/platform/tray_service.dart';
import 'package:study_review_tracker/core/platform/window_close_guard.dart';
import 'package:study_review_tracker/core/platform/window_service.dart';
import 'package:study_review_tracker/core/text/fa_search.dart';
import 'package:study_review_tracker/shared/data/pre_migration_backup.dart';
import 'package:study_review_tracker/main.dart';
import 'package:study_review_tracker/features/home/screens/home_screen.dart';
import 'package:study_review_tracker/features/review/models/daily_plan.dart';
import 'package:study_review_tracker/features/statistics/services/analytics_service.dart';
import 'package:study_review_tracker/features/review/services/active_review_draft_service.dart';
import 'package:study_review_tracker/features/review/services/adaptive_memory_service.dart';
import 'package:study_review_tracker/features/statistics/services/anomaly_detector.dart';
import 'package:study_review_tracker/features/statistics/services/burnout_predictor.dart';
import 'package:study_review_tracker/features/statistics/services/completion_predictor.dart';
import 'package:study_review_tracker/features/review/services/daily_plan_service.dart';
import 'package:study_review_tracker/features/review/services/retention_workload_service.dart';
import 'package:study_review_tracker/features/statistics/services/insight_generator.dart';
import 'package:study_review_tracker/features/review/services/queue_risk_order.dart';
import 'package:study_review_tracker/features/reminders/services/reminder_service.dart';
import 'package:study_review_tracker/features/statistics/services/study_archetype_service.dart';
import 'package:study_review_tracker/features/data_management/services/export_service.dart';
import 'package:study_review_tracker/features/review/services/fsrs.dart';
import 'package:study_review_tracker/features/review/services/fsrs_optimizer.dart';
import 'package:study_review_tracker/features/statistics/services/smart_recommender.dart';
import 'package:study_review_tracker/shared/widgets/common/async_state_view.dart';
import 'package:study_review_tracker/features/history/widgets/history_tab.dart';
import 'package:study_review_tracker/features/settings/widgets/persona_dialog.dart';
import 'package:study_review_tracker/features/reminders/widgets/reminder_dialog.dart';
import 'package:study_review_tracker/features/updates/models/app_release.dart';
import 'package:study_review_tracker/features/updates/services/app_updater.dart';
import 'package:study_review_tracker/features/updates/services/release_downloader.dart';
import 'package:study_review_tracker/features/updates/services/update_applier.dart';
import 'package:study_review_tracker/features/updates/services/update_service.dart';
import 'package:study_review_tracker/features/updates/widgets/update_dialog.dart';
import 'package:study_review_tracker/features/settings/widgets/recommendation_log_dialog.dart';
import 'package:study_review_tracker/features/statistics/models/recommendation_acceptance.dart';
import 'package:study_review_tracker/features/statistics/services/recommendation_event_service.dart';
import 'package:study_review_tracker/features/review/widgets/daily_plan_sheet.dart';
import 'package:study_review_tracker/features/review/widgets/review_tab.dart';
import 'package:study_review_tracker/features/statistics/widgets/ai_pattern_panels.dart';
import 'package:study_review_tracker/features/statistics/widgets/weekly_report_card.dart';
import 'package:study_review_tracker/features/statistics/widgets/backtest_card.dart';
import 'package:study_review_tracker/features/statistics/widgets/monthly_bars_chart.dart';
import 'package:study_review_tracker/features/statistics/widgets/weekly_bars_chart.dart';
import 'package:study_review_tracker/features/sync/widgets/sync_center_dialog.dart';
import 'package:study_review_tracker/features/review/windows/review_overlay.dart';

/// `flutter analyze` does not type-check every file the way the compiler does,
/// and the Windows toolchain is not always available to run `flutter build`.
/// Importing each entry point forces the test compiler to resolve the whole
/// widget/service graph, so a broken reference fails here rather than at the
/// first real build.
///
/// The list below was extended during the desktop-audit rebuild to cover
/// every new file, since that rebuild happened without any Flutter toolchain
/// available to catch a broken import any other way.
void main() {
  test('every entry point resolves and compiles', () {
    expect(StudyReviewTrackerApp, isNotNull);
    expect(HomeScreen, isNotNull);
    expect(ReviewOverlayApp, isNotNull);
    expect(SyncCenterDialog, isNotNull);
    expect(ExportService, isNotNull);
    expect(confirmCloseDuringActiveReview, isNotNull);
  });

  test('rebuild-era files resolve and compile', () {
    expect(DataActionsController, isNotNull);
    expect(ReviewOverlayController, isNotNull);
    expect(AppLogger, isNotNull);
    expect(WindowService, isNotNull);
    expect(Jalali, isNotNull);
    expect(EmptyStateView, isNotNull);
    expect(ErrorStateView, isNotNull);
    expect(SkeletonList, isNotNull);
    expect(JalaliDateTimeTile, isNotNull);
    expect(HistoryTab, isNotNull);
    expect(ReviewTab, isNotNull);
    // fa_format.dart exports top-level functions, not a class - call one to
    // force the file to resolve the same way the class checks above do.
    expect(faNum(1), '۱');
    // The Persian search normalization behind the history search - same
    // resolve-everything reasoning as above.
    expect(normalizeFaSearch('ي'), 'ی');
    // The local recommendation engine, added when the analyzer/insights
    // section was upgraded - same resolve-everything reasoning as above.
    expect(AnalyticsService, isNotNull);
    expect(RetentionUrgency.critical, isNotNull);
    // The adaptive-memory engine behind the review plan - same
    // resolve-everything reasoning as above.
    expect(AdaptiveMemoryService, isNotNull);
    expect(AdaptiveIntervalSource.rated, isNotNull);
    // The isolation-forest anomaly detector behind the daily-pattern
    // anomalies - same resolve-everything reasoning as above.
    expect(StudyAnomalyDetector, isNotNull);
    expect(StudyAnomalyKind.unusuallyLong, isNotNull);
    // The FSRS scheduler and the burnout/recommender services -
    // same resolve-everything reasoning as above.
    expect(FSRS, isNotNull);
    expect(FSRSGrade.good, isNotNull);
    // The per-user calibration of that scheduler - same resolve-everything
    // reasoning as above.
    expect(FsrsOptimizer, isNotNull);
    expect(FsrsCalibration, isNotNull);
    expect(BurnoutPredictor, isNotNull);
    expect(BurnoutRiskLevel.low, isNotNull);
    // The k-means persona clusterer behind the statistics archetype -
    // same resolve-everything reasoning as above.
    expect(StudyArchetypeService, isNotNull);
    expect(ArchetypeKind.habitual, isNotNull);
    // The Kaplan-Meier completion-time predictor behind the per-lesson
    // round-to-round rule - same resolve-everything reasoning as above.
    expect(CompletionPredictor, isNotNull);
    expect(RoundTimeline, isNotNull);
    expect(SmartRecommender, isNotNull);
    expect(StudyPersona.balanced, isNotNull);
    expect(ActiveReviewDraftService, isNotNull);
    expect(WeeklyBarsChart, isNotNull);
    expect(MonthlyBarsChart, isNotNull);
    // The calibration-evidence card on the statistics page - same
    // resolve-everything reasoning as above.
    expect(BacktestCard, isNotNull);
    // The archetype/anomaly panels behind the statistics pattern section -
    // same resolve-everything reasoning as above.
    expect(StudyPatternSection, isNotNull);
    // The persona picker and its persisted preference - same
    // resolve-everything reasoning as above.
    expect(PersonaDialog, isNotNull);
    expect(personaLabel(StudyPersona.balanced), isNotNull);
    // The weekly report generator and its card - same reasoning: the
    // analyzer never types-checks the whole graph the way the compiler
    // does.
    expect(InsightGenerator, isNotNull);
    expect(WeeklyReportLineKind.focus, isNotNull);
    expect(WeeklyReportCard, isNotNull);
    // The queue's in-class risk order - a top-level function, so call it to
    // force the file to resolve the way the class checks above do.
    expect(riskOrderSchedule, isNotNull);
    expect(defaultMinimumDue, 5);
    // The pre-upgrade snapshot under every schema change - same
    // resolve-everything reasoning, and it sits on the startup path.
    expect(PreMigrationBackup, isNotNull);
    // The review-tab daily planner and its one-line/sheet surface - same
    // resolve-everything reasoning as above.
    expect(DailyPlanService, isNotNull);
    expect(DailyPlan.empty.isEmpty, isTrue);
    expect(DailyPlanLine, isNotNull);
    expect(DailyPlanSheet, isNotNull);
    // The retention preview and its range constants - same
    // resolve-everything reasoning as above.
    expect(RetentionWorkloadService, isNotNull);
    expect(RetentionWorkload, isNotNull);
    // The daily reminder service and dialog behind the menu entry.
    expect(ReminderService, isNotNull);
    expect(ReminderSettings.defaults.enabled, isFalse);
    expect(ReminderDialog, isNotNull);
    expect(reminderClockLabel(20, 30), '۲۰:۳۰');
    // The system tray and the macOS app menu bar built on the same commands.
    expect(TrayService, isNotNull);
    expect(TrayCommand.showWindow, isNotNull);
    expect(buildAppMenus, isNotNull);
    expect(buildAppMenuBar, isNotNull);
    // The local recommendation-event log, its acceptance summary and dialog.
    expect(RecommendationEventService, isNotNull);
    expect(RecommendationEventKind.shown.dbValue, 'shown');
    expect(RecommendationAcceptance.empty.startRate, isNull);
    expect(RecommendationLogDialog, isNotNull);
    expect(
      recommendationAcceptanceLabel(RecommendationAcceptance.empty),
      contains('نمایش'),
    );
    // The in-app updater: release model, check, downloader, opener and dialog.
    expect(AppRelease.windowsZipName, 'StudyReviewTracker-Windows-x64.zip');
    expect(AppRelease.fromGitHubJson(const {}), isNull);
    expect(UpdateAvailability.updateAvailable, isNotNull);
    expect(UpdateCheckResult, isNotNull);
    expect(GitHubReleaseFeed, isNotNull);
    expect(UpdateService, isNotNull);
    expect(HttpReleaseDownloader, isNotNull);
    expect(UpdateDownloadCancelled, isNotNull);
    expect(ZipUpdateApplier, isNotNull);
    expect(UpdateApplyException, isNotNull);
    expect(requiredBundleEntries, contains(bundleExecutableName));
    expect(looksLikePeImage(const <int>[]), isFalse);
    expect(
      buildWindowsApplyScript(
        installPath: r'C:\Study',
        stagingPath: r'C:\Study.staging',
        backupPath: r'C:\Study.backup',
        scriptPath: r'C:\Study.apply.ps1',
        processId: 1,
      ),
      contains('Move-DirectoryWithRetry'),
    );
    expect(AppUpdater, isNotNull);
    expect(SystemExternalOpener, isNotNull);
    expect(UpdateDialog, isNotNull);
    expect(faVersionLabel('v1.5.31-51-f341039'), '۱.۵.۳۱ (ساخت ۵۱)');
  });

  test('the archived lessons dialog resolves and compiles', () {
    expect(ArchivedLessonsDialog, isNotNull);
  });
}
