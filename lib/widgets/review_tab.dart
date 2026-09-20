import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../core/formatting/fa_format.dart';
import '../models/due_review.dart';
import '../models/lesson.dart';
import '../models/statistics.dart';
import '../services/review_schedule_preferences_service.dart';
import '../theme/app_theme.dart';
import '../utils/time_utils.dart';
import '../view_models/active_review_view_model.dart';

// Layout rules for this screen (keep them when editing):
//  * Exactly ONE boxed surface: the stage card. The queue panel inside it is
//    the only nested surface, and it is a quiet one.
//  * The lesson accent colour drives the timer glow, the primary button and
//    the "today" tab. Red (colorScheme.error) is reserved for overdue.
//  * The primary action ("شروع مرور") must stay visible without scrolling on
//    a ~720px-high window, so the stage card never grows taller than that.
//  * Each fact appears once: the queue counts live in the tabs, and the list
//    below shows only the selected tab's items.
//  * Never build one string out of Persian words + digits + separators; put
//    each piece in its own Text so bidi can't reorder it.

class ReviewTab extends StatefulWidget {
  const ReviewTab({
    super.key,
    required this.viewModel,
    required this.selectedLesson,
    required this.scheduledReviews,
    required this.onDueReviewSelected,
    required this.onDueReviewStarted,
    required this.reviewIntervalsDays,
    required this.onReviewIntervalsChanged,
    required this.dailyGoalMinutes,
    required this.onDailyGoalChanged,
    required this.overallStats,
    required this.onStopped,
    required this.onReviewDeleted,
    required this.onManualEntry,
  });

  final ActiveReviewViewModel viewModel;
  final Lesson? selectedLesson;
  final List<DueReview> scheduledReviews;
  final ValueChanged<int> onDueReviewSelected;
  final ValueChanged<DueReview> onDueReviewStarted;
  final List<int> reviewIntervalsDays;
  final Future<void> Function(List<int>) onReviewIntervalsChanged;
  final int dailyGoalMinutes;
  final Future<void> Function(int minutes) onDailyGoalChanged;
  final OverallStats? overallStats;
  final Future<void> Function() onStopped;
  final Future<String?> Function(int sessionId) onReviewDeleted;
  final VoidCallback onManualEntry;

  @override
  State<ReviewTab> createState() => _ReviewTabState();
}

class _ReviewTabState extends State<ReviewTab> {
  final _titleController = TextEditingController();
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
            final desktopLayout = constraints.maxWidth >= 760;
            final verticalPadding = constraints.maxHeight < 560 ? 20.0 : 36.0;
            final bottomPadding = desktopLayout ? verticalPadding : 156.0;

            return SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                desktopLayout ? 32 : 20,
                verticalPadding,
                desktopLayout ? 32 : 20,
                bottomPadding,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: desktopLayout ? 1080 : 480,
                  ),
                  child: desktopLayout
                      ? _desktopBody(theme, viewModel, lesson, accent, today)
                      : _mobileBody(theme, viewModel, lesson, accent, today),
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
    PeriodSummary? today,
  ) {
    return _StageCard(
      accent: accent,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 4,
              child: _sessionColumn(
                theme,
                viewModel,
                lesson,
                accent,
                today,
                timerSize: 216,
                inlineControls: false,
                showStartForm: false,
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: _VerticalAccentDivider(),
            ),
            Expanded(
              flex: 5,
              child: viewModel.isRunning
                  ? _runningPanel(theme, viewModel, accent)
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _startPanel(theme, viewModel, accent, today),
                        const SizedBox(height: 20),
                        _ReviewPlanPanel(
                          selectedLessonId: lesson.lessonId,
                          accent: accent,
                          scheduledReviews: widget.scheduledReviews,
                          reviewIntervalsDays: widget.reviewIntervalsDays,
                          onReviewSelected: widget.onDueReviewSelected,
                          onReviewStarted: widget.onDueReviewStarted,
                          onReviewIntervalsChanged:
                              widget.onReviewIntervalsChanged,
                          onReviewDeleted: widget.onReviewDeleted,
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _mobileBody(
    ThemeData theme,
    ActiveReviewViewModel viewModel,
    Lesson lesson,
    Color accent,
    PeriodSummary? today,
  ) {
    return _StageCard(
      accent: accent,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sessionColumn(
            theme,
            viewModel,
            lesson,
            accent,
            today,
            timerSize: 188,
            inlineControls: !_usesDesktopOverlay,
            showStartForm: false,
          ),
          if (!viewModel.isRunning) ...[
            const SizedBox(height: 24),
            _startPanel(theme, viewModel, accent, today),
            const SizedBox(height: 20),
            _ReviewPlanPanel(
              selectedLessonId: lesson.lessonId,
              accent: accent,
              scheduledReviews: widget.scheduledReviews,
              reviewIntervalsDays: widget.reviewIntervalsDays,
              onReviewSelected: widget.onDueReviewSelected,
              onReviewStarted: widget.onDueReviewStarted,
              onReviewIntervalsChanged: widget.onReviewIntervalsChanged,
              onReviewDeleted: widget.onReviewDeleted,
            ),
          ],
        ],
      ),
    );
  }

  Widget _sessionColumn(
    ThemeData theme,
    ActiveReviewViewModel viewModel,
    Lesson lesson,
    Color accent,
    PeriodSummary? today, {
    required double timerSize,
    required bool inlineControls,
    required bool showStartForm,
  }) {
    final running = viewModel.isRunning;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _LessonIdentityHeader(
          lesson: lesson,
          accent: accent,
          running: running,
        ),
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
        const SizedBox(height: 22),
        Center(
          child: _TimerSurface(
            elapsed: viewModel.elapsedListenable,
            accent: accent,
            running: running,
            paused: viewModel.isPaused,
            size: timerSize,
          ),
        ),
        const SizedBox(height: 22),
        if (running)
          ..._runningControls(theme, viewModel, inlineControls: inlineControls)
        else if (showStartForm)
          ..._startControls(theme, viewModel, accent, today),
      ],
    );
  }

  List<Widget> _startControls(
    ThemeData theme,
    ActiveReviewViewModel viewModel,
    Color accent,
    PeriodSummary? today,
  ) {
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
          labelText: 'عنوان این مرور',
          hintText: 'مثلاً مشتق — جلسهٔ ۲',
          prefixIcon: const Icon(Icons.drive_file_rename_outline_rounded),
          counterText: '',
          filled: true,
          fillColor: colors.surfaceContainerHighest.withValues(alpha: 0.55),
          enabledBorder: _outline(colors.outline.withValues(alpha: 0.45), 1),
          focusedBorder: _outline(accent, 2),
        ),
      ),
      const SizedBox(height: 12),
      Center(
        // Same wording as manual_review_dialog.dart and history_tab.dart: this
        // flag only controls the review queue, not any statistic. Every stat,
        // the heatmap and the trend chart count every active session.
        child: FilterChip(
          label: const Text('این جلسه در صف مرور محاسبه شود'),
          selected: _countsAsReview,
          onSelected: (value) => setState(() => _countsAsReview = value),
          selectedColor: accent.withValues(alpha: 0.16),
          checkmarkColor: accent,
          side: BorderSide(
            color: _countsAsReview ? accent : colors.outlineVariant,
          ),
        ),
      ),
      const SizedBox(height: 16),
      FilledButton.icon(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(52),
          backgroundColor: accent,
          foregroundColor: onAccent,
          textStyle: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
        ),
        onPressed: () => _startReview(viewModel),
        icon: const Icon(Icons.play_arrow_rounded),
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
      Divider(height: 32, color: colors.outlineVariant),
      _DailyGoalCard(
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
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: Row(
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
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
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

  Widget _startPanel(
    ThemeData theme,
    ActiveReviewViewModel viewModel,
    Color accent,
    PeriodSummary? today,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: _startControls(theme, viewModel, accent, today),
    );
  }

  Widget _runningPanel(
    ThemeData theme,
    ActiveReviewViewModel viewModel,
    Color accent,
  ) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: _runningControls(
        theme,
        viewModel,
        inlineControls: false,
      ),
    );
  }
}

OutlineInputBorder _outline(Color color, double width) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.sm),
      borderSide: BorderSide(color: color, width: width),
    );

// ---------------------------------------------------------------------------
// Stage card: the single boxed surface of this screen
// ---------------------------------------------------------------------------

/// One calm, slightly translucent surface with a soft accent-tinted shadow.
/// Everything else (header, timer, form, queue) lives directly on it.
class _StageCard extends StatelessWidget {
  const _StageCard({required this.accent, required this.child});

  final Color accent;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: accent.withValues(alpha: 0.14)),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: 0.07),
            blurRadius: 32,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: child,
    );
  }
}

class _VerticalAccentDivider extends StatelessWidget {
  const _VerticalAccentDivider();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight.isFinite ? constraints.maxHeight : 320.0;
        return Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: 1,
              height: height,
              color: colors.outlineVariant,
            ),
            Container(
              width: 3,
              height: 72,
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Session column pieces
// ---------------------------------------------------------------------------

class _LessonIdentityHeader extends StatelessWidget {
  const _LessonIdentityHeader({
    required this.lesson,
    required this.accent,
    required this.running,
  });

  final Lesson lesson;
  final Color accent;
  final bool running;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.max,
      children: [
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: accent.withValues(alpha: 0.32), width: 2),
          ),
          child: CircleAvatar(
            radius: 23,
            backgroundColor: accent,
            foregroundColor: Colors.white,
            child: Text(
              lessonInitial(lesson.name),
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'جلسهٔ مطالعه',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: accent,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.1,
                ),
              ),
              const SizedBox(height: 2),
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
        const SizedBox(width: 10),
        _SessionStatusPill(running: running, accent: accent),
      ],
    );
  }
}

class _SessionStatusPill extends StatelessWidget {
  const _SessionStatusPill({required this.running, required this.accent});

  final bool running;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = running ? accent : colors.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadius.xs),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            running ? Icons.circle : Icons.radio_button_unchecked,
            size: 9,
            color: color,
          ),
          const SizedBox(width: 6),
          Text(
            running ? 'در حال مطالعه' : 'آمادهٔ شروع',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ],
      ),
    );
  }
}

/// The timer: a radial gradient orb with a soft accent glow and a ring that
/// thickens and brightens while a session runs. The readout is the only thing
/// that changes per tick, so the rest of the tab does not rebuild.
class _TimerSurface extends StatelessWidget {
  const _TimerSurface({
    required this.elapsed,
    required this.accent,
    required this.running,
    required this.paused,
    required this.size,
  });

  final ValueListenable<Duration> elapsed;
  final Color accent;
  final bool running;
  final bool paused;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final live = paused ? colors.tertiary : accent;

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Soft outer halo: the "gradient around the timer".
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  live.withValues(alpha: running ? 0.24 : 0.15),
                  live.withValues(alpha: 0.05),
                  Colors.transparent,
                ],
                stops: const [0.0, 0.62, 1.0],
              ),
            ),
          ),
          // The ring itself.
          AnimatedContainer(
            duration: const Duration(milliseconds: 260),
            width: size * 0.78,
            height: size * 0.78,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colors.surfaceContainerHighest.withValues(alpha: 0.45),
              border: Border.all(
                color: running ? live : accent.withValues(alpha: 0.30),
                width: running ? 4 : 2,
              ),
              boxShadow: [
                BoxShadow(
                  color: live.withValues(alpha: running ? 0.26 : 0.12),
                  blurRadius: 26,
                  spreadRadius: running ? 3 : 1,
                ),
              ],
            ),
            child: ValueListenableBuilder<Duration>(
              valueListenable: elapsed,
              builder: (context, value, _) => Text(
                faStopwatch(value),
                textDirection: TextDirection.ltr,
                style: theme.textTheme.displaySmall?.copyWith(
                  color: running ? live : colors.onSurfaceVariant,
                  fontWeight: FontWeight.w800,
                  // Stops the readout jittering as digit widths change.
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Goal progress as one quiet row: title, thin bar, one line of numbers.
class _DailyGoalCard extends StatelessWidget {
  const _DailyGoalCard({
    required this.today,
    required this.goalMinutes,
    required this.accent,
    required this.onGoalChanged,
  });

  final PeriodSummary? today;
  final int goalMinutes;
  final Color accent;
  final Future<void> Function(int minutes) onGoalChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reviewCount = today?.reviewCount ?? 0;
    final studiedSeconds = today?.totalSeconds ?? 0;
    final targetSeconds = goalMinutes * 60;
    final progress = targetSeconds == 0
        ? 0.0
        : studiedSeconds >= targetSeconds
            ? 1.0
            : studiedSeconds / targetSeconds;
    final remainingSeconds = (targetSeconds - studiedSeconds).clamp(
      0,
      targetSeconds,
    );
    final isComplete = studiedSeconds >= targetSeconds;
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );

    return Column(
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
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: () => _chooseGoal(context),
              icon: const Icon(Icons.tune_rounded, size: 16),
              label: const Text('تنظیم'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        LinearProgressIndicator(
          value: progress,
          minHeight: 6,
          borderRadius: BorderRadius.circular(99),
          color: accent,
          backgroundColor: accent.withValues(alpha: 0.16),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            // No forced LTR: this is a Persian sentence with Persian numerals
            // in it. Pinning it left-to-right rendered "۰ث از ۴۸۰ دقیقه" as
            // "ث از 480 دقیقه٠٠".
            Expanded(
              child: Text(
                '${faDurationPlain(studiedSeconds)} از ${faNum(goalMinutes)} دقیقه',
                style: quiet,
              ),
            ),
            // Its own Text: never share a string with the percent sign or a
            // separator dot (that mix is what scrambled the old line).
            Text(
              isComplete
                  ? '${faNum(reviewCount)} مرور'
                  : '${faDurationPlain(remainingSeconds)} مانده',
              style: quiet,
            ),
          ],
        ),
      ],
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
    if (selected != null) await onGoalChanged(selected);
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
    required this.reviewIntervalsDays,
    required this.onReviewSelected,
    required this.onReviewStarted,
    required this.onReviewIntervalsChanged,
    required this.onReviewDeleted,
  });

  final int? selectedLessonId;
  final Color accent;
  final List<DueReview> scheduledReviews;
  final List<int> reviewIntervalsDays;
  final ValueChanged<int> onReviewSelected;
  final ValueChanged<DueReview> onReviewStarted;
  final Future<void> Function(List<int>) onReviewIntervalsChanged;
  final Future<String?> Function(int sessionId) onReviewDeleted;

  @override
  State<_ReviewPlanPanel> createState() => _ReviewPlanPanelState();
}

class _ReviewPlanPanelState extends State<_ReviewPlanPanel> {
  static const _collapsedCount = 4;

  List<TextEditingController> _intervalControllers = [];

  bool _settingsExpanded = false;
  String? _validationMessage;
  bool _isSaving = false;

  /// The tab the user picked. While null, the panel shows the most urgent
  /// non-empty bucket (overdue, then today, then upcoming).
  _QueueBucket? _chosen;
  bool _showAll = false;

  // This panel sits inside a ListenableBuilder driven by the one-second review
  // ticker, so bucketing the plan in build() re-walked the whole list every
  // second. Recomputed only when the data or the local calendar day changes.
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
    final startOfToday = localMidnight(DateTime.now());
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
  /// open, without recomputing them on every ticker rebuild.
  void _rebucketIfDayChanged() {
    if (_bucketedForDay != localMidnight(DateTime.now())) _rebucket();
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

  void _replaceControllers(List<int> intervals) {
    for (final controller in _intervalControllers) {
      controller.dispose();
    }
    _intervalControllers = [
      for (final interval in intervals)
        TextEditingController(text: interval.toString()),
    ];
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
      await widget.onReviewIntervalsChanged(values.cast<int>());
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('برنامهٔ مرور با موفقیت ذخیره شد.')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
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

    // The queue is the one nested surface: quiet, so it doesn't fight the
    // stage card, but clearly its own panel.
    return Material(
      color: colors.surfaceContainerHighest.withValues(alpha: 0.40),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.7)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  'صف مرور',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${faNum(total)} کارت',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: _settingsExpanded
                      ? 'بستن تنظیمات مرور'
                      : 'بازکردن تنظیمات مرور',
                  onPressed: () =>
                      setState(() => _settingsExpanded = !_settingsExpanded),
                  icon: Icon(
                    _settingsExpanded
                        ? Icons.close_rounded
                        : Icons.tune_rounded,
                    color: colors.onSurfaceVariant,
                  ),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            if (_settingsExpanded) ...[
              const SizedBox(height: 4),
              _ReviewIntervalSettings(
                controllers: _intervalControllers,
                isSaving: _isSaving,
                validationMessage: _validationMessage,
                onSave: _saveIntervals,
              ),
              const SizedBox(height: 8),
            ],
            if (total == 0)
              const _EmptyQueueMessage()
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
                          onPressed: () => widget
                              .onReviewSelected(visible[i].lesson.lessonId!),
                          onStart: () => widget.onReviewStarted(visible[i]),
                          onDelete: visible[i].sessionId == null
                              ? null
                              : () => widget
                                  .onReviewDeleted(visible[i].sessionId!),
                        ),
                      ],
                    if (reviews.length > _collapsedCount)
                      Center(
                        child: TextButton(
                          onPressed: () =>
                              setState(() => _showAll = !_showAll),
                          child: Text(
                            _showAll
                                ? 'نمایش کمتر'
                                : '${faNum(hidden)} مورد دیگر',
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
    return Container(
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
        child: Container(
          padding: const EdgeInsets.only(top: 8, bottom: 7),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? color : Colors.transparent,
                width: 3,
              ),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                count > 99 ? '۹۹+' : faNum(count),
                textDirection: TextDirection.ltr,
                style: theme.textTheme.titleLarge?.copyWith(
                  // Zero recedes; a non-zero count keeps its colour even when
                  // its tab isn't selected, so overdue stays noticeable.
                  color: count == 0 ? colors.outline : color,
                  fontWeight: FontWeight.w800,
                  height: 1.1,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: selected ? color : colors.onSurfaceVariant,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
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
/// row is listed under, not from `review.isOverdue`: the two disagreed (a
/// review due earlier today sits in "today" but `isOverdue` was already true),
/// which produced a red "overdue" badge on a row under a tab showing 0 overdue.
class _QueueRow extends StatelessWidget {
  const _QueueRow({
    required this.review,
    required this.bucket,
    required this.accent,
    required this.onPressed,
    required this.onStart,
    required this.onDelete,
  });

  final DueReview review;
  final _QueueBucket bucket;
  final Color accent;
  final VoidCallback onPressed;
  final VoidCallback onStart;
  final Future<String?> Function()? onDelete;

  bool get _isOverdue => bucket == _QueueBucket.overdue;

  Future<void> _confirmDelete(BuildContext context) async {
    if (onDelete == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('خارج‌کردن از صف مرور'),
        content: Text(
          'مرور «${review.title ?? review.lesson.name}» از صف خارج شود؟ '
          'سابقهٔ ثبت‌شدهٔ آن حفظ می‌شود.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('انصراف'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final error = await onDelete!();
    if (error != null && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      button: true,
      label: '${review.lesson.name}، ${_dateLabel()}',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              textDirection: TextDirection.rtl,
              children: [
                Icon(
                  review.isFirstReview
                      ? Icons.calendar_today_outlined
                      : Icons.schedule_rounded,
                  size: 17,
                  color: _isOverdue ? colors.error : accent,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        review.title?.trim().isNotEmpty == true
                            ? review.title!
                            : review.lesson.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_isOverdue) ...[
                            Text(
                              'عقب‌افتاده',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.error,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          Flexible(
                            child: _DateLabel(review: review),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'شروع این مرور',
                  icon: const Icon(Icons.play_arrow_rounded, size: 20),
                  visualDensity: VisualDensity.compact,
                  color: _isOverdue ? colors.error : accent,
                  onPressed: onStart,
                ),
                PopupMenuButton<String>(
                  tooltip: 'گزینه‌های این مرور',
                  icon: const Icon(Icons.more_vert_rounded, size: 18),
                  itemBuilder: (context) => [
                    PopupMenuItem<String>(
                      value: 'remove',
                      enabled: onDelete != null,
                      child: const Row(
                        children: [
                          Icon(Icons.delete_outline_rounded, size: 18),
                          SizedBox(width: 8),
                          Text('خارج‌کردن از صف مرور'),
                        ],
                      ),
                    ),
                  ],
                  onSelected: (value) {
                    if (value == 'remove') _confirmDelete(context);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _dateLabel() {
    if (review.isFirstReview) return 'اولین مرور';
    return '${faDate(review.dueAt)} · مرور ${faNum(review.reviewCount + 1)}';
  }
}

/// Date and stage as separate Texts. Building one string out of a Persian
/// date, a middle dot and Persian digits let bidi reorder them.
class _DateLabel extends StatelessWidget {
  const _DateLabel({required this.review});

  final DueReview review;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        );

    if (review.isFirstReview) {
      return Text(
        'اولین مرور',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.right,
        style: style,
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            faDate(review.dueAt),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: style,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text('·', style: style),
        ),
        Text(
          'مرور ${faNum(review.reviewCount + 1)}',
          style: style,
        ),
      ],
    );
  }
}

class _EmptyQueueMessage extends StatelessWidget {
  const _EmptyQueueMessage();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 14),
      decoration: BoxDecoration(
        color: colors.tertiaryContainer.withValues(alpha: .25),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Text(
        'هنوز برنامه‌ای برای مرور ثبت نشده است. درس را انتخاب کنید و اولین جلسه را شروع کنید.',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyMedium,
      ),
    );
  }
}

class _ReviewIntervalSettings extends StatelessWidget {
  const _ReviewIntervalSettings({
    required this.controllers,
    required this.isSaving,
    required this.validationMessage,
    required this.onSave,
  });

  final List<TextEditingController> controllers;
  final bool isSaving;
  final String? validationMessage;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.primaryContainer.withValues(alpha: .22),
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
          const SizedBox(height: 2),
          Text(
            'فاصلهٔ هر مرحله را برحسب روز تعیین کنید.',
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
                  width: 94,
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
                        fillColor: colors.surface.withValues(alpha: .72),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.xs),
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
              style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
            ),
          ],
          const SizedBox(height: 8),
          Align(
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
        ],
      ),
    );
  }
}
