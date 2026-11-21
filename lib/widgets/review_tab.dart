import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../core/formatting/fa_format.dart';
import '../core/layout/app_breakpoints.dart';
import 'confirmation_dialog.dart';
import 'daily_plan_sheet.dart';
import '../models/daily_plan.dart';
import '../models/due_review.dart';
import '../models/lesson.dart';
import '../models/session_goal_progress.dart';
import '../models/statistics.dart';
import '../services/review_schedule_preferences_service.dart';
import '../services/adaptive_memory_service.dart';
import '../services/fsrs.dart';
import '../services/retention_workload_service.dart';
import '../theme/app_theme.dart';
import '../utils/time_utils.dart';
import '../view_models/active_review_view_model.dart';
import 'session_goal_dialog.dart';

// Layout rules for this screen (keep them when editing):
//  * At most ONE surface level: the queue panel is the only boxed thing.
//    The session column (header, timer, form) sits directly on the page.
//  * The lesson accent colour is used for the timer, the primary button and
//    the "today" tab only. Everything else is neutral ColorScheme roles.
//    Red (colorScheme.error) is reserved for overdue.
//  * The primary action ("شروع مرور") must be visible without scrolling on a
//    ~720px-high window.
//  * Each fact appears once. The queue counts live in the tabs; the list below
//    only shows the selected tab's items.
//  * Never build one string out of Persian words + digits + separators and
//    hope bidi works. Put each piece in its own Text and pin sentences with
//    rtl() from fa_format.dart.

class ReviewTab extends StatefulWidget {
  const ReviewTab({
    super.key,
    required this.viewModel,
    required this.selectedLesson,
    this.lessons = const [],
    this.statsByLessonId = const {},
    this.onLessonSelected,
    this.onAddLesson,
    required this.scheduledReviews,
    required this.onDueReviewSelected,
    required this.onDueReviewStarted,
    required this.onReviewCompleted,
    required this.onReviewCompletionUndone,
    required this.reviewIntervalsDays,
    required this.onReviewIntervalsChanged,
    required this.targetRetention,
    required this.onTargetRetentionChanged,
    required this.dailyGoalMinutes,
    required this.onDailyGoalChanged,
    required this.overallStats,
    this.dailyPlan,
    this.now,
    this.fsrs,
    this.fsrsByLesson,
    required this.onStopped,
    required this.onReviewDeleted,
    required this.onManualEntry,
  });

  final ActiveReviewViewModel viewModel;
  final Lesson? selectedLesson;
  final List<Lesson> lessons;
  final Map<int, LessonStats> statsByLessonId;
  final ValueChanged<int>? onLessonSelected;
  final VoidCallback? onAddLesson;
  final List<DueReview> scheduledReviews;
  final ValueChanged<int> onDueReviewSelected;
  final ValueChanged<DueReview> onDueReviewStarted;
  final Future<({String? error, int? completedSessionId})> Function(
    DueReview review,
  ) onReviewCompleted;
  final Future<String?> Function({
    required int completedSessionId,
    required int? sourceSessionId,
  }) onReviewCompletionUndone;
  final List<int> reviewIntervalsDays;
  final Future<String?> Function(List<int>) onReviewIntervalsChanged;
  final double targetRetention;
  final Future<String?> Function(double) onTargetRetentionChanged;
  final int dailyGoalMinutes;
  final Future<String?> Function(int minutes) onDailyGoalChanged;
  final OverallStats? overallStats;
  final DailyPlan? dailyPlan;

  /// The clock the queue is bucketed and aged against. Left null the widget
  /// reads the wall clock; a golden test pins it so «N روز تأخیر» and the
  /// today/next buckets do not rot with the calendar.
  final DateTime? now;

  /// The memory model the queue schedules with, handed to the workload
  /// preview so a retention change is projected on the same decay the
  /// scheduler will actually use. Null keeps the published defaults.
  final FSRS? fsrs;
  final Map<int, FSRS>? fsrsByLesson;
  final Future<void> Function() onStopped;
  final Future<String?> Function(int sessionId) onReviewDeleted;
  final VoidCallback onManualEntry;

  @override
  State<ReviewTab> createState() => _ReviewTabState();
}

class _ReviewTabState extends State<ReviewTab> {
  final _titleController = TextEditingController();
  final _scrollController = ScrollController();
  bool _countsAsReview = false;
  bool _wasRunning = false;

  bool get _usesDesktopOverlay =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  @override
  void didUpdateWidget(covariant ReviewTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    final isRunningNow = widget.viewModel.isRunning;
    if (_wasRunning && !isRunningNow) {
      _resetReviewFormState();
    }
    _wasRunning = isRunningNow;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _resetReviewFormState() {
    if (_titleController.text.isNotEmpty || _countsAsReview) {
      _titleController.clear();
      _countsAsReview = false;
      if (mounted) setState(() {});
    }
  }

  void _startReview(ActiveReviewViewModel viewModel) {
    viewModel.setLesson(widget.selectedLesson);
    viewModel.start(
      title: _titleController.text,
      countsAsReview: _countsAsReview,
    );
    _resetReviewFormState();
  }

  /// Opens the target-duration picker. The goal is a preference, not a
  /// session event: picking one while the timer runs only changes what the
  /// progress meter measures.
  Future<void> _chooseSessionGoal(ActiveReviewViewModel viewModel) async {
    final minutes = await showSessionGoalDialog(
      context,
      initialMinutes: viewModel.sessionGoal.inMinutes,
    );
    if (minutes == null || !mounted) return;
    final error = await viewModel.setSessionGoalMinutes(minutes);
    if (error != null && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
    }
  }

  Future<void> _stopReview(ActiveReviewViewModel viewModel) async {
    final error = await viewModel.stop();
    if (!mounted) return;
    if (error == null) {
      _resetReviewFormState();
    }
    await widget.onStopped();
    if (!mounted) return;
    if (error != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final viewModel = widget.viewModel;

    return ListenableBuilder(
      listenable: viewModel,
      builder: (context, _) {
        final lesson =
            viewModel.isRunning ? viewModel.lesson : widget.selectedLesson;
        if (lesson == null) {
          return Center(
            child: Text(
              'یک درس را برای شروع مرور انتخاب کنید.',
              style: theme.textTheme.bodyLarge,
            ),
          );
        }

        final accent = lessonColor(lesson.lessonId);
        final today = widget.overallStats?.today;

        return LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= AppBreakpoints.narrow;
            // A 1366x720 window leaves ~625px under the top bar. Compact mode
            // tightens the gaps so the whole start form (button included)
            // fits without scrolling.
            final compact = constraints.maxHeight < 680;
            final verticalPadding = compact ? 20.0 : 32.0;
            final horizontalPadding = wide ? 32.0 : 20.0;
            // On phones the floating nav bar overlaps the bottom edge.
            final bottomPadding = wide ? verticalPadding : 156.0;
            final available = constraints.hasBoundedHeight
                ? constraints.maxHeight - verticalPadding - bottomPadding
                : 0.0;

            // Centred vertically when there is room, scrolls when there isn't.
            // Wrapped in an explicit Scrollbar so the thumb is draggable
            // with the mouse, not just the wheel.
            return Scrollbar(
              controller: _scrollController,
              thumbVisibility: true,
              child: SingleChildScrollView(
                controller: _scrollController,
                padding: EdgeInsets.fromLTRB(
                  horizontalPadding,
                  verticalPadding,
                  horizontalPadding,
                  bottomPadding,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: available > 0 ? available : 0,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(
                        // Start, not left: the page is RTL, so the
                        // lesson block belongs at the right edge.
                        alignment: AlignmentDirectional.centerStart,
                        child: _LessonHeader(
                          lesson: lesson,
                          accent: accent,
                          lessons: widget.lessons,
                          statsByLessonId: widget.statsByLessonId,
                          enabled: !viewModel.isRunning,
                          onSelect: widget.onLessonSelected,
                          onAdd: widget.onAddLesson,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: wide ? 960 : 480,
                          ),
                      child: wide
                          ? _desktopBody(
                              theme,
                              viewModel,
                              lesson,
                              accent,
                              today,
                              compact: compact,
                            )
                          : _mobileBody(
                              theme,
                              viewModel,
                              lesson,
                              accent,
                              today,
                            ),
                      ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _desktopBody(
    ThemeData theme,
    ActiveReviewViewModel viewModel,
    Lesson lesson,
    Color accent,
    PeriodSummary? today, {
    required bool compact,
  }) {
    final session = _sessionColumn(
      theme,
      viewModel,
      lesson,
      accent,
      today,
      gap: compact ? 12 : 20,
      inlineControls: false,
    );

    // While a session runs, show only the timer: no queue to distract.
    if (viewModel.isRunning) {
      return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: session,
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 5,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: session,
            ),
          ),
        ),
        const SizedBox(width: 40),
        Expanded(flex: 4, child: _reviewPlan(lesson, accent)),
      ],
    );
  }

  Widget _mobileBody(
    ThemeData theme,
    ActiveReviewViewModel viewModel,
    Lesson lesson,
    Color accent,
    PeriodSummary? today,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sessionColumn(
          theme,
          viewModel,
          lesson,
          accent,
          today,
              gap: 24,
          inlineControls: !_usesDesktopOverlay,
        ),
        if (!viewModel.isRunning) ...[
          const SizedBox(height: 28),
          _reviewPlan(lesson, accent),
        ],
      ],
    );
  }

  Widget _reviewPlan(Lesson lesson, Color accent) {
    return _ReviewPlanPanel(
      selectedLessonId: lesson.lessonId,
      accent: accent,
      scheduledReviews: widget.scheduledReviews,
      dailyPlan: widget.dailyPlan,
      overallStats: widget.overallStats,
      now: widget.now,
      fsrs: widget.fsrs,
      fsrsByLesson: widget.fsrsByLesson,
      reviewIntervalsDays: widget.reviewIntervalsDays,
      onReviewSelected: widget.onDueReviewSelected,
      onReviewStarted: widget.onDueReviewStarted,
      onReviewCompleted: widget.onReviewCompleted,
      onReviewCompletionUndone: widget.onReviewCompletionUndone,
      onReviewIntervalsChanged: widget.onReviewIntervalsChanged,
      targetRetention: widget.targetRetention,
      onTargetRetentionChanged: widget.onTargetRetentionChanged,
      onReviewDeleted: widget.onReviewDeleted,
    );
  }

  /// Header + timer + either the start form or the running controls.
  Widget _sessionColumn(
    ThemeData theme,
    ActiveReviewViewModel viewModel,
    Lesson lesson,
    Color accent,
    PeriodSummary? today, {
    required double gap,
    required bool inlineControls,
  }) {
    final running = viewModel.isRunning;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (running && viewModel.sessionTitle.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            viewModel.sessionTitle,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: accent,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
        SizedBox(height: gap),
        _TimerPanel(
          elapsed: viewModel.elapsedListenable,
          startedAt: viewModel.sessionStartedAt,
          accent: accent,
          running: running,
          paused: viewModel.isPaused,
          sessionGoal: viewModel.sessionGoal,
        ),
        SizedBox(height: gap),
        if (running)
          ..._runningControls(theme, viewModel, inlineControls: inlineControls)
        else
          ..._startControls(theme, viewModel, accent, today, gap: gap),
      ],
    );
  }

  List<Widget> _startControls(
    ThemeData theme,
    ActiveReviewViewModel viewModel,
    Color accent,
    PeriodSummary? today, {
    required double gap,
  }) {
    final colors = theme.colorScheme;
    // White on the lighter lesson colours measured as low as 3.85:1.
    final onAccent =
        ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
            ? Colors.white
            : Colors.black87;

    return [
      TextField(
        key: const ValueKey('review_title_field'),
        controller: _titleController,
        textInputAction: TextInputAction.done,
        maxLength: 80,
        decoration: InputDecoration(
          labelText: 'عنوان این مرور (اختیاری)',
          hintText: 'مثلاً مشتق، جلسهٔ ۲',
          prefixIcon: const Icon(Icons.drive_file_rename_outline_rounded),
          counterText: '',
          // An explicit outline so it reads as an input, not a disabled button.
          filled: false,
          enabledBorder: _outline(colors.outline.withValues(alpha: 0.55), 1),
          focusedBorder: _outline(accent, 2),
        ),
      ),
      const SizedBox(height: 12),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        // Flexible, not Center: at 200% the label is wider than the page and
        // a centred chip would hang off both edges instead of wrapping.
        children: [
          Flexible(
            child: FilterChip(
              label: const Text('این جلسه در صف مرور محاسبه شود'),
              selected: _countsAsReview,
              onSelected: (value) => setState(() => _countsAsReview = value),
              // An explicit on/off icon: without it the unselected chip is a grey
              // pill that reads as a button, not a toggle.
              showCheckmark: false,
              avatar: Icon(
                _countsAsReview
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 18,
                color: _countsAsReview ? accent : colors.onSurfaceVariant,
              ),
              selectedColor: accent.withValues(alpha: 0.16),
              side: BorderSide(
                color: _countsAsReview ? accent : colors.outlineVariant,
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      _SessionGoalControl(
        minutes: viewModel.sessionGoal.inMinutes,
        onPressed: () => _chooseSessionGoal(viewModel),
      ),
      const SizedBox(height: 12),
      FilledButton.icon(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(54),
          backgroundColor: accent,
          foregroundColor: onAccent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          textStyle: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        onPressed: () => _startReview(viewModel),
        icon: const Icon(Icons.play_arrow_rounded, size: 22),
        label: const Text('شروع مرور'),
      ),
      const SizedBox(height: 4),
      Center(
        child: TextButton.icon(
          onPressed: widget.onManualEntry,
          icon: const Icon(Icons.edit_calendar_outlined, size: 18),
          label: const Text('ثبت مرور دستی'),
        ),
      ),
      // The goal is its own card now; a rule between them was a second
      // separator doing the same job.
      SizedBox(height: gap),
      _DailyGoal(
        today: today,
        goalMinutes: widget.dailyGoalMinutes,
        accent: accent,
        onGoalChanged: widget.onDailyGoalChanged,
      ),
    ];
  }

  List<Widget> _runningControls(
    ThemeData theme,
    ActiveReviewViewModel viewModel, {
    required bool inlineControls,
  }) {
    final colors = theme.colorScheme;
    return [
      _SessionGoalControl(
        minutes: viewModel.sessionGoal.inMinutes,
        onPressed: () => _chooseSessionGoal(viewModel),
      ),
      const SizedBox(height: 10),
      if (inlineControls)
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed:
                    viewModel.isPaused ? viewModel.resume : viewModel.pause,
                icon: Icon(
                  viewModel.isPaused
                      ? Icons.play_arrow_rounded
                      : Icons.pause_rounded,
                ),
                label: Text(viewModel.isPaused ? 'ادامه' : 'توقف موقت'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: colors.error,
                  foregroundColor: colors.onError,
                ),
                onPressed: () => _stopReview(viewModel),
                icon: const Icon(Icons.stop_rounded),
                label: const Text('پایان'),
              ),
            ),
          ],
        )
      else
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              viewModel.isPaused
                  ? Icons.pause_circle_outline_rounded
                  : Icons.timer_outlined,
              size: 18,
              color: viewModel.isPaused
                  ? colors.tertiary
                  : colors.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                viewModel.isPaused
                    ? 'مرور متوقف است؛ از کنترل شناور ادامه دهید.'
                    : 'مرور در حال اجراست؛ کنترل‌ها پایینِ سمت راست هستند.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      const SizedBox(height: 12),
      Center(
        child: TextButton.icon(
          onPressed: () {
            viewModel.cancel();
            _resetReviewFormState();
          },
          icon: const Icon(Icons.close_rounded, size: 18),
          label: const Text('لغو بدون ذخیره'),
        ),
      ),
    ];
  }
}

OutlineInputBorder _outline(Color color, double width) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.sm),
      borderSide: BorderSide(color: color, width: width),
    );

// ---------------------------------------------------------------------------
// Session column pieces
// ---------------------------------------------------------------------------

/// The selected lesson at the page's top-left. The avatar is the menu:
/// picking another lesson is a dropdown, not a permanent column.
class _LessonHeader extends StatelessWidget {
  const _LessonHeader({
    required this.lesson,
    required this.accent,
    required this.lessons,
    required this.statsByLessonId,
    required this.enabled,
    required this.onSelect,
    required this.onAdd,
  });

  final Lesson lesson;
  final Color accent;
  final List<Lesson> lessons;
  final Map<int, LessonStats> statsByLessonId;
  final bool enabled;
  final ValueChanged<int>? onSelect;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final all = lessons.isEmpty ? [lesson] : lessons;
    return MenuAnchor(
      // The old lesson column, as a menu: one row per lesson with the two
      // facts that used to sit beside it.
      menuChildren: [
        for (final item in all)
          MenuItemButton(
            onPressed: !enabled || onSelect == null || item.lessonId == null
                ? null
                : () => onSelect!(item.lessonId!),
            leadingIcon: _LessonAvatar(
              lesson: item,
              accent: lessonColor(item.lessonId),
              radius: 16,
            ),
            trailingIcon: item.lessonId == lesson.lessonId
                ? Icon(Icons.check_rounded, size: 18, color: colors.primary)
                : null,
            child: _LessonMenuLabel(
              lesson: item,
              stats: item.lessonId == null
                  ? null
                  : statsByLessonId[item.lessonId],
            ),
          ),
        if (onAdd != null) ...[
          const Divider(height: 1),
          MenuItemButton(
            onPressed: enabled ? onAdd : null,
            leadingIcon: const Icon(Icons.add_rounded, size: 18),
            child: const Text('افزودن درس'),
          ),
        ],
      ],
      builder: (context, controller, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'انتخاب درس',
            onPressed: enabled
                ? () =>
                      controller.isOpen ? controller.close() : controller.open()
                : null,
            style: IconButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: onLessonColor(accent),
              fixedSize: const Size(44, 44),
              padding: EdgeInsets.zero,
              shape: const CircleBorder(),
            ),
            icon: Text(
              lessonInitial(lesson.name),
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'درس جاری',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                Text(
                  lesson.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LessonAvatar extends StatelessWidget {
  const _LessonAvatar({
    required this.lesson,
    required this.accent,
    required this.radius,
  });

  final Lesson lesson;
  final Color accent;
  final double radius;

  @override
  Widget build(BuildContext context) => CircleAvatar(
    radius: radius,
    backgroundColor: accent,
    foregroundColor: onLessonColor(accent),
    child: Text(
      lessonInitial(lesson.name),
      style: const TextStyle(fontWeight: FontWeight.w700),
    ),
  );
}

class _LessonMenuLabel extends StatelessWidget {
  const _LessonMenuLabel({required this.lesson, required this.stats});

  final Lesson lesson;
  final LessonStats? stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reviewCount = stats?.reviewCount ?? 0;
    final studySeconds = stats?.studySeconds ?? 0;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 240),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            lesson.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              color: colors.onSurface,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            faDotJoin([
              '${faNum(reviewCount)} مرور',
              'مطالعه ${faDurationPlain(studySeconds)}',
            ]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _TimerPanel extends StatelessWidget {
  const _TimerPanel({
    required this.elapsed,
    required this.startedAt,
    required this.accent,
    required this.running,
    required this.paused,
    required this.sessionGoal,
  });

  /// The only thing that changes per tick. Subscribing here instead of letting
  /// the view model's `notifyListeners()` drive the whole tab keeps the rest of
  /// the screen from rebuilding once a second.
  final ValueListenable<Duration> elapsed;
  final DateTime? startedAt;
  final Color accent;
  final bool running;
  final bool paused;
  final Duration sessionGoal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final idle = !running;
    final statusColor = idle
        ? colors.onSurfaceVariant
        : paused
        ? colors.tertiary
        : accent;
    final status = idle
        ? 'آمادهٔ شروع'
        : paused
        ? 'زمان‌سنج متوقف است'
        : 'در حال مرور';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TimerRule(tone: statusColor, muted: idle),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _StatusDot(color: statusColor, hollow: idle),
            const SizedBox(width: 8),
            // Flexible, not a bare Text: at 200% text the Persian status line
            // is wider than the session column on its own.
            Flexible(
              child: Text(
                status,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: statusColor,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        ValueListenableBuilder<Duration>(
          valueListenable: elapsed,
          builder: (context, value, _) {
            final progress = SessionGoalProgress(
              elapsed: value,
              goal: sessionGoal,
            );
            final start = startedAt;
            final goalLabel =
                'هدف این جلسه ${faMinutes(sessionGoal.inSeconds)}';
            final caption = idle
                ? 'با «شروع مرور» زمان‌سنج به کار می‌افتد.'
                : start == null
                ? goalLabel
                : faDotJoin(['شروع ${faTime(start)}', goalLabel]);
            final tone = idle
                ? colors.onSurfaceVariant
                : paused
                ? colors.tertiary
                : accent;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                // The wash is painted behind the figure, not around it: the
                // page stays a single sheet while the live number gets a
                // little air. It is brightest in the running state, quiet
                // when idle, and changes with pause/reached tone.
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      radius: 0.82,
                      colors: [
                        tone.withValues(alpha: idle ? 0.05 : 0.15),
                        tone.withValues(alpha: 0),
                      ],
                      stops: const [0, 1],
                    ),
                  ),
                  // FittedBox, not a fixed size: a doubled text scale must not
                  // push the readout past the session column.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: _StopwatchReadout(
                      duration: value,
                      tone: tone,
                      style: theme.textTheme.displayMedium?.copyWith(
                        fontSize: running ? 64 : 46,
                        fontWeight: FontWeight.w700,
                        color: tone,
                        // Stops the readout jittering as digit widths change.
                        fontFeatures: const [FontFeature.tabularFigures()],
                        height: 1.06,
                        // Vazirmatn's Persian zero carries wide side
                        // bearings; a touch of negative tracking keeps the
                        // clock from reading as a row of separate rings at
                        // display size.
                        letterSpacing: running ? -1.5 : -1,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  caption,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
                // A session counts toward its own target, not only toward the
                // day: the remaining time is the number the user is watching,
                // and it must be visible before the session ends.
                if (running) ...[
                  const SizedBox(height: 14),
                  _SessionGoalProgressView(progress: progress, tone: tone),
                ],
              ],
            );
          },
        ),
      ],
    );
  }
}

/// The page's section rule, shortened to an accent stroke at the leading
/// edge. It gives the timer a top edge without introducing a surface.
class _TimerRule extends StatelessWidget {
  const _TimerRule({required this.tone, required this.muted});

  final Color tone;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        Container(
          width: muted ? 32 : 52,
          height: 2,
          color: tone.withValues(alpha: muted ? 0.55 : 1),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            height: 1,
            color: colors.onSurface.withValues(alpha: 0.22),
          ),
        ),
      ],
    );
  }
}

/// A live indicator that reads as an instrument lamp rather than a bullet.
class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.color, required this.hollow});

  final Color color;
  final bool hollow;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 14,
      height: 14,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Center(
          child: Container(
            width: hollow ? 4.5 : 6,
            height: hollow ? 4.5 : 6,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: hollow ? Colors.transparent : color,
              border: hollow ? Border.all(color: color, width: 1.2) : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// A compact, tappable statement of the session's target. The same control
/// is shown before the session starts and while it runs, so the goal can be
/// changed at either moment without hunting through a settings screen.
class _SessionGoalControl extends StatelessWidget {
  const _SessionGoalControl({required this.minutes, required this.onPressed});

  final int minutes;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Tooltip(
        message: 'تغییر هدف این جلسه',
        child: TextButton(
          style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
          onPressed: onPressed,
          // A hand-built Row, not TextButton.icon: the icon variant hands its
          // label unbounded width, and at 200% text the long Persian goal
          // overflowed the session column. The Flexible label wraps or
          // ellipsizes instead.
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.flag_outlined, size: 18),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  rtl('هدف جلسه: ${faMinutes(minutes * 60)}'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Remaining time, percent and a ruler for the session's own target.
///
/// Reaching the goal is a state to announce, not an action to take: nothing
/// here stops or records the session, and the sheet says so in words so the
/// user is never left wondering why the clock kept running.
class _SessionGoalProgressView extends StatelessWidget {
  const _SessionGoalProgressView({required this.progress, required this.tone});

  final SessionGoalProgress progress;

  /// The timer's current tone: accent while running, tertiary while paused.
  /// The goal state overrides it with the positive tone at 100%.
  final Color tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reached = progress.reached;
    final gaugeTone = reached ? ChartColors.positive : tone;
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );

    final visual = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            if (reached) ...[
              Icon(Icons.emoji_events_outlined, size: 18, color: tone),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: Text(
                reached
                    ? 'هدف این جلسه کامل شد'
                    : rtl(
                        '${faDurationPlain(progress.remainingSeconds)} مانده',
                      ),
                style: theme.textTheme.labelLarge?.copyWith(
                  color: reached ? gaugeTone : colors.onSurface,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              faPercent(progress.percent),
              style: theme.textTheme.labelLarge?.copyWith(
                color: gaugeTone,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 7),
        // A ruler, not a loading bar: the goal is a length of time, so the
        // progress reads as measured ticks with a cursor at the live edge.
        SizedBox(
          height: 24,
          child: CustomPaint(
            painter: _GoalGaugePainter(
              value: progress.fraction,
              tone: gaugeTone,
              track: theme.brightness == Brightness.dark
                  ? colors.outlineVariant
                  : colors.outline.withValues(alpha: 0.35),
              rtl: Directionality.of(context) == TextDirection.rtl,
            ),
          ),
        ),
        if (reached) ...[
          const SizedBox(height: 8),
          Text(
            'جلسه خودکار تمام نشد؛ هر وقت خواستید «پایان و ثبت» را بزنید.',
            style: quiet,
          ),
        ],
      ],
    );

    return Semantics(
      container: true,
      liveRegion: reached,
      label: reached
          ? 'هدف این جلسه کامل شد؛ جلسه ادامه دارد.'
          : 'هدف این جلسه ${faPercent(progress.percent)}؛ '
                '${faDurationPlain(progress.remainingSeconds)} مانده',
      child: ExcludeSemantics(child: visual),
    );
  }
}

/// The clock's three groups, with the separators set quieter than the digits.
/// The full `faStopwatch` string is kept as the plain text of the rich span;
/// only its presentation is split, so Persian digits, order and copy stay
/// intact.
class _StopwatchReadout extends StatelessWidget {
  const _StopwatchReadout({
    required this.duration,
    required this.tone,
    required this.style,
  });

  final Duration duration;
  final Color tone;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final base = style ?? const TextStyle();
    final baseSize = base.fontSize ?? 64;
    final parts = faStopwatch(duration).split(':');
    if (parts.length != 3) {
      return Text(faStopwatch(duration), style: base);
    }
    final colonStyle = base.copyWith(
      fontSize: baseSize * 0.5,
      fontWeight: FontWeight.w500,
      letterSpacing: 0,
      color: tone.withValues(alpha: 0.5),
    );
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: parts[0], style: base),
          TextSpan(text: ':', style: colonStyle),
          TextSpan(text: parts[1], style: base),
          TextSpan(text: ':', style: colonStyle),
          TextSpan(text: parts[2], style: base),
        ],
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      softWrap: false,
      style: base,
    );
  }
}

/// Thirty-two measured ticks with a cursor at the live edge. Filled from the
/// reading edge (right in Persian) to the current fraction, with every fourth
/// tick slightly taller so the ruler has a rhythm. Painted, not laid out: the
/// gauge redraws once a second and should not rebuild a row of widgets.
class _GoalGaugePainter extends CustomPainter {
  const _GoalGaugePainter({
    required this.value,
    required this.tone,
    required this.track,
    required this.rtl,
  });

  final double value;
  final Color tone;
  final Color track;
  final bool rtl;

  static const _tickCount = 32;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final fraction = value.clamp(0.0, 1.0).toDouble();
    final gap = size.width / _tickCount;
    final strokeWidth = (gap * 0.3).clamp(1.4, 2.4).toDouble();
    final filled = (fraction * _tickCount).ceil();
    final trackPaint = Paint()
      ..color = track
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    final fillPaint = Paint()
      ..color = tone
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    final baselineY = size.height - 1;

    // The hairline the ticks stand on makes the row read as one measure
    // rather than as a row of unrelated bars.
    canvas.drawLine(
      Offset(0, baselineY),
      Offset(size.width, baselineY),
      Paint()
        ..color = track.withValues(alpha: 0.65)
        ..strokeWidth = 1,
    );

    for (var i = 0; i < _tickCount; i++) {
      final x = rtl ? size.width - gap * (i + 0.5) : gap * (i + 0.5);
      final tall = i % 4 == 0;
      final height = (baselineY - 2) * (tall ? 0.82 : 0.52);
      final top = baselineY - height;
      canvas.drawLine(
        Offset(x, top),
        Offset(x, baselineY),
        i < filled ? fillPaint : trackPaint,
      );
    }

    if (fraction > 0) {
      final cursorX = rtl
          ? size.width - size.width * fraction
          : size.width * fraction;
      final clamped = cursorX
          .clamp(strokeWidth, size.width - strokeWidth)
          .toDouble();
      canvas.drawCircle(Offset(clamped, 2.2), 2.2, Paint()..color = tone);
    }
  }

  @override
  bool shouldRepaint(covariant _GoalGaugePainter oldDelegate) =>
      oldDelegate.value != value ||
      oldDelegate.tone != tone ||
      oldDelegate.track != track ||
      oldDelegate.rtl != rtl;
}

/// Goal progress as one quiet row: title, ruler, one line of numbers.

class _DailyGoal extends StatelessWidget {
  const _DailyGoal({
    required this.today,
    required this.goalMinutes,
    required this.accent,
    required this.onGoalChanged,
  });

  final PeriodSummary? today;
  final int goalMinutes;
  final Color accent;
  final Future<String?> Function(int minutes) onGoalChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reviewCount = today?.reviewCount ?? 0;
    final studiedSeconds = today?.totalSeconds ?? 0;
    final targetSeconds = goalMinutes * 60;
    final progress =
        studiedSeconds >= targetSeconds ? 1.0 : studiedSeconds / targetSeconds;
    final remainingSeconds = (targetSeconds - studiedSeconds).clamp(
      0,
      targetSeconds,
    );
    final isComplete = studiedSeconds >= targetSeconds;
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                isComplete
                    ? Icons.emoji_events_outlined
                    : Icons.track_changes_outlined,
                size: 18,
                color: accent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isComplete ? 'هدف امروز تکمیل شد' : 'هدف روزانهٔ مطالعه',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton.icon(
                style:
                    TextButton.styleFrom(visualDensity: VisualDensity.compact),
                onPressed: () => _chooseGoal(context),
                icon: const Icon(Icons.tune_rounded, size: 16),
                label: const Text('تنظیم'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: progress,
            minHeight: 8,
            borderRadius: BorderRadius.circular(99),
            color: accent,
            backgroundColor: colors.outlineVariant.withValues(alpha: 0.6),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              // These are Persian sentences with numerals in them: never force
              // LTR on the Text (that scrambled "۰ث از ۴۸۰ دقیقه" before). Pin
              // the whole sentence RTL with rtl() from fa_format instead, and
              // keep each sentence in its own Text so they can't reorder each
              // other.
              Expanded(
                child: Text(
                  // Minutes, floored, exactly like the HUD's goal sentence: a
                  // fresh goal used to read «۰ث از ۳۰ دقیقه».
                  rtl(
                    '${faNum(studiedSeconds ~/ 60)} از '
                    '${faNum(goalMinutes)} دقیقه',
                  ),
                  style: quiet,
                ),
              ),
              Text(
                rtl(
                  isComplete
                      ? '${faNum(reviewCount)} مرور'
                      : '${faDurationPlain(remainingSeconds)} مانده',
                ),
                style: quiet,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _chooseGoal(BuildContext context) async {
    const options = [15, 30, 45, 60, 90, 120, 180];
    final selected = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('تنظیم هدف روزانه'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('مدت هدف مطالعهٔ روزانه را انتخاب کنید.'),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                for (final minutes in options)
                  ChoiceChip(
                    label: Text('${faNum(minutes)} دقیقه'),
                    selected: minutes == goalMinutes,
                    onSelected: (_) => Navigator.of(dialogContext).pop(minutes),
                  ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('انصراف'),
          ),
        ],
      ),
    );
    if (selected != null) {
      final error = await onGoalChanged(selected);
      if (error != null && context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error)));
      }
    }
  }
}

// ---------------------------------------------------------------------------
// Review queue
// ---------------------------------------------------------------------------

enum _QueueBucket { overdue, today, upcoming }

class _ReviewPlanPanel extends StatefulWidget {
  const _ReviewPlanPanel({
    required this.selectedLessonId,
    required this.accent,
    required this.scheduledReviews,
    required this.dailyPlan,
    required this.overallStats,
    required this.reviewIntervalsDays,
    required this.onReviewSelected,
    required this.onReviewStarted,
    required this.onReviewCompleted,
    required this.onReviewCompletionUndone,
    required this.onReviewIntervalsChanged,
    required this.targetRetention,
    required this.onTargetRetentionChanged,
    required this.onReviewDeleted,
    this.now,
    this.fsrs,
    this.fsrsByLesson,
  });

  final int? selectedLessonId;
  final Color accent;
  final List<DueReview> scheduledReviews;
  final DailyPlan? dailyPlan;
  final OverallStats? overallStats;
  final List<int> reviewIntervalsDays;

  /// The memory model the queue schedules with - see [ReviewTab.fsrs].
  final FSRS? fsrs;
  final Map<int, FSRS>? fsrsByLesson;
  final ValueChanged<int> onReviewSelected;
  final ValueChanged<DueReview> onReviewStarted;
  final Future<({String? error, int? completedSessionId})> Function(
    DueReview review,
  ) onReviewCompleted;
  final Future<String?> Function({
    required int completedSessionId,
    required int? sourceSessionId,
  }) onReviewCompletionUndone;
  final Future<String?> Function(List<int>) onReviewIntervalsChanged;
  final double targetRetention;
  final Future<String?> Function(double) onTargetRetentionChanged;
  final Future<String?> Function(int sessionId) onReviewDeleted;

  /// See `ReviewTab.now`.
  final DateTime? now;

  @override
  State<_ReviewPlanPanel> createState() => _ReviewPlanPanelState();
}

class _ReviewPlanPanelState extends State<_ReviewPlanPanel> {
  static const _collapsedCount = 4;

  List<TextEditingController> _intervalControllers = [];

  bool _settingsExpanded = false;
  String? _validationMessage;
  bool _isSaving = false;
  double? _draftTargetRetention;

  /// The tab the user picked. While null, the panel shows the most urgent
  /// non-empty bucket (overdue, then today, then upcoming).
  _QueueBucket? _chosen;
  bool _showAll = false;

  // This panel sits inside a ListenableBuilder, so bucketing the plan in
  // build() would re-walk the whole list on every rebuild. Recomputed only
  // when the data or the local calendar day changes.
  List<DueReview> _overdue = const [];
  List<DueReview> _dueToday = const [];
  List<DueReview> _upcoming = const [];
  DateTime? _bucketedForDay;

  @override
  void initState() {
    super.initState();
    _replaceControllers(widget.reviewIntervalsDays);
    _rebucket();
  }

  @override
  void didUpdateWidget(covariant _ReviewPlanPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reviewIntervalsDays != widget.reviewIntervalsDays) {
      _replaceControllers(widget.reviewIntervalsDays);
    }
    if (oldWidget.selectedLessonId != widget.selectedLessonId) {
      _chosen = null;
      _showAll = false;
    }
    if (!identical(oldWidget.scheduledReviews, widget.scheduledReviews) ||
        oldWidget.selectedLessonId != widget.selectedLessonId) {
      _rebucket();
    }
  }

  void _rebucket() {
    final startOfToday = localMidnight(widget.now ?? DateTime.now());
    final startOfTomorrow = addLocalDays(startOfToday, 1);
    final overdue = <DueReview>[];
    final dueToday = <DueReview>[];
    final upcoming = <DueReview>[];
    final selectedReviews = widget.scheduledReviews.where(
      (review) =>
          widget.selectedLessonId == null ||
          review.lesson.lessonId == widget.selectedLessonId,
    );
    for (final review in selectedReviews) {
      if (review.dueAt.isBefore(startOfToday)) {
        overdue.add(review);
      } else if (review.dueAt.isBefore(startOfTomorrow)) {
        dueToday.add(review);
      } else {
        upcoming.add(review);
      }
    }
    _overdue = overdue;
    _dueToday = dueToday;
    _upcoming = upcoming;
    _bucketedForDay = startOfToday;
  }

  /// Keeps the buckets correct across a midnight rollover while the app stays
  /// open, without recomputing them on every rebuild.
  void _rebucketIfDayChanged() {
    if (_bucketedForDay != localMidnight(widget.now ?? DateTime.now())) {
      _rebucket();
    }
  }

  List<DueReview> _reviewsOf(_QueueBucket bucket) => switch (bucket) {
        _QueueBucket.overdue => _overdue,
        _QueueBucket.today => _dueToday,
        _QueueBucket.upcoming => _upcoming,
      };

  _QueueBucket get _activeBucket {
    final chosen = _chosen;
    if (chosen != null) return chosen;
    if (_overdue.isNotEmpty) return _QueueBucket.overdue;
    if (_dueToday.isNotEmpty) return _QueueBucket.today;
    if (_upcoming.isNotEmpty) return _QueueBucket.upcoming;
    return _QueueBucket.today;
  }

  String _emptyTextOf(_QueueBucket bucket) => switch (bucket) {
        _QueueBucket.overdue => 'موردی عقب نیفتاده است',
        _QueueBucket.today => 'برای امروز موردی ثبت نشده است',
        _QueueBucket.upcoming => 'مرور آینده‌ای برنامه‌ریزی نشده است',
      };

  /// One honest line under the list explaining where the interval came
  /// from, shown only when the active bucket has adaptive items. A single
  /// sentence covers the bucket because mixing per-row sources would read
  /// like a settings page, not a queue.
  String? _intervalSourceLine(_QueueBucket bucket, List<DueReview> reviews) {
    if (reviews.isEmpty) return null;
    final sources = reviews
        .map((review) => review.intervalSource)
        .whereType<AdaptiveIntervalSource>()
        .toSet();
    if (sources.isEmpty) return null;
    if (sources.length == 1) {
      return switch (sources.single) {
        AdaptiveIntervalSource.rated =>
          'فاصله‌ها بر اساس بازخورد مرورهای قبلی تنظیم شده‌اند.',
        AdaptiveIntervalSource.implied =>
          'فاصله‌ها بر اساس فاصلهٔ واقعی مرورهای قبلی تنظیم شده‌اند.',
        AdaptiveIntervalSource.firstReview ||
        AdaptiveIntervalSource.baseInterval =>
          'فاصله‌ها مطابق فاصله‌های پایهٔ شما هستند.',
      };
    }
    return 'فاصلهٔ هر درس بر اساس سابقهٔ خودش تنظیم شده است.';
  }

  void _replaceControllers(List<int> intervals) {
    for (final controller in _intervalControllers) {
      controller.dispose();
    }
    _intervalControllers = [
      for (final interval in intervals)
        TextEditingController(text: interval.toString()),
    ];
  }

  /// Steps are user-shaped, not fixed at three: add one (seeded from the
  /// last step so the list stays ascending) or drop the last one. The
  /// first step always stays - a schedule with no steps is meaningless.
  static const _maxIntervalSteps = 12;

  void _addIntervalStep() {
    if (_intervalControllers.length >= _maxIntervalSteps) return;
    final last =
        int.tryParse(_intervalControllers.lastOrNull?.text.trim() ?? '') ?? 7;
    setState(() {
      _intervalControllers.add(
        TextEditingController(text: last.toString()),
      );
      _validationMessage = null;
    });
  }

  void _removeIntervalStep() {
    if (_intervalControllers.length <= 1) return;
    setState(() {
      _intervalControllers.removeLast().dispose();
      _validationMessage = null;
    });
  }

  @override
  void dispose() {
    for (final controller in _intervalControllers) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _saveIntervals() async {
    final values = _intervalControllers
        .map((controller) => int.tryParse(controller.text.trim()))
        .toList();
    if (values.any(
      (value) =>
          value == null ||
          value < ReviewSchedulePreferencesService.minimumDays ||
          value > ReviewSchedulePreferencesService.maximumDays,
    )) {
      setState(() {
        _validationMessage = 'هر فاصله باید عددی بین ۱ تا ۳۶۵۰ روز باشد.';
      });
      return;
    }

    setState(() {
      _validationMessage = null;
      _isSaving = true;
    });
    try {
      final error = await widget.onReviewIntervalsChanged(values.cast<int>());
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error ?? 'برنامهٔ مرور با موفقیت ذخیره شد.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  double get _displayTargetRetention {
    final value = _draftTargetRetention ?? widget.targetRetention;
    return value
        .clamp(
          ReviewSchedulePreferencesService.minimumTargetRetention,
          ReviewSchedulePreferencesService.maximumTargetRetention,
        )
        .toDouble();
  }

  double get _averageSessionMinutes {
    final seconds = widget.overallStats?.averageSessionSeconds ?? 0;
    return seconds > 0 ? seconds / 60 : 10;
  }

  void _previewTargetRetention(double retention) {
    setState(() {
      _draftTargetRetention = retention
          .clamp(
            ReviewSchedulePreferencesService.minimumTargetRetention,
            ReviewSchedulePreferencesService.maximumTargetRetention,
          )
          .toDouble();
    });
  }

  Future<void> _saveTargetRetention(double retention) async {
    if (_isSaving) return;
    final safeRetention = retention
        .clamp(
          ReviewSchedulePreferencesService.minimumTargetRetention,
          ReviewSchedulePreferencesService.maximumTargetRetention,
        )
        .toDouble();
    if ((safeRetention - widget.targetRetention).abs() < 1e-9) {
      if (_draftTargetRetention != null) {
        setState(() => _draftTargetRetention = null);
      }
      return;
    }
    setState(() {
      _draftTargetRetention = safeRetention;
      _isSaving = true;
    });
    try {
      final error = await widget.onTargetRetentionChanged(safeRetention);
      if (!mounted) return;
      setState(() => _draftTargetRetention = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error ?? 'هدف نگهداشت با موفقیت ذخیره شد.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _openDailyPlan() {
    final plan = widget.dailyPlan;
    if (plan == null || plan.isEmpty) return;
    showDailyPlanSheet(
      context,
      plan: plan,
      onStartReview: widget.onReviewStarted,
      onSelectLesson: widget.onReviewSelected,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    _rebucketIfDayChanged();

    final total = _overdue.length + _dueToday.length + _upcoming.length;
    final active = _activeBucket;
    final reviews = _reviewsOf(active);
    final visible = _showAll ? reviews : reviews.take(_collapsedCount).toList();
    final hidden = reviews.length - visible.length;
    final sourceLine = _intervalSourceLine(active, visible);

    // Material (not Container) so the InkWells inside paint their splash on
    // top of this surface instead of underneath it.
    return Material(
      color: colors.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              // spaceBetween, not a Spacer: a Spacer takes a flex share and
              // squeezed the label to «صف ...» at 200%.
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                // The label and the count travel together: at 200% on a phone
                // the row used to overflow by 66px.
                Flexible(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          'صف مرور',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${faNum(total)} کارت',
                        maxLines: 1,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: _settingsExpanded
                      ? 'بستن تنظیمات مرور'
                      : 'بازکردن تنظیمات مرور',
                  onPressed: () => setState(() {
                    _settingsExpanded = !_settingsExpanded;
                    if (!_settingsExpanded) _draftTargetRetention = null;
                  }),
                  icon: Icon(
                    _settingsExpanded
                        ? Icons.close_rounded
                        : Icons.tune_rounded,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            if (total > 0 &&
                widget.dailyPlan != null &&
                !widget.dailyPlan!.isEmpty)
              DailyPlanLine(
                plan: widget.dailyPlan!,
                onTap: _openDailyPlan,
              ),
            if (_settingsExpanded) ...[
              const SizedBox(height: 4),
              _ReviewIntervalSettings(
                controllers: _intervalControllers,
                isSaving: _isSaving,
                validationMessage: _validationMessage,
                targetRetention: _displayTargetRetention,
                savedTargetRetention: widget.targetRetention,
                workload: const RetentionWorkloadService().estimate(
                  schedule: widget.scheduledReviews,
                  currentRetention: widget.targetRetention,
                  candidateRetention: _displayTargetRetention,
                  now: widget.now ?? DateTime.now(),
                  averageSessionMinutes: _averageSessionMinutes,
                  fsrs: widget.fsrs,
                  fsrsByLesson: widget.fsrsByLesson,
                ),
                onTargetRetentionPreview: _previewTargetRetention,
                onTargetRetentionChanged: _saveTargetRetention,
                onSave: _saveIntervals,
                onAddStep: _addIntervalStep,
                onRemoveStep: _removeIntervalStep,
                canAddStep: _intervalControllers.length <
                    _ReviewPlanPanelState._maxIntervalSteps,
                canRemoveStep: _intervalControllers.length > 1,
              ),
              const SizedBox(height: 8),
            ],
            if (total == 0)
              _EmptyQueueMessage(
                plan: widget.dailyPlan,
                onSelectLesson: widget.onReviewSelected,
              )
            else ...[
              _QueueTabs(
                active: active,
                overdueCount: _overdue.length,
                todayCount: _dueToday.length,
                upcomingCount: _upcoming.length,
                accent: widget.accent,
                onChanged: (bucket) => setState(() {
                  _chosen = bucket;
                  _showAll = false;
                }),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 160),
                alignment: Alignment.topCenter,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (visible.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Text(
                          _emptyTextOf(active),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      )
                    else
                      for (var i = 0; i < visible.length; i++) ...[
                        if (i > 0)
                          Divider(
                            height: 1,
                            color: colors.outlineVariant.withValues(alpha: 0.6),
                          ),
                        _QueueRow(
                          review: visible[i],
                          bucket: active,
                          accent: widget.accent,
                          now: widget.now,
                          onPressed: () => widget
                              .onReviewSelected(visible[i].lesson.lessonId!),
                          onStart: () => widget.onReviewStarted(visible[i]),
                          onCompleted: () =>
                              widget.onReviewCompleted(visible[i]),
                          onCompletionUndone: widget.onReviewCompletionUndone,
                          onDelete: visible[i].sessionId == null
                              ? null
                              : () =>
                                  widget.onReviewDeleted(visible[i].sessionId!),
                        ),
                      ],
                    if (reviews.length > _collapsedCount)
                      Center(
                        child: TextButton(
                          onPressed: () => setState(() => _showAll = !_showAll),
                          child: Text(
                            _showAll
                                ? 'نمایش کمتر'
                                : '${faNum(hidden)} مورد دیگر',
                          ),
                        ),
                      ),
                    if (sourceLine != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 6, 4, 2),
                        child: Text(
                          sourceLine,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Three counts that double as the filter. Replaces the old summary tiles AND
/// the three accordion sections that repeated the same numbers.
class _QueueTabs extends StatelessWidget {
  const _QueueTabs({
    required this.active,
    required this.overdueCount,
    required this.todayCount,
    required this.upcomingCount,
    required this.accent,
    required this.onChanged,
  });

  final _QueueBucket active;
  final int overdueCount;
  final int todayCount;
  final int upcomingCount;
  final Color accent;
  final ValueChanged<_QueueBucket> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _QueueTab(
              label: 'عقب‌افتاده',
              count: overdueCount,
              color: colors.error,
              selected: active == _QueueBucket.overdue,
              onTap: () => onChanged(_QueueBucket.overdue),
            ),
          ),
          Expanded(
            child: _QueueTab(
              label: 'امروز',
              count: todayCount,
              color: accent,
              selected: active == _QueueBucket.today,
              onTap: () => onChanged(_QueueBucket.today),
            ),
          ),
          Expanded(
            child: _QueueTab(
              label: 'بعدی',
              count: upcomingCount,
              color: colors.onSurfaceVariant,
              selected: active == _QueueBucket.upcoming,
              onTap: () => onChanged(_QueueBucket.upcoming),
            ),
          ),
        ],
      ),
    );
  }
}

class _QueueTab extends StatelessWidget {
  const _QueueTab({
    required this.label,
    required this.count,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadius.sm),
        ),
        hoverColor: color.withValues(alpha: 0.06),
        child: Container(
          padding: const EdgeInsets.fromLTRB(4, 10, 4, 8),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? color : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                count > 99 ? '۹۹+' : faNum(count),
                textDirection: TextDirection.ltr,
                style: theme.textTheme.titleSmall?.copyWith(
                  // Zero recedes; a non-zero count keeps its colour even when
                  // its tab isn't selected, so overdue stays noticeable.
                  color: count == 0 ? colors.outline : color,
                  fontWeight: FontWeight.w800,
                  height: 1.2,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 4),
              // Ink, not the bucket's colour: the count and the underline
              // already carry urgency, and a red label made an unselected tab
              // look like an error state.
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: selected ? colors.onSurface : colors.onSurfaceVariant,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  letterSpacing: 0.4,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One review: flat row, no box of its own. Urgency comes from the tab the
/// row is listed under (overdue rows render in the error color) - a single
/// owner for urgency, so a row can never disagree with its own tab.
class _QueueRow extends StatefulWidget {
  const _QueueRow({
    required this.review,
    required this.bucket,
    required this.accent,
    required this.onPressed,
    required this.onStart,
    required this.onCompleted,
    required this.onCompletionUndone,
    required this.onDelete,
    this.now,
  });

  final DueReview review;
  final _QueueBucket bucket;
  final Color accent;
  final VoidCallback onPressed;
  final VoidCallback onStart;
  final Future<({String? error, int? completedSessionId})> Function()
      onCompleted;
  final Future<String?> Function({
    required int completedSessionId,
    required int? sourceSessionId,
  }) onCompletionUndone;
  final Future<String?> Function()? onDelete;

  /// See `ReviewTab.now`.
  final DateTime? now;

  @override
  State<_QueueRow> createState() => _QueueRowState();
}

class _QueueRowState extends State<_QueueRow> {
  bool _completing = false;

  DueReview get _review => widget.review;

  Future<void> _confirmDelete(BuildContext context) async {
    if (widget.onDelete == null) return;
    final confirmed = await showConfirmationDialog(
      context,
      title: 'خارج‌کردن از صف مرور',
      message: 'مرور «${_review.title ?? _review.lesson.name}» از صف خارج شود؟ '
          'سابقهٔ ثبت‌شدهٔ آن حفظ می‌شود.',
      confirmLabel: 'خارج کردن',
    );
    if (!confirmed || !context.mounted) return;
    final error = await widget.onDelete!();
    if (error != null && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error)));
    }
  }

  Future<void> _complete(BuildContext context) async {
    if (_completing) return;
    setState(() => _completing = true);
    try {
      final result = await widget.onCompleted();
      if (!context.mounted) return;
      if (result.error != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(result.error!)));
        return;
      }
      final completedId = result.completedSessionId;
      final sourceId = _review.sessionId;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('مرور ثبت شد و مرور بعدی زمان‌بندی شد.'),
          action: completedId == null
              ? null
              : SnackBarAction(
                  label: 'بازگردانی',
                  onPressed: () async {
                    final error = await widget.onCompletionUndone(
                      completedSessionId: completedId,
                      sourceSessionId: sourceId,
                    );
                    if (error != null && context.mounted) {
                      ScaffoldMessenger.of(
                        context,
                      ).showSnackBar(SnackBar(content: Text(error)));
                    }
                  },
                ),
        ),
      );
    } finally {
      if (mounted) setState(() => _completing = false);
    }
  }

  void _onMenuSelected(BuildContext context, String value) {
    switch (value) {
      case 'start':
        widget.onStart();
      case 'remove':
        _confirmDelete(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final review = _review;
    final title = review.title?.trim().isNotEmpty == true
        ? review.title!
        : review.lesson.name;
    final subColor = widget.bucket == _QueueBucket.overdue
        ? colors.error
        : colors.onSurfaceVariant;
    final subStyle = theme.textTheme.bodySmall?.copyWith(color: subColor);
    final semanticsDue =
        '${faDate(review.dueAt)}، مرور ${faNum(review.reviewCount + 1)}'
        '${review.intervalDays == null ? '' : '، فاصلهٔ ${faNum(review.intervalDays!)} روز'}';

    return Semantics(
      button: true,
      label: '${review.lesson.name}، $semanticsDue',
      child: InkWell(
        onTap: widget.onPressed,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        hoverColor: widget.accent.withValues(alpha: 0.06),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
          child: Row(
            children: [
              // The rail is the row's state at a glance: the queue panel is
              // read top-down, so overdue has to be visible without reading
              // the date line under the title.
              Container(
                width: 3,
                height: 30,
                margin: const EdgeInsets.only(left: 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(99),
                  color: switch (widget.bucket) {
                    _QueueBucket.overdue => colors.error,
                    _QueueBucket.today => widget.accent,
                    _QueueBucket.upcoming => colors.outlineVariant,
                  },
                ),
              ),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    // Each piece in its own Text so the date, the separator
                    // and the Persian word can't be reordered by bidi. A Wrap
                    // instead of a Row: on narrow queue panels the three
                    // pieces plus dots exceed the width and a Row overflows
                    // with striped warnings instead of flowing down.
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(faDate(review.dueAt), style: subStyle),
                        Container(
                          width: 3,
                          height: 3,
                          margin: const EdgeInsets.symmetric(horizontal: 7),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: subColor.withValues(alpha: 0.7),
                          ),
                        ),
                        Text(
                          'مرور ${faNum(review.reviewCount + 1)}',
                          style: subStyle,
                        ),
                        if (review.intervalDays != null) ...[
                          Container(
                            width: 3,
                            height: 3,
                            margin: const EdgeInsets.symmetric(horizontal: 7),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: subColor.withValues(alpha: 0.7),
                            ),
                          ),
                          Text(
                            'فاصلهٔ ${faNum(review.intervalDays!)} روز',
                            style: subStyle,
                          ),
                        ],
                      ],
                    ),
                    // Overdue compression: the stale row's own age, so a
                    // long-forgotten lesson says how far back it slipped.
                    if (widget.bucket == _QueueBucket.overdue)
                      Builder(
                        builder: (context) {
                          final overdueDays = (widget.now ?? DateTime.now())
                              .difference(review.dueAt)
                              .inDays;
                          if (overdueDays < 1) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              '${faNum(overdueDays)} روز تأخیر',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.error,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
              // Ticking records the review as done right away: the item
              // leaves this queue and the next review is scheduled from the
              // configured intervals. Timed start lives in the menu so it
              // can't be hit by mistake next to the checkbox.
              Tooltip(
                message: 'انجام شد',
                child: Checkbox(
                  value: false,
                  visualDensity: VisualDensity.compact,
                  fillColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.disabled)) {
                      return colors.surfaceContainerHighest;
                    }
                    return widget.accent;
                  }),
                  onChanged: _completing ? null : (_) => _complete(context),
                ),
              ),
              if (widget.onDelete != null)
                PopupMenuButton<String>(
                  tooltip: 'گزینه‌ها',
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    Icons.more_vert_rounded,
                    size: 20,
                    color: colors.onSurfaceVariant,
                  ),
                  onSelected: (value) => _onMenuSelected(context, value),
                  itemBuilder: (context) => const [
                    PopupMenuItem<String>(
                      value: 'start',
                      child: Text('شروع زمان‌دار'),
                    ),
                    PopupMenuItem<String>(
                      value: 'remove',
                      child: Text('خارج‌کردن از صف مرور'),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReviewIntervalSettings extends StatelessWidget {
  const _ReviewIntervalSettings({
    required this.controllers,
    required this.isSaving,
    required this.validationMessage,
    required this.targetRetention,
    required this.savedTargetRetention,
    required this.workload,
    required this.onTargetRetentionPreview,
    required this.onTargetRetentionChanged,
    required this.onSave,
    required this.onAddStep,
    required this.onRemoveStep,
    required this.canAddStep,
    required this.canRemoveStep,
  });

  final List<TextEditingController> controllers;
  final bool isSaving;
  final String? validationMessage;
  final double targetRetention;
  final double savedTargetRetention;
  final RetentionWorkload workload;
  final ValueChanged<double> onTargetRetentionPreview;
  final ValueChanged<double> onTargetRetentionChanged;
  final VoidCallback onSave;
  final VoidCallback onAddStep;
  final VoidCallback onRemoveStep;
  final bool canAddStep;
  final bool canRemoveStep;

  String _deltaLine(RetentionWorkload workload) {
    final delta = workload.reviewDelta;
    if (delta > 0) return '${faNum(delta)} مرور بیشتر از هدف فعلی';
    if (delta < 0) return '${faNum(-delta)} مرور کمتر از هدف فعلی';
    return 'تغییر هدف شمار مرور این بازه را عوض نمی‌کند.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // The field has to hold two digits at whatever the system scale is: it
    // grew with the text, and 200% used to clip 14 and 45 down to 1 and 4.
    final fieldWidth = MediaQuery.textScalerOf(
      context,
    ).scale(94).clamp(94.0, 150.0);
    final targetMoved = (targetRetention - savedTargetRetention).abs() > 1e-9;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'تنظیمات مرور',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'هدف نگهداشت',
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'احتمال یادآوری در زمان مرور بعدی؛ هدف بالاتر مرورها را زودتر '
            'تکرار می‌کند.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final preset
                  in ReviewSchedulePreferencesService.targetRetentionPresets)
                ChoiceChip(
                  label: Text(faPercent(preset * 100)),
                  selected: (preset - targetRetention).abs() < 1e-9,
                  onSelected:
                      isSaving ? null : (_) => onTargetRetentionChanged(preset),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'هدف: ${faPercent(targetRetention * 100)}',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                '${faNum(workload.reviews)} مرور در '
                '${faNum(workload.horizonDays)} روز آینده',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
          Slider(
            value: targetRetention,
            min: ReviewSchedulePreferencesService.minimumTargetRetention,
            max: ReviewSchedulePreferencesService.maximumTargetRetention,
            divisions:
                ((ReviewSchedulePreferencesService.maximumTargetRetention -
                            ReviewSchedulePreferencesService
                                .minimumTargetRetention) *
                        100)
                    .round(),
            label: faPercent(targetRetention * 100),
            semanticFormatterCallback: (value) => faPercent(value * 100),
            onChanged: isSaving ? null : onTargetRetentionPreview,
            onChangeEnd: isSaving ? null : onTargetRetentionChanged,
          ),
          Wrap(
            spacing: 12,
            runSpacing: 2,
            children: [
              Text(
                'تقریباً ${faNum(workload.reviewsPerDay, fractionDigits: 1)} '
                'مرور در روز',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              Text(
                'حدود ${faNum(workload.minutesPerDay)} دقیقه در روز',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
          if (targetMoved) ...[
            const SizedBox(height: 4),
            Text(
              _deltaLine(workload),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (workload.fixedReviews > 0) ...[
            const SizedBox(height: 4),
            Text(
              '${faNum(workload.fixedReviews)} مرور با فاصلهٔ پایه ثابت '
              'می‌ماند',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Text(
            'فاصلهٔ هر مرحله را برحسب روز تعیین کنید. این‌ها فاصله‌های '
            'پایه‌اند؛ بازخورد هر مرور فاصلهٔ بعدی همان درس را تنظیم می‌کند.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var index = 0; index < controllers.length; index++)
                SizedBox(
                  width: fieldWidth,
                  child: Directionality(
                    textDirection: TextDirection.rtl,
                    child: TextField(
                      controller: controllers[index],
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.center,
                      decoration: InputDecoration(
                        labelText: 'مرور ${faNum(index + 1)}',
                        suffixText: 'روز',
                        isDense: true,
                        filled: true,
                        fillColor: colors.surface.withValues(alpha: 0.72),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (validationMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              validationMessage!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.error,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FilledButton.tonalIcon(
                    onPressed: isSaving ? null : onSave,
                    icon: isSaving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save_outlined),
                    label: const Text('ذخیرهٔ فاصله‌ها'),
                  ),
                ),
              ),
              IconButton.outlined(
                tooltip: 'افزودن مرحله',
                onPressed: canAddStep ? onAddStep : null,
                icon: const Icon(Icons.add_rounded, size: 19),
              ),
              const SizedBox(width: 6),
              IconButton.outlined(
                tooltip: 'حذف آخرین مرحله',
                onPressed: canRemoveStep ? onRemoveStep : null,
                icon: const Icon(Icons.remove_rounded, size: 19),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EmptyQueueMessage extends StatelessWidget {
  const _EmptyQueueMessage({
    required this.plan,
    required this.onSelectLesson,
  });

  final DailyPlan? plan;
  final ValueChanged<int> onSelectLesson;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final fallbackId = plan?.fallbackLessonId;
    final fallbackName = plan?.fallbackLessonName;
    final hasFallback = fallbackId != null && fallbackName != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 24, 8, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            hasFallback
                ? Icons.auto_awesome_rounded
                : Icons.event_available_outlined,
            size: 36,
            color: hasFallback
                ? colors.primary
                : colors.onSurfaceVariant.withValues(alpha: 0.6),
          ),
          const SizedBox(height: 12),
          Text(
            hasFallback
                ? rtl(
                    'امروز مروری سررسید نشده؛ «$fallbackName» را '
                    '${faNum(plan!.fallbackMinutes)} دقیقه مرور کن.',
                  )
                : 'هنوز برنامه‌ای برای مرور ثبت نشده است. '
                    'درس را انتخاب کنید و اولین جلسه را شروع کنید.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          if (hasFallback) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () => onSelectLesson(fallbackId),
              icon: const Icon(Icons.arrow_back_rounded, size: 18),
              label: const Text('انتخاب درس'),
            ),
          ],
        ],
      ),
    );
  }
}
