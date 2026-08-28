import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../data/lesson_repository.dart';
import '../data/review_repository.dart';
import '../services/auto_import_service.dart';
import '../services/export_service.dart';
import '../services/firestore_sync_service.dart';
import '../services/import_service.dart';
import '../view_models/active_review_view_model.dart';
import '../view_models/app_view_model.dart';
import '../widgets/confirmation_dialog.dart';
import '../widgets/desktop_glass_navigation_pill.dart';
import '../widgets/history_tab.dart';
import '../widgets/lesson_dialog.dart';
import '../widgets/lesson_sidebar.dart';
import '../widgets/liquid_glass_nav_bar.dart';
import '../widgets/manual_review_dialog.dart';
import '../widgets/review_tab.dart';
import '../widgets/statistics_tab.dart';
import '../widgets/sync_center_dialog.dart';
import '../widgets/version_info_dialog.dart';

/// Below this width the persistent sidebar becomes a Drawer and the AppBar
/// actions collapse into a single overflow menu. Matches Material's
/// standard "compact" window-size-class breakpoint (phones in portrait are
/// almost always under this; tablets and desktop windows are almost always
/// over it).
const double _narrowBreakpoint = 760;
const double _compactDesktopBreakpoint = 1100;

enum _MenuAction {
  edit,
  archive,
  delete,
  importCsv,
  exportCsv,
  exportExcel,
  enableAutoSync,
  reviewCloudSync,
  cycleTheme,
}

/// Folder Syncthing keeps in sync with the "Study OS" recorder's Downloads
/// folder on Windows. Must match the folder name picked in the Syncthing
/// Android app - see the auto-sync setup notes.
const String _autoSyncFolderPath = '/storage/emulated/0/Download/StudyOS_Sync';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.lessonRepository,
    required this.reviewRepository,
    required this.themeMode,
    required this.onCycleThemeMode,
  });

  final LessonRepository lessonRepository;
  final ReviewRepository reviewRepository;
  final ThemeMode themeMode;
  final VoidCallback onCycleThemeMode;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AppViewModel _appViewModel;
  late final ActiveReviewViewModel _activeReviewViewModel;
  late final TabController _tabController;
  late final AutoImportService _autoImportService;
  late final FirestoreSyncService _firestoreSyncService;
  final _exportService = const ExportService();
  WindowController? _reviewOverlayWindow;
  bool _reviewOverlayVisible = false;

  // View-model notifications are also emitted by the one-second timer. Queue
  // window work so two overlapping callbacks cannot create two overlay engines.
  Future<void> _reviewOverlaySerial = Future<void>.value();

  bool get _supportsReviewOverlay =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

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
    _autoImportService = AutoImportService(folderPath: _autoSyncFolderPath);
    _firestoreSyncService = FirestoreSyncService(
      database: widget.lessonRepository.db,
      onApplied: _appViewModel.refresh,
    );
    _appViewModel.refresh();
    if (_supportsReviewOverlay) {
      _activeReviewViewModel.addListener(_syncReviewOverlay);
      _setupReviewOverlayChannel();
    }

    WidgetsBinding.instance.addObserver(this);
    // Picks up anything Syncthing already synced while the app was closed -
    // silent, so it never interrupts opening the app with a permission
    // prompt; that only happens when the user explicitly turns this on via
    // the menu (see _enableAutoSync).
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkAutoImport());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_supportsReviewOverlay) {
      _activeReviewViewModel.removeListener(_syncReviewOverlay);
    }
    if (_reviewOverlayVisible) {
      _reviewOverlayWindow?.hide();
    }
    _appViewModel.dispose();
    _activeReviewViewModel.dispose();
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _setupReviewOverlayChannel() async {
    final mainWindow = await WindowController.fromCurrentEngine();
    await mainWindow.setWindowMethodHandler((call) async {
      if (call.method != 'review_command') return null;
      final command = (call.arguments as Map?)?['command'] as String?;
      switch (command) {
        case 'pause':
          _activeReviewViewModel.pause();
        case 'resume':
          _activeReviewViewModel.resume();
        case 'stop':
          await _hideAllReviewOverlays();
          final error = await _activeReviewViewModel.stop();
          await _appViewModel.refresh();
          if (error != null && mounted) _showInfo(error);
      }
      return null;
    });
  }

  void _syncReviewOverlay() {
    if (!_supportsReviewOverlay) return;
    _reviewOverlaySerial = _reviewOverlaySerial
        .catchError((_) {})
        .then<void>((_) => _updateReviewOverlayNow());
  }

  Future<void> _updateReviewOverlayNow() async {
    if (!_activeReviewViewModel.isRunning) {
      await _hideAllReviewOverlays();
      return;
    }

    final overlay = await _ensureSingleReviewOverlay();
    if (!_reviewOverlayVisible) {
      await overlay.show();
      _reviewOverlayVisible = true;
    }
    await overlay.invokeMethod('review_state', {
      'lessonName': _activeReviewViewModel.lesson?.name ?? 'مرور',
      'sessionTitle': _activeReviewViewModel.sessionTitle,
      'elapsedSeconds': _activeReviewViewModel.elapsed.inSeconds,
      'paused': _activeReviewViewModel.isPaused,
    });
  }

  Future<WindowController> _ensureSingleReviewOverlay() async {
    final allWindows = await WindowController.getAll();
    final overlays = allWindows
        .where((window) => window.arguments == 'review-overlay')
        .toList(growable: false);

    WindowController? selected = _reviewOverlayWindow;
    if (selected != null &&
        !overlays.any((window) => window.windowId == selected!.windowId)) {
      selected = null;
    }
    selected ??= overlays.isNotEmpty ? overlays.last : null;
    selected ??= await WindowController.create(
      const WindowConfiguration(
          arguments: 'review-overlay', hiddenAtLaunch: true),
    );

    for (final overlay in overlays) {
      if (overlay.windowId != selected.windowId) await overlay.hide();
    }
    _reviewOverlayWindow = selected;
    return selected;
  }

  Future<void> _hideAllReviewOverlays() async {
    final allWindows = await WindowController.getAll();
    for (final overlay in allWindows) {
      if (overlay.arguments == 'review-overlay') await overlay.hide();
    }
    _reviewOverlayVisible = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Covers switching back from Syncthing (or anywhere else) after the
      // file has just landed, without the user having to reopen the app.
      _checkAutoImport();
    }
  }

  Future<void> _openSyncCenter() async {
    final applied = await showDialog<bool>(
      context: context,
      builder: (_) => SyncCenterDialog(service: _firestoreSyncService),
    );
    if (applied == true && mounted) {
      await _appViewModel.refresh();
    }
  }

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
      title: 'Archive lesson',
      message: 'Archive "${lesson.name}"? It will be hidden from the active '
          'list, but its history is kept.',
      confirmLabel: 'Archive',
    );
    if (confirmed) {
      final error = await _appViewModel.archiveLesson(lesson.lessonId!);
      if (error != null) _showInfo(error);
    }
  }

  Future<void> _deleteLesson() async {
    final lesson = _appViewModel.selectedLesson;
    if (lesson == null) return;
    final count =
        _appViewModel.statsByLessonId[lesson.lessonId]?.reviewCount ?? 0;
    final confirmed = await showConfirmationDialog(
      context,
      title: 'Delete lesson',
      message: 'Permanently delete "${lesson.name}" and its $count review '
          'session${count == 1 ? '' : 's'}? This cannot be undone.',
      confirmLabel: 'Delete',
      isDestructive: true,
    );
    if (confirmed) {
      final error = await _appViewModel.deleteLesson(lesson.lessonId!);
      if (error != null) _showInfo(error);
    }
  }

  Future<void> _manualEntry() async {
    if (_appViewModel.lessons.isEmpty) {
      _showInfo('Add a lesson first.');
      return;
    }
    await showManualReviewDialog(
      context,
      viewModel: _appViewModel,
      lessons: _appViewModel.lessons,
      initialLessonId: _appViewModel.selectedLessonId,
    );
  }

  Future<void> _importCsv() async {
    final confirmed = await showConfirmationDialog(
      context,
      title: 'Import CSV',
      message: 'This adds lessons and review sessions from the file into your '
          'data. Lessons are merged by name, and sessions that already '
          'exist (same lesson and start time) are skipped automatically '
          '- importing the same file twice is safe.',
      confirmLabel: 'Choose file',
    );
    if (!confirmed) return;

    try {
      final result = await _appViewModel.importCsv();
      if (result == null) return; // user cancelled the file picker
      _showInfo(_summarizeImport(result));
    } catch (e) {
      _showInfo('Import failed: $e');
    }
  }

  /// Silent check for a newer backup file in the Syncthing folder. Called
  /// on startup and app resume - never shows an error, since the user
  /// didn't ask for anything just by opening the app. [announceIfIdle]
  /// only matters for the explicit "Enable auto-sync" action below, so the
  /// user gets *some* confirmation even when there's nothing new yet.
  Future<void> _checkAutoImport({bool announceIfIdle = false}) async {
    if (!Platform.isAndroid) return;
    if (!await Permission.manageExternalStorage.isGranted) return;

    try {
      final file = await _autoImportService.findNewBackupFile();
      if (file == null) {
        if (announceIfIdle) _showInfo('Already up to date.');
        return;
      }
      final content = await file.readAsString();
      final result = await _appViewModel.importCsvContent(content);
      await _autoImportService.markImported(file);
      _showInfo('Auto-synced: ${_summarizeImport(result)}');
    } catch (e) {
      if (announceIfIdle) _showInfo('Auto-sync check failed: $e');
      // Otherwise silent - a background check failing shouldn't interrupt
      // the user; manual import via the menu still reports errors.
    }
  }

  /// One-time setup, reached from the overflow menu: requests the storage
  /// permission auto-sync needs, then runs an immediate check so the user
  /// sees it work right away instead of waiting for the next app resume.
  Future<void> _enableAutoSync() async {
    final status = await Permission.manageExternalStorage.request();
    if (!status.isGranted) {
      _showInfo(
        'Storage permission is needed for auto-sync. You can grant it '
        'later from the app\'s system settings page.',
      );
      return;
    }
    await _checkAutoImport(announceIfIdle: true);
  }

  String _summarizeImport(ImportResult result) {
    final parts = <String>[
      '${result.sessionsImported} session'
          '${result.sessionsImported == 1 ? '' : 's'} imported',
      '${result.totalLessonsTouched} lesson'
          '${result.totalLessonsTouched == 1 ? '' : 's'} '
          '(${result.lessonsCreated} new, ${result.lessonsMatched} merged)',
    ];
    if (result.sessionsSkippedDuplicate > 0) {
      parts.add(
        '${result.sessionsSkippedDuplicate} duplicate'
        '${result.sessionsSkippedDuplicate == 1 ? '' : 's'} skipped',
      );
    }
    if (result.rowsSkippedInvalid > 0) {
      parts.add(
        '${result.rowsSkippedInvalid} invalid row'
        '${result.rowsSkippedInvalid == 1 ? '' : 's'} skipped',
      );
    }
    return parts.join(' \u00b7 ');
  }

  Future<void> _exportCsv() async {
    final sessions = await widget.reviewRepository.getAll();
    if (sessions.isEmpty) {
      _showInfo('There is no review history yet.');
      return;
    }
    try {
      final saved = await _exportService.exportCsv(sessions);
      if (saved) _showInfo('Exported to CSV.');
    } catch (e) {
      _showInfo('Export failed: $e');
    }
  }

  Future<void> _exportExcel() async {
    final sessions = await widget.reviewRepository.getAll();
    if (sessions.isEmpty) {
      _showInfo('There is no review history yet.');
      return;
    }
    try {
      final saved = await _exportService.exportExcel(sessions);
      if (saved) _showInfo('Exported to Excel.');
    } catch (e) {
      _showInfo('Export failed: $e');
    }
  }

  void _showInfo(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  /// [inDrawer] controls whether picking a lesson (or tapping "add") should
  /// also close the enclosing Drawer - only relevant on narrow screens,
  /// where the sidebar lives inside one.
  Widget _buildSidebar(BuildContext sidebarContext, {required bool inDrawer}) {
    return ValueListenableBuilder<bool>(
      valueListenable: _activeReviewViewModel.interactionLocked,
      builder: (context, locked, _) => LessonSidebar(
        lessons: _appViewModel.lessons,
        statsByLessonId: _appViewModel.statsByLessonId,
        selectedLessonId: _appViewModel.selectedLessonId,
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
          dueReviews: _appViewModel.dueReviews,
          onDueReviewSelected: _appViewModel.selectLesson,
          dailyGoalMinutes: _appViewModel.dailyGoalMinutes,
          onDailyGoalChanged: _appViewModel.setDailyGoalMinutes,
          overallStats: _appViewModel.overallStats,
          onStopped: _appViewModel.refresh,
          onManualEntry: _manualEntry,
        ),
        HistoryTab(
          sessions: _appViewModel.historySessions,
          lessons: _appViewModel.lessons,
          filterLessonId: _appViewModel.historyFilterLessonId,
          onFilterChanged: _appViewModel.setHistoryFilter,
          onEdit: (sessionId, lessonId, start, end, {title}) async {
            final error = await _appViewModel.updateReviewSession(
              sessionId,
              lessonId,
              start,
              end,
              title: title,
            );
            if (error != null) _showInfo(error);
            return error;
          },
          onDelete: (id) async {
            final error = await _appViewModel.deleteReviewSession(id);
            if (error != null) _showInfo(error);
          },
        ),
        StatisticsTab(
          stats: _appViewModel.overallStats,
          dailyActivity: _appViewModel.dailyActivity,
          insights: _appViewModel.analyticsInsights,
          dailyGoalMinutes: _appViewModel.dailyGoalMinutes,
        ),
      ],
    );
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

  List<Widget> _wideActions(bool hasSelection) {
    final colors = Theme.of(context).colorScheme;
    final subtleButtonStyle = IconButton.styleFrom(
      foregroundColor: colors.onSurfaceVariant,
      backgroundColor: colors.surfaceContainerHighest.withValues(alpha: 0.52),
      fixedSize: const Size(40, 40),
      padding: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    );

    return [
      IconButton(
        onPressed: () => showVersionInfoDialog(context),
        icon: ClipRRect(
          borderRadius: BorderRadius.circular(10),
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
          backgroundColor:
              colors.surfaceContainerHighest.withValues(alpha: 0.72),
          fixedSize: const Size(40, 40),
          padding: const EdgeInsets.all(4),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
      ),
      const SizedBox(width: 6),
      IconButton(
        onPressed: () => _selectTab(2),
        icon: const Icon(Icons.auto_awesome_outlined, size: 20),
        tooltip: 'بینش‌های شخصی',
        style: subtleButtonStyle,
      ),
      const SizedBox(width: 6),
      Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: Ink(
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest.withValues(alpha: 0.52),
            borderRadius: BorderRadius.circular(14),
          ),
          child: PopupMenuButton<_MenuAction>(
            tooltip: 'تنظیمات و داده‌ها',
            padding: EdgeInsets.zero,
            icon: Icon(
              Icons.settings_outlined,
              size: 20,
              color: colors.onSurfaceVariant,
            ),
            onSelected: (action) {
              switch (action) {
                case _MenuAction.edit:
                  _editLesson();
                  break;
                case _MenuAction.archive:
                  _archiveLesson();
                  break;
                case _MenuAction.delete:
                  _deleteLesson();
                  break;
                case _MenuAction.importCsv:
                  _importCsv();
                  break;
                case _MenuAction.exportCsv:
                  _exportCsv();
                  break;
                case _MenuAction.exportExcel:
                  _exportExcel();
                  break;
                case _MenuAction.enableAutoSync:
                  _enableAutoSync();
                  break;
                case _MenuAction.reviewCloudSync:
                  _openSyncCenter();
                  break;
                case _MenuAction.cycleTheme:
                  widget.onCycleThemeMode();
                  break;
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: _MenuAction.cycleTheme,
                child: ListTile(
                  leading: Icon(_themeModeIcon()),
                  title: Text('پوسته: ${_themeModeLabel()}'),
                ),
              ),
              const PopupMenuItem(
                value: _MenuAction.reviewCloudSync,
                child: ListTile(
                  leading: Icon(Icons.sync_alt_rounded),
                  title: Text('بازبینی همگام‌سازی'),
                ),
              ),
              PopupMenuItem(
                value: _MenuAction.edit,
                enabled: hasSelection,
                child: const ListTile(
                  leading: Icon(Icons.edit_outlined),
                  title: Text('ویرایش درس'),
                ),
              ),
              PopupMenuItem(
                value: _MenuAction.archive,
                enabled: hasSelection,
                child: const ListTile(
                  leading: Icon(Icons.archive_outlined),
                  title: Text('بایگانی درس'),
                ),
              ),
              PopupMenuItem(
                value: _MenuAction.delete,
                enabled: hasSelection,
                child: const ListTile(
                  leading: Icon(Icons.delete_outline),
                  title: Text('حذف درس'),
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: _MenuAction.importCsv,
                child: ListTile(
                  leading: Icon(Icons.upload_file_outlined),
                  title: Text('ورود CSV'),
                ),
              ),
              const PopupMenuItem(
                value: _MenuAction.exportCsv,
                child: ListTile(
                  leading: Icon(Icons.description_outlined),
                  title: Text('خروجی CSV'),
                ),
              ),
              const PopupMenuItem(
                value: _MenuAction.exportExcel,
                child: ListTile(
                  leading: Icon(Icons.grid_on_outlined),
                  title: Text('خروجی Excel'),
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: _MenuAction.enableAutoSync,
                child: ListTile(
                  leading: Icon(Icons.sync),
                  title: Text('فعال‌سازی همگام‌سازی خودکار از Downloads'),
                ),
              ),
            ],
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
        onSelected: (action) {
          switch (action) {
            case _MenuAction.edit:
              _editLesson();
              break;
            case _MenuAction.archive:
              _archiveLesson();
              break;
            case _MenuAction.delete:
              _deleteLesson();
              break;
            case _MenuAction.importCsv:
              _importCsv();
              break;
            case _MenuAction.exportCsv:
              _exportCsv();
              break;
            case _MenuAction.exportExcel:
              _exportExcel();
              break;
            case _MenuAction.enableAutoSync:
              _enableAutoSync();
              break;
            case _MenuAction.reviewCloudSync:
              _openSyncCenter();
              break;
            case _MenuAction.cycleTheme:
              widget.onCycleThemeMode();
              break;
          }
        },
        itemBuilder: (context) => [
          PopupMenuItem(
            value: _MenuAction.edit,
            enabled: hasSelection,
            child: const ListTile(
              leading: Icon(Icons.edit_outlined),
              title: Text('ویرایش درس'),
            ),
          ),
          PopupMenuItem(
            value: _MenuAction.archive,
            enabled: hasSelection,
            child: const ListTile(
              leading: Icon(Icons.archive_outlined),
              title: Text('بایگانی درس'),
            ),
          ),
          PopupMenuItem(
            value: _MenuAction.delete,
            enabled: hasSelection,
            child: const ListTile(
              leading: Icon(Icons.delete_outline),
              title: Text('حذف درس'),
            ),
          ),
          const PopupMenuDivider(),
          const PopupMenuItem(
            value: _MenuAction.importCsv,
            child: ListTile(
              leading: Icon(Icons.upload_file_outlined),
              title: Text('ورود CSV'),
            ),
          ),
          const PopupMenuItem(
            value: _MenuAction.exportCsv,
            child: ListTile(
              leading: Icon(Icons.description_outlined),
              title: Text('خروجی CSV'),
            ),
          ),
          const PopupMenuItem(
            value: _MenuAction.exportExcel,
            child: ListTile(
              leading: Icon(Icons.grid_on_outlined),
              title: Text('خروجی Excel'),
            ),
          ),
          const PopupMenuDivider(),
          PopupMenuItem(
            value: _MenuAction.cycleTheme,
            child: ListTile(
              leading: Icon(_themeModeIcon()),
              title: Text('پوسته: ${_themeModeLabel()}'),
            ),
          ),
          const PopupMenuItem(
            value: _MenuAction.reviewCloudSync,
            child: ListTile(
              leading: Icon(Icons.sync_alt_rounded),
              title: Text('بازبینی همگام‌سازی'),
            ),
          ),
          const PopupMenuItem(
            value: _MenuAction.enableAutoSync,
            child: ListTile(
              leading: Icon(Icons.sync),
              title: Text('فعال‌سازی همگام‌سازی خودکار از Downloads'),
            ),
          ),
        ],
      ),
    ];
  }

  Widget _buildDesktopHeader({
    required bool hasSelection,
    required bool compact,
  }) {
    // The action cluster stays anchored at the top edge. Reserve its lane so
    // the centered navigation pill can never render beneath it on smaller
    // desktop windows.
    final actionLaneWidth = compact ? 120.0 : 174.0;
    return SizedBox(
      height: 72,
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
                  themeIcon: _themeModeIcon(),
                  themeTooltip:
                      'پوستهٔ ${_themeModeLabel()} — برای تغییر کلیک کنید',
                  onThemeTap: widget.onCycleThemeMode,
                ),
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
                  decoration: BoxDecoration(
                    color: colors.surface.withValues(alpha: 0.56),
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
    return ListenableBuilder(
      // Timer ticks are handled inside the focused review controls. The shell
      // only rebuilds when application data changes, keeping desktop motion
      // smooth while a review session is running.
      listenable: _appViewModel,
      builder: (context, _) {
        final hasSelection = _appViewModel.selectedLesson != null;
        final isInitialLoad =
            _appViewModel.isLoading && _appViewModel.lessons.isEmpty;
        final windowWidth = MediaQuery.sizeOf(context).width;
        final isNarrow = windowWidth < _narrowBreakpoint;
        final isCompactDesktop = windowWidth < _compactDesktopBreakpoint;
        final colors = Theme.of(context).colorScheme;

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
                          GlassNavTab(icon: Icons.history, label: 'تاریخچه'),
                          GlassNavTab(icon: Icons.bar_chart, label: 'آمار'),
                        ],
                        selectedIndex: _tabController.index,
                        onTabSelected: (i) => _tabController.animateTo(i),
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
          // drawer is supplied, and omits it when this is null - no manual
          // wiring needed for open/close on the button side.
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
          body: Stack(
            children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0.7, -0.9),
                      radius: 1.25,
                      colors: [
                        colors.primaryContainer.withValues(alpha: 0.24),
                        colors.surface,
                      ],
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: isInitialLoad
                    ? const Center(child: CircularProgressIndicator())
                    : _appViewModel.loadError != null
                        ? Center(child: Text(_appViewModel.loadError!))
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
    );
  }
}
