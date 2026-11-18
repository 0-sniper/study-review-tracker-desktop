import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../controllers/data_actions_controller.dart';
import '../controllers/review_overlay_controller.dart';
import '../core/formatting/fa_format.dart';
import '../core/formatting/jalali.dart';
import '../core/logging/app_logger.dart';
import '../core/platform/window_close_guard.dart';
import '../core/platform/window_service.dart';
import '../data/lesson_repository.dart';
import '../data/review_repository.dart';
import '../models/due_review.dart';
import '../services/active_review_draft_service.dart';
import '../services/firestore_sync_service.dart';
import '../view_models/active_review_view_model.dart';
import '../view_models/app_view_model.dart';
import '../widgets/archived_lessons_dialog.dart';
import '../widgets/common/async_state_view.dart';
import '../widgets/confirmation_dialog.dart';
import '../widgets/desktop_glass_navigation_pill.dart';
import '../widgets/history_tab.dart';
import '../widgets/lesson_dialog.dart';
import '../widgets/lesson_sidebar.dart';
import '../widgets/liquid_glass_nav_bar.dart';
import '../widgets/nav_pill.dart';
import '../widgets/manual_review_dialog.dart';
import '../core/layout/app_breakpoints.dart';
import '../widgets/persona_dialog.dart';
import '../widgets/quality_rating_dialog.dart';
import '../widgets/review_tab.dart';
import '../widgets/stats/statistics_tab.dart';
import '../widgets/sync_center_dialog.dart';
import '../widgets/version_info_dialog.dart';

/// Layout widths live in [AppBreakpoints] - see that file for the rationale.
enum _MenuAction {
  edit,
  archive,
  archivedLessons,
  delete,
  persona,
  importCsv,
  exportCsv,
  exportExcel,
  exportBackup,
  importBackup,
  reviewCloudSync,
  cycleTheme,
  shortcuts,
  diagnostics,
}

/// One menu item, defined once and rendered by both the wide and the narrow
/// menu builders.
///
/// These two builders used to carry an identical nine-case `onSelected` switch
/// and eight near-identical `PopupMenuItem`s each, so every menu change had to
/// be made twice and one of them was already out of step with the other.
class _MenuEntry {
  const _MenuEntry({
    required this.action,
    required this.icon,
    required this.label,
    this.needsSelection = false,
    this.dividerBefore = false,
    this.narrowOnly = false,
  });

  final _MenuAction action;
  final IconData icon;
  final String label;
  final bool needsSelection;
  final bool dividerBefore;

  /// The theme toggle has its own button on wide layouts.
  final bool narrowOnly;
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.lessonRepository,
    required this.reviewRepository,
    required this.themeMode,
    required this.onCycleThemeMode,
    this.now,
  });

  final LessonRepository lessonRepository;
  final ReviewRepository reviewRepository;
  final ThemeMode themeMode;
  final VoidCallback onCycleThemeMode;

  /// Left null the header reads the wall clock for its Jalali dateline; a
  /// golden test pins it so the masthead does not rot with the calendar.
  final DateTime? now;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  late final AppViewModel _appViewModel;
  late final ActiveReviewViewModel _activeReviewViewModel;
  late final TabController _tabController;
  late final FirestoreSyncService _firestoreSyncService;
  late final ReviewOverlayController _overlayController;
  late final DataActionsController _dataActions;
  final _historyTabKey = GlobalKey<HistoryTabState>();

  @override
  void initState() {
    super.initState();
    _appViewModel = AppViewModel(
      lessonRepository: widget.lessonRepository,
      reviewRepository: widget.reviewRepository,
    );
    _activeReviewViewModel = ActiveReviewViewModel(
      reviewRepository: widget.reviewRepository,
    );
    _tabController = TabController(length: 3, vsync: this);
    // The shell owns the session, so it answers the window's close request:
    // a review in progress gets one sentence before it ends.
    WindowService.instance.confirmClose = _closeGuard;
    _dataActions = DataActionsController(
      viewModel: _appViewModel,
      reviewRepository: widget.reviewRepository,
      onMessage: _showInfo,
    );
    _firestoreSyncService = FirestoreSyncService(
      database: widget.lessonRepository.db,
      onApplied: _appViewModel.refresh,
    );
    _overlayController = ReviewOverlayController(
      viewModel: _activeReviewViewModel,
      onSessionSaved: _appViewModel.refresh,
      onError: _showInfo,
      onSessionRated: _maybeAskQuality,
    );
    unawaited(_appViewModel.refresh().then((_) => _maybeRecoverDraft()));
    unawaited(_overlayController.attach());
  }

  @override
  void dispose() {
    // Only take back the guard this shell installed, so a later shell's guard
    // is never cleared out from under it.
    if (WindowService.instance.confirmClose == _closeGuard) {
      WindowService.instance.confirmClose = null;
    }
    unawaited(_overlayController.detach());
    _appViewModel.dispose();
    _activeReviewViewModel.dispose();
    _tabController.dispose();
    super.dispose();
  }

  /// Stored rather than re-created on every read so [dispose] can compare it
  /// with what the window service holds.
  late final Future<bool> Function() _closeGuard = _confirmCloseDuringReview;

  Future<bool> _confirmCloseDuringReview() async {
    final review = _activeReviewViewModel;
    if (!review.isRunning) return true;
    // The autosave runs about every 30s; flush here so the promise in the copy
    // holds for the seconds between the last tick and this click.
    await review.saveDraftNow();
    if (!mounted) return false;
    return confirmCloseDuringActiveReview(
      context,
      lessonName: review.lesson?.name ?? 'این جلسه',
      elapsed: review.elapsed,
    );
  }

  // --- Keyboard ---------------------------------------------------------

  Map<ShortcutActivator, VoidCallback> get _shortcuts => {
        const SingleActivator(LogicalKeyboardKey.enter, control: true):
            _toggleSession,
        const SingleActivator(LogicalKeyboardKey.keyP, control: true):
            _togglePause,
        const SingleActivator(LogicalKeyboardKey.keyN, control: true):
            _addLesson,
        const SingleActivator(LogicalKeyboardKey.keyM, control: true):
            _manualEntry,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _focusSearch,
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () =>
            unawaited(_dataActions.exportCsv()),
        const SingleActivator(LogicalKeyboardKey.digit1, control: true): () =>
            _selectTab(0),
        const SingleActivator(LogicalKeyboardKey.digit2, control: true): () =>
            _selectTab(1),
        const SingleActivator(LogicalKeyboardKey.digit3, control: true): () =>
            _selectTab(2),
        const SingleActivator(LogicalKeyboardKey.f5): () =>
            unawaited(_appViewModel.refresh()),
      };

  void _toggleSession() {
    if (_activeReviewViewModel.isRunning) {
      unawaited(_stopSession());
    } else if (_appViewModel.selectedLesson != null) {
      _selectTab(0);
      _activeReviewViewModel.setLesson(_appViewModel.selectedLesson);
      _activeReviewViewModel.start();
    } else {
      _showInfo('ابتدا یک درس را انتخاب کنید.');
    }
  }

  void _togglePause() {
    if (!_activeReviewViewModel.isRunning) return;
    if (_activeReviewViewModel.isPaused) {
      _activeReviewViewModel.resume();
    } else {
      _activeReviewViewModel.pause();
    }
  }

  void _startQueuedReview(DueReview review) {
    final lessonId = review.lesson.lessonId;
    if (lessonId == null || _activeReviewViewModel.isRunning) return;
    _appViewModel.selectLesson(lessonId);
    _selectTab(0);
    _activeReviewViewModel.setLesson(review.lesson);
    _activeReviewViewModel.start(
      title: review.title,
      countsAsReview: true,
      sourceSessionId: review.sessionId,
    );
  }

  /// Settles the queue debt a timed session was launched from, after its
  /// save. Without this the source stays flagged beside the newly recorded
  /// row and the chain forks into two live links. Consumed once; a cancel
  /// clears the marker without touching the queue.
  Future<void> _settleTimedSource() async {
    final sourceId = _activeReviewViewModel.takeTimedSourceSessionId();
    if (sourceId == null) return;
    final error = await _appViewModel.removeQueuedReview(sourceId);
    if (error != null && mounted) _showInfo(error);
  }

  Future<void> _stopSession() async {
    final error = await _activeReviewViewModel.stop();
    await _appViewModel.refresh();
    if (!mounted) return;
    if (error != null) {
      _showInfo(error);
      return;
    }
    await _settleTimedSource();
    // The overlay path offers the rating through onSessionRated instead -
    // the take-once marker below guarantees exactly one prompt no matter
    // which stop path saved the session.
    await _maybeAskQuality();
  }

  /// The optional post-session self-rating. Only after a session flagged
  /// for the queue - that is the plan the adaptive intervals read - and
  /// skipped entirely when the saved row cannot be identified.
  ///
  /// The marker is consumed once, and a still-running session (a failed
  /// save restores the timer) never prompts - so the same session can never
  /// be rated twice and an unrelated one never gets rated by mistake.
  Future<void> _maybeAskQuality() async {
    if (_activeReviewViewModel.isRunning) return;
    final (sessionId, flagged) = _activeReviewViewModel.takeLastSavedSession();
    if (!flagged || sessionId == null || !mounted) return;
    final quality = await showQualityRatingDialog(context);
    if (quality == null || !mounted) return;
    final error = await _appViewModel.rateReview(sessionId, quality);
    if (error != null) _showInfo(error);
  }

  /// Refresh after the review tab's own stop button, then offer the rating
  /// for the session just saved.
  Future<void> _onReviewTabStopped() async {
    await _appViewModel.refresh();
    await _settleTimedSource();
    await _maybeAskQuality();
  }

  /// Offers to restore a session that was autosaved before the app was
  /// killed. Restoring never writes a row - the session is counted exactly
  /// once, on the later stop - and always resumes paused, so time the app
  /// was dead cannot inflate it.
  Future<void> _maybeRecoverDraft() async {
    if (!mounted || _activeReviewViewModel.isRunning) return;
    final draft = await const ActiveReviewDraftService().load();
    if (draft == null || !mounted) return;
    if (draft.activeSecondsAtSave < 5) {
      await const ActiveReviewDraftService().clear();
      return;
    }
    final lessons = _appViewModel.lessons;
    final matches = lessons.where((l) => l.lessonId == draft.lessonId).toList();
    if (matches.isEmpty) {
      await const ActiveReviewDraftService().clear();
      return;
    }
    final lesson = matches.first;
    final recover = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('بازیابی سشن ناتمام؟'),
        content: Text(
          '«${lesson.name}» ${faDuration(draft.activeSecondsAtSave)} '
          'از ${faDate(draft.sessionStartedAt)} ناتمام ماند.\n'
          'بازیابی می‌شود و در حالت مکث ادامه می‌دهید؛ '
          'تا «پایان» را نزنید چیزی ثبت نمی‌شود.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('دور انداختن'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('بازیابی سشن'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (recover == true) {
      _appViewModel.selectLesson(lesson.lessonId!);
      _activeReviewViewModel.restoreFromDraft(draft, lesson);
      _selectTab(0);
      _showInfo('سشن ناتمام بازیابی شد و در حالت مکث است.');
    } else {
      await const ActiveReviewDraftService().clear();
    }
  }

  void _focusSearch() {
    _selectTab(1);
    // The history tab may only just have been built by the tab switch above.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _historyTabKey.currentState?.focusSearch(),
    );
  }

  Future<void> _showShortcuts() async {
    const rows = <(String, String)>[
      ('Ctrl + Enter', 'شروع یا پایان مرور'),
      ('Ctrl + P', 'توقف موقت / ادامه'),
      ('Ctrl + N', 'افزودن درس'),
      ('Ctrl + M', 'ثبت مرور دستی'),
      ('Ctrl + F', 'جست‌وجو در تاریخچه'),
      ('Ctrl + S', 'خروجی CSV'),
      ('Ctrl + ۱ / ۲ / ۳', 'مرور / تاریخچه / آمار'),
      ('F5', 'بارگیری دوباره'),
    ];
    await showAppInfoDialog(
      context,
      title: 'میان‌برهای صفحه‌کلید',
      width: 360,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Expanded(child: Text(row.$2)),
                  Text(
                    row.$1,
                    style: Theme.of(context)
                        .textTheme
                        .labelLarge
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  // --- Lessons ----------------------------------------------------------

  Future<void> _addLesson() async {
    await showLessonDialog(context, viewModel: _appViewModel);
  }

  Future<void> _editLesson() async {
    final lesson = _appViewModel.selectedLesson;
    if (lesson == null) return;
    await showLessonDialog(context, viewModel: _appViewModel, lesson: lesson);
  }

  Future<void> _archiveLesson() async {
    final lesson = _appViewModel.selectedLesson;
    if (lesson == null) return;
    final confirmed = await showConfirmationDialog(
      context,
      title: 'بایگانی درس',
      message: 'درس «${lesson.name}» بایگانی شود؟ از فهرست فعال پنهان می‌شود، '
          'اما سابقهٔ مرور آن حفظ خواهد شد.',
      confirmLabel: 'بایگانی',
    );
    if (confirmed) {
      final error = await _appViewModel.archiveLesson(lesson.lessonId!);
      if (error != null) _showInfo(error);
    }
  }

  /// The archive's way back: before this dialog an archived lesson was
  /// unreachable from every screen.
  Future<void> _showArchivedLessons() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => ListenableBuilder(
        listenable: _appViewModel,
        builder: (context, _) => ArchivedLessonsDialog(
          lessons: _appViewModel.archivedLessons,
          onRestore: _restoreLesson,
          onClose: () => Navigator.of(dialogContext).pop(),
        ),
      ),
    );
  }

  Future<void> _restoreLesson(int lessonId) async {
    final error = await _appViewModel.restoreLesson(lessonId);
    _showInfo(error ?? 'درس بازگردانی شد و دوباره در فهرست فعال است.');
  }

  Future<void> _deleteLesson() async {
    final lesson = _appViewModel.selectedLesson;
    if (lesson == null) return;
    final count =
        _appViewModel.statsByLessonId[lesson.lessonId]?.reviewCount ?? 0;
    final confirmed = await showConfirmationDialog(
      context,
      title: 'حذف درس',
      // A lesson delete is a soft delete that keeps a synchronizable tombstone,
      // so nothing is actually erased. Now that the period and heatmap queries
      // join `lessons`, the promise below is finally true of every figure in
      // the app rather than only the all-time totals.
      message: 'درس «${lesson.name}» و ${faNum(count)} مرور آن از فهرست‌ها و '
          'آمار حذف می‌شوند. این کار از داخل برنامه قابل بازگشت نیست.',
      confirmLabel: 'حذف',
      isDestructive: true,
    );
    if (confirmed) {
      final error = await _appViewModel.deleteLesson(lesson.lessonId!);
      if (error != null) _showInfo(error);
    }
  }

  Future<void> _manualEntry() async {
    if (_appViewModel.lessons.isEmpty) {
      _showInfo('ابتدا یک درس اضافه کنید.');
      return;
    }
    await showManualReviewDialog(
      context,
      viewModel: _appViewModel,
      lessons: _appViewModel.lessons,
      initialLessonId: _appViewModel.selectedLessonId,
    );
  }

  // --- Data actions -----------------------------------------------------

  Future<void> _openSyncCenter() async {
    final applied = await showDialog<bool>(
      context: context,
      builder: (_) => SyncCenterDialog(service: _firestoreSyncService),
    );
    if (applied == true && mounted) {
      await _appViewModel.refresh();
    }
  }

  Future<void> _showDiagnostics() async {
    final path = AppLogger.instance.logFilePath;
    await showAppInfoDialog(
      context,
      title: 'گزارش تشخیصی',
      width: 460,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'رویدادها و خطاهای برنامه در این فایل ثبت می‌شوند. هنگام '
            'گزارش یک مشکل، محتوای آن را همراه پیام خود بفرستید.',
          ),
          const SizedBox(height: 12),
          SelectableText(
            path ?? 'فایل گزارش هنوز ساخته نشده است.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
      actions: [
        if (path != null)
          TextButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: path));
              Navigator.of(context).pop();
              _showInfo('مسیر فایل گزارش کپی شد.');
            },
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: const Text('کپی مسیر'),
          ),
      ],
    );
  }

  /// Opens the smart-recommendation persona picker. The measured archetype
  /// rides along as a hint only; the choice itself is the user's. A success
  /// snackbar names the picked persona so the change is confirmed in words,
  /// not silence.
  Future<void> _pickPersona() async {
    final picked = await showPersonaDialog(
      context,
      current: _appViewModel.studyPersona,
      measured: _appViewModel.analyticsInsights?.studyArchetype,
    );
    if (picked == null) return;
    final error = await _appViewModel.setStudyPersona(picked);
    if (error != null) {
      _showInfo(error);
    } else {
      _showInfo('پیش‌تنظیم پیشنهادها به «${personaLabel(picked)}» تغییر کرد.');
    }
  }

  void _showInfo(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  // --- Menu -------------------------------------------------------------

  static const List<_MenuEntry> _menuEntries = [
    _MenuEntry(
      action: _MenuAction.reviewCloudSync,
      icon: Icons.sync_alt_rounded,
      label: 'بازبینی همگام‌سازی',
    ),
    _MenuEntry(
      action: _MenuAction.edit,
      icon: Icons.edit_outlined,
      label: 'ویرایش درس',
      needsSelection: true,
      dividerBefore: true,
    ),
    _MenuEntry(
      action: _MenuAction.archive,
      icon: Icons.archive_outlined,
      label: 'بایگانی درس',
      needsSelection: true,
    ),
    _MenuEntry(
      action: _MenuAction.archivedLessons,
      icon: Icons.inventory_2_outlined,
      label: 'درس‌های بایگانی‌شده',
    ),
    _MenuEntry(
      action: _MenuAction.delete,
      icon: Icons.delete_outline,
      label: 'حذف درس',
      needsSelection: true,
    ),
    _MenuEntry(
      action: _MenuAction.importCsv,
      icon: Icons.upload_file_outlined,
      label: 'ورود CSV',
      dividerBefore: true,
    ),
    _MenuEntry(
      action: _MenuAction.exportCsv,
      icon: Icons.description_outlined,
      label: 'خروجی CSV',
    ),
    _MenuEntry(
      action: _MenuAction.exportExcel,
      icon: Icons.grid_on_outlined,
      label: 'خروجی Excel',
    ),
    _MenuEntry(
      action: _MenuAction.exportBackup,
      icon: Icons.save_outlined,
      label: 'پشتیبان کامل (JSON)',
    ),
    _MenuEntry(
      action: _MenuAction.importBackup,
      icon: Icons.restore_outlined,
      label: 'بازیابی پشتیبان',
    ),
    _MenuEntry(
      action: _MenuAction.cycleTheme,
      icon: Icons.brightness_6_outlined,
      label: 'تغییر پوسته',
      narrowOnly: true,
    ),
    _MenuEntry(
      action: _MenuAction.persona,
      icon: Icons.tune_rounded,
      label: 'پیش‌تنظیم پیشنهادها',
      dividerBefore: true,
    ),
    _MenuEntry(
      action: _MenuAction.shortcuts,
      icon: Icons.keyboard_outlined,
      label: 'میان‌برهای صفحه‌کلید',
    ),
    _MenuEntry(
      action: _MenuAction.diagnostics,
      icon: Icons.bug_report_outlined,
      label: 'گزارش تشخیصی',
    ),
  ];

  void _handleMenuAction(_MenuAction action) {
    switch (action) {
      case _MenuAction.edit:
        _editLesson();
        break;
      case _MenuAction.archive:
        _archiveLesson();
        break;
      case _MenuAction.archivedLessons:
        _showArchivedLessons();
        break;
      case _MenuAction.delete:
        _deleteLesson();
        break;
      case _MenuAction.persona:
        _pickPersona();
        break;
      case _MenuAction.importCsv:
        _dataActions.importCsv(context);
        break;
      case _MenuAction.exportCsv:
        _dataActions.exportCsv();
        break;
      case _MenuAction.exportExcel:
        _dataActions.exportExcel();
        break;
      case _MenuAction.exportBackup:
        _dataActions.exportBackup();
        break;
      case _MenuAction.importBackup:
        _dataActions.importBackup(context);
        break;
      case _MenuAction.reviewCloudSync:
        _openSyncCenter();
        break;
      case _MenuAction.cycleTheme:
        widget.onCycleThemeMode();
        break;
      case _MenuAction.shortcuts:
        _showShortcuts();
        break;
      case _MenuAction.diagnostics:
        _showDiagnostics();
        break;
    }
  }

  List<PopupMenuEntry<_MenuAction>> _menuItems(
    bool hasSelection, {
    required bool narrow,
  }) {
    final items = <PopupMenuEntry<_MenuAction>>[];
    for (final entry in _menuEntries) {
      if (entry.narrowOnly && !narrow) continue;
      if (entry.dividerBefore && items.isNotEmpty) {
        items.add(const PopupMenuDivider());
      }
      items.add(
        PopupMenuItem<_MenuAction>(
          value: entry.action,
          enabled: !entry.needsSelection || hasSelection,
          child: ListTile(
            leading: Icon(
              entry.action == _MenuAction.cycleTheme
                  ? _themeModeIcon()
                  : entry.icon,
            ),
            title: Text(
              entry.action == _MenuAction.cycleTheme
                  ? 'پوسته: ${_themeModeLabel()}'
                  : entry.label,
            ),
          ),
        ),
      );
    }
    return items;
  }

  IconData _themeModeIcon() {
    switch (widget.themeMode) {
      case ThemeMode.light:
        return Icons.light_mode_outlined;
      case ThemeMode.dark:
        return Icons.dark_mode_outlined;
      case ThemeMode.system:
        return Icons.brightness_auto_outlined;
    }
  }

  String _themeModeLabel() {
    switch (widget.themeMode) {
      case ThemeMode.light:
        return 'روشن';
      case ThemeMode.dark:
        return 'تیره';
      case ThemeMode.system:
        return 'سیستم';
    }
  }

  // --- Layout -----------------------------------------------------------

  /// [inDrawer] controls whether picking a lesson (or tapping "add") should
  /// also close the enclosing Drawer - only relevant on narrow screens.
  Widget _buildSidebar(BuildContext sidebarContext, {required bool inDrawer}) {
    return ValueListenableBuilder<bool>(
      valueListenable: _activeReviewViewModel.interactionLocked,
      // The highlight follows the tab: the selection scopes the review tab
      // only, so it is shown there and nowhere else. Listening to the tab
      // controller keeps the sidebar honest while the tab animates.
      builder: (context, locked, _) => ListenableBuilder(
        listenable: _tabController,
        builder: (context, _) => LessonSidebar(
          lessons: _appViewModel.lessons,
          statsByLessonId: _appViewModel.statsByLessonId,
          selectedLessonId: _appViewModel.selectedLessonId,
          selectionActive: _tabController.index == 0,
          enabled: !locked,
          onSelect: (id) {
            _appViewModel.selectLesson(id);
            if (inDrawer) Scaffold.of(sidebarContext).closeDrawer();
          },
          onAdd: () {
            if (inDrawer) Scaffold.of(sidebarContext).closeDrawer();
            _addLesson();
          },
        ),
      ),
    );
  }

  void _selectTab(int index) {
    if (_tabController.index == index) return;
    _tabController.animateTo(
      index,
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOutCubic,
    );
  }

  Widget _buildTabs() {
    return TabBarView(
      controller: _tabController,
      physics: const NeverScrollableScrollPhysics(),
      children: [
        ReviewTab(
          viewModel: _activeReviewViewModel,
          selectedLesson: _appViewModel.selectedLesson,
          scheduledReviews: _appViewModel.scheduledReviews,
          dailyPlan: _appViewModel.dailyPlan,
          now: widget.now,
          // The same models the queue schedules with, so the retention
          // preview projects on this learner's own forgetting curve.
          fsrs: _appViewModel.fsrs,
          fsrsByLesson: _appViewModel.fsrsByLesson,
          onDueReviewSelected: _appViewModel.selectLesson,
          onDueReviewStarted: _startQueuedReview,
          onReviewCompleted: _appViewModel.completeQueuedReview,
          onReviewCompletionUndone: _appViewModel.undoCompleteQueuedReview,
          reviewIntervalsDays: _appViewModel.reviewIntervalsDays,
          onReviewIntervalsChanged: _appViewModel.setReviewIntervals,
          targetRetention: _appViewModel.targetRetention,
          onTargetRetentionChanged: _appViewModel.setTargetRetention,
          dailyGoalMinutes: _appViewModel.dailyGoalMinutes,
          onDailyGoalChanged: _appViewModel.setDailyGoalMinutes,
          overallStats: _appViewModel.overallStats,
          onStopped: _onReviewTabStopped,
          onReviewDeleted: _appViewModel.removeQueuedReview,
          onManualEntry: _manualEntry,
        ),
        HistoryTab(
          key: _historyTabKey,
          viewModel: _appViewModel,
          onMessage: _showInfo,
        ),
        StatisticsTab(
          stats: _appViewModel.overallStats,
          dailyActivity: _appViewModel.dailyActivity,
          sessionDigests: _appViewModel.sessionDigests,
          // Active first, then archived: the page's rows must add up to the
          // window total, which already counts archived sessions.
          lessons: [
            ..._appViewModel.lessons,
            ..._appViewModel.archivedLessons,
          ],
          insights: _appViewModel.analyticsInsights,
          dailyGoalMinutes: _appViewModel.dailyGoalMinutes,
          calibration: _appViewModel.memoryCalibration,
          flaggedSessions: _appViewModel.recentFlaggedSessions,
          reviewIntervalRounds: _appViewModel.reviewIntervalsDays.length,
        ),
      ],
    );
  }

  List<Widget> _wideActions(bool hasSelection) {
    final colors = Theme.of(context).colorScheme;
    // Header chrome prints, it does not float: hairline-outlined squares,
    // no tinted fills. The border is the affordance; the ink does the rest.
    final subtleButtonStyle = IconButton.styleFrom(
      foregroundColor: colors.onSurfaceVariant,
      backgroundColor: Colors.transparent,
      fixedSize: const Size(44, 44),
      padding: EdgeInsets.zero,
      side: BorderSide(color: colors.outlineVariant),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );

    return [
      IconButton(
        onPressed: () => showVersionInfoDialog(context),
        icon: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Image.asset(
            'assets/images/app_icon.png',
            width: 30,
            height: 30,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.high,
          ),
        ),
        tooltip: 'اطلاعات برنامه',
        style: IconButton.styleFrom(
          backgroundColor: Colors.transparent,
          fixedSize: const Size(44, 44),
          padding: const EdgeInsets.all(4),
          side: BorderSide(color: colors.outlineVariant),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
      const SizedBox(width: 6),
      IconButton(
        onPressed: widget.onCycleThemeMode,
        icon: Icon(_themeModeIcon(), size: 20),
        tooltip: 'پوستهٔ ${_themeModeLabel()}؛ برای تغییر کلیک کنید',
        style: subtleButtonStyle,
      ),
      const SizedBox(width: 6),
      Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: Ink(
          decoration: BoxDecoration(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: PopupMenuButton<_MenuAction>(
            tooltip: 'تنظیمات و داده‌ها',
            padding: EdgeInsets.zero,
            icon: Icon(
              Icons.settings_outlined,
              size: 20,
              color: colors.onSurfaceVariant,
            ),
            onSelected: _handleMenuAction,
            itemBuilder: (context) => _menuItems(hasSelection, narrow: false),
          ),
        ),
      ),
      const SizedBox(width: 8),
    ];
  }

  List<Widget> _narrowActions(bool hasSelection) {
    return [
      IconButton(
        onPressed: () => showVersionInfoDialog(context),
        icon: const Icon(Icons.info_outline_rounded),
        tooltip: 'اطلاعات برنامه',
      ),
      PopupMenuButton<_MenuAction>(
        onSelected: _handleMenuAction,
        itemBuilder: (context) => _menuItems(hasSelection, narrow: true),
      ),
    ];
  }

  /// The masthead's height at the current text scale.
  ///
  /// It used to be a fixed 64. At 200% the wordmark and its dateline need 68
  /// between them, so the fixed box clipped the second line - the golden run
  /// caught it as a 4px RenderFlex overflow. Measured, not guessed, like
  /// every other box on this screen that has to hold scaled text.
  double _headerHeight({
    required bool compact,
    required TextTheme textTheme,
  }) {
    final scaler = MediaQuery.textScalerOf(context);
    double lineHeight(TextStyle? style, String sample) {
      final painter = TextPainter(
        text: TextSpan(text: sample, style: style),
        textDirection: TextDirection.rtl,
        textScaler: scaler,
      )..layout();
      return painter.height;
    }

    final title = lineHeight(
      textTheme.titleSmall?.copyWith(height: 1.2, fontWeight: FontWeight.w800),
      'ردیاب مرور مطالعه',
    );
    final dateline = compact
        ? 0.0
        : lineHeight(
            textTheme.labelSmall?.copyWith(height: 1.4, fontSize: 12),
            'سه‌شنبه ۲۶ آبان ۱۴۰۵',
          );
    final measured = title + dateline + _headerBreathingRoom;
    return measured < _headerMinHeight ? _headerMinHeight : measured;
  }

  static const double _headerMinHeight = 64;
  static const double _headerBreathingRoom = 8;

  Widget _buildDesktopHeader({
    required bool hasSelection,
    required bool compact,
  }) {
    // The action cluster stays anchored at the top edge. Reserve its lane so
    // the centered navigation can never render beneath it on smaller desktop
    // windows.
    final actionLaneWidth = compact ? 120.0 : 230.0;
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    // The masthead's dateline: the edition date of the sheet, in the Jalali
    // calendar the whole app reads. Hidden on compact widths, where the
    // wordmark alone keeps the header honest.
    final today = Jalali.fromDateTime(widget.now ?? DateTime.now());
    final dateline = toPersianDigits(
      '${Jalali.weekDayNames[today.weekDay - 1]} '
      '${today.day} ${today.monthName} ${today.year}',
    );
    return SizedBox(
      height: _headerHeight(compact: compact, textTheme: textTheme),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border(bottom: BorderSide(color: colors.outlineVariant)),
        ),
        child: Stack(
          children: [
            Positioned.fill(
              left: actionLaneWidth,
              child: Center(
                child: AnimatedBuilder(
                  animation: _tabController,
                  builder: (context, _) => DesktopGlassNavigationPill(
                    tabs: const [
                      GlassNavTab(icon: Icons.timer_outlined, label: 'مرور'),
                      GlassNavTab(
                        icon: Icons.history_outlined,
                        label: 'تاریخچه',
                      ),
                      GlassNavTab(
                        icon: Icons.bar_chart_outlined,
                        label: 'آمار',
                      ),
                    ],
                    selectedIndex: _tabController.index,
                    onTabSelected: _selectTab,
                  ),
                ),
              ),
            ),
            // The masthead's imprint: wordmark over dateline, at the reading
            // start of the sheet. Pure type - the app icon already lives in
            // the action lane, and the header needs no second mark.
            Positioned.directional(
              textDirection: TextDirection.rtl,
              start: 24,
              top: 0,
              bottom: 0,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'ردیاب مرور مطالعه',
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: colors.onSurface,
                        height: 1.2,
                      ),
                    ),
                    if (!compact)
                      Text(
                        dateline,
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontSize: 12,
                          height: 1.4,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 12,
              top: 12,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                textDirection: TextDirection.ltr,
                children: compact
                    ? _narrowActions(hasSelection)
                    : _wideActions(hasSelection),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDesktopContent({
    required BuildContext context,
    required bool hasSelection,
    required bool compact,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      children: [
        _buildDesktopHeader(hasSelection: hasSelection, compact: compact),
        Expanded(
          child: Row(
            children: [
              SizedBox(
                width: compact ? 264 : 304,
                child: DecoratedBox(
                  // The lesson column is part of the paper, not a panel on
                  // it: same surface, separated by the single end hairline.
                  decoration: BoxDecoration(
                    border: BorderDirectional(
                      end: BorderSide(color: colors.outlineVariant),
                    ),
                  ),
                  child: _buildSidebar(context, inDrawer: false),
                ),
              ),
              VerticalDivider(width: 1, color: colors.outlineVariant),
              Expanded(child: _buildTabs()),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: _shortcuts,
      child: Focus(
        autofocus: true,
        child: ListenableBuilder(
          // Timer ticks are published on a separate ValueListenable, so the
          // shell only rebuilds when application data changes.
          listenable: _appViewModel,
          builder: (context, _) {
            final hasSelection = _appViewModel.selectedLesson != null;
            final isInitialLoad =
                _appViewModel.isLoading && _appViewModel.lessons.isEmpty;
            final windowWidth = MediaQuery.sizeOf(context).width;
            final isNarrow = windowWidth < AppBreakpoints.narrow;
            final isCompactDesktop =
                windowWidth < AppBreakpoints.compactDesktop;

            return Scaffold(
              floatingActionButton: isNarrow
                  ? ValueListenableBuilder<bool>(
                      valueListenable: _activeReviewViewModel.interactionLocked,
                      builder: (context, locked, _) => AnimatedBuilder(
                        animation: _tabController,
                        builder: (context, _) {
                          return LiquidGlassNavBar(
                            tabs: const [
                              GlassNavTab(icon: Icons.timer, label: 'مرور'),
                              GlassNavTab(
                                icon: Icons.history,
                                label: 'تاریخچه',
                              ),
                              GlassNavTab(icon: Icons.bar_chart, label: 'آمار'),
                            ],
                            selectedIndex: _tabController.index,
                            onTabSelected: _selectTab,
                            actionIcon: Icons.add_rounded,
                            actionTooltip: 'افزودن درس',
                            onAction: locked ? null : _addLesson,
                          );
                        },
                      ),
                    )
                  : null,
              floatingActionButtonLocation:
                  FloatingActionButtonLocation.centerFloat,
              appBar: isNarrow
                  ? AppBar(
                      title: const Text('ردیاب مرور مطالعه'),
                      actions: _narrowActions(hasSelection),
                    )
                  : null,
              // Scaffold auto-adds the AppBar's hamburger icon whenever a
              // drawer is supplied, and omits it when this is null.
              drawer: isNarrow
                  ? Drawer(
                      child: SafeArea(
                        child: Builder(
                          builder: (drawerContext) =>
                              _buildSidebar(drawerContext, inDrawer: true),
                        ),
                      ),
                    )
                  : null,
              // The paper itself: one flat surface. The old radial glow
              // belonged to the glass era - the observatory sheet is matte,
              // and every layer on it separates by hairlines, not tints.
              body: Stack(
                children: [
                  Positioned.fill(
                    child: isInitialLoad
                        ? const SkeletonList(count: 5, itemHeight: 96)
                        : _appViewModel.loadError != null
                            // Used to be a bare centred Text with no way
                            // forward except restarting the app.
                            ? ErrorStateView(
                                message: _appViewModel.loadError!,
                                onRetry: _appViewModel.refresh,
                              )
                            : isNarrow
                                ? _buildTabs()
                                : _buildDesktopContent(
                                    context: context,
                                    hasSelection: hasSelection,
                                    compact: isCompactDesktop,
                                  ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
