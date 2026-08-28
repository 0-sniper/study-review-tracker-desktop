import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../models/due_review.dart';
import '../models/lesson.dart';
import '../models/statistics.dart';
import '../services/review_schedule_preferences_service.dart';
import '../theme/app_theme.dart';
import '../utils/time_utils.dart';
import '../view_models/active_review_view_model.dart';

class ReviewTab extends StatefulWidget {
  const ReviewTab({
    super.key,
    required this.viewModel,
    required this.selectedLesson,
    required this.dueReviews,
    required this.scheduledReviews,
    required this.onDueReviewSelected,
    required this.reviewIntervalsDays,
    required this.onReviewIntervalsChanged,
    required this.dailyGoalMinutes,
    required this.onDailyGoalChanged,
    required this.overallStats,
    required this.onStopped,
    required this.onManualEntry,
  });

  final ActiveReviewViewModel viewModel;
  final Lesson? selectedLesson;
  final List<DueReview> dueReviews;
  final List<DueReview> scheduledReviews;
  final ValueChanged<int> onDueReviewSelected;
  final List<int> reviewIntervalsDays;
  final Future<void> Function(List<int>) onReviewIntervalsChanged;
  final int dailyGoalMinutes;
  final Future<void> Function(int minutes) onDailyGoalChanged;
  final OverallStats? overallStats;
  final VoidCallback onStopped;
  final VoidCallback onManualEntry;

  @override
  State<ReviewTab> createState() => _ReviewTabState();
}

class _ReviewTabState extends State<ReviewTab> {
  final _titleController = TextEditingController();

  bool get _usesDesktopOverlay =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  void _startReview(ActiveReviewViewModel viewModel) {
    viewModel.setLesson(widget.selectedLesson);
    viewModel.start(title: _titleController.text);
  }

  Future<void> _stopReview(ActiveReviewViewModel viewModel) async {
    final error = await viewModel.stop();
    widget.onStopped();
    if (error != null && mounted) {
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
            return SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                desktopLayout ? 32 : 20,
                verticalPadding,
                desktopLayout ? 32 : 20,
                desktopLayout ? 32 : 156,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints:
                      BoxConstraints(maxWidth: desktopLayout ? 1040 : 480),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!viewModel.isRunning) ...[
                        _ReviewPlanPanel(
                          scheduledReviews: widget.scheduledReviews,
                          reviewIntervalsDays: widget.reviewIntervalsDays,
                          onReviewSelected: widget.onDueReviewSelected,
                          onReviewIntervalsChanged:
                              widget.onReviewIntervalsChanged,
                        ),
                        const SizedBox(height: 16),
                      ],
                      Container(
                        padding: EdgeInsets.all(desktopLayout ? 32 : 24),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(28),
                          border:
                              Border.all(color: accent.withValues(alpha: 0.16)),
                          boxShadow: [
                            BoxShadow(
                              color: accent.withValues(alpha: 0.08),
                              blurRadius: 28,
                              offset: const Offset(0, 12),
                            ),
                          ],
                        ),
                        child: desktopLayout
                            ? _desktopBody(
                                theme, viewModel, lesson, accent, today)
                            : _mobileBody(
                                theme, viewModel, lesson, accent, today),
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
    PeriodSummary? today,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 4,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _LessonIdentityHeader(lesson: lesson, accent: accent),
              if (viewModel.isRunning && viewModel.sessionTitle.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  viewModel.sessionTitle,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: accent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
              const SizedBox(height: 30),
              _TimerSurface(
                value: formatHms(viewModel.elapsed),
                accent: accent,
                running: viewModel.isRunning,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 36),
          child: SizedBox(
              height: 350,
              child: VerticalDivider(color: accent.withValues(alpha: 0.22))),
        ),
        Expanded(
          flex: 5,
          child: viewModel.isRunning
              ? _runningPanel(theme, viewModel, accent,
                  showInlineControls: false)
              : _startPanel(theme, viewModel, accent, today),
        ),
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
      children: [
        _LessonIdentityHeader(lesson: lesson, accent: accent),
        if (viewModel.isRunning && viewModel.sessionTitle.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            viewModel.sessionTitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: accent,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
        const SizedBox(height: 24),
        _TimerSurface(
          value: formatHms(viewModel.elapsed),
          accent: accent,
          running: viewModel.isRunning,
        ),
        const SizedBox(height: 24),
        viewModel.isRunning
            ? _runningPanel(
                theme,
                viewModel,
                accent,
                showInlineControls: !_usesDesktopOverlay,
              )
            : _startPanel(theme, viewModel, accent, today),
      ],
    );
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
      children: [
        _DailyGoalCard(
          today: today,
          goalMinutes: widget.dailyGoalMinutes,
          accent: accent,
          onGoalChanged: widget.onDailyGoalChanged,
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _titleController,
          textInputAction: TextInputAction.done,
          maxLength: 80,
          decoration: const InputDecoration(
            labelText: 'عنوان این مرور',
            hintText: 'مثلاً مشتق — جلسهٔ ۲',
            prefixIcon: Icon(Icons.drive_file_rename_outline_rounded),
            counterText: '',
          ),
        ),
        const SizedBox(height: 14),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: Colors.white,
          ),
          onPressed: () => _startReview(viewModel),
          icon: const Icon(Icons.play_arrow_rounded),
          label: const Text('شروع مرور'),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: widget.onManualEntry,
          icon: const Icon(Icons.edit_calendar_outlined),
          label: const Text('ثبت مرور دستی'),
        ),
      ],
    );
  }

  Widget _runningPanel(
    ThemeData theme,
    ActiveReviewViewModel viewModel,
    Color accent, {
    required bool showInlineControls,
  }) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            children: [
              Icon(
                viewModel.isPaused
                    ? Icons.pause_circle_outline_rounded
                    : Icons.timer_outlined,
                color: viewModel.isPaused ? theme.colorScheme.tertiary : accent,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  showInlineControls
                      ? 'کنترل‌های مرور در همین صفحه در دسترس هستند.'
                      : viewModel.isPaused
                          ? 'مرور متوقف است؛ از کنترل شناور ادامه دهید.'
                          : 'مرور در حال اجراست؛ کنترل‌ها پایینِ سمت راست هستند.',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ),
        if (showInlineControls) ...[
          const SizedBox(height: 16),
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
                    backgroundColor: theme.colorScheme.error,
                    foregroundColor: theme.colorScheme.onError,
                  ),
                  onPressed: () => _stopReview(viewModel),
                  icon: const Icon(Icons.stop_rounded),
                  label: const Text('پایان'),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: viewModel.cancel,
          icon: const Icon(Icons.close_rounded),
          label: const Text('لغو بدون ذخیره'),
        ),
      ],
    );
  }
}

// ignore: unused_element
class _DueReviewQueue extends StatelessWidget {
  const _DueReviewQueue({
    required this.dueReviews,
    required this.onReviewSelected,
  });

  final List<DueReview> dueReviews;
  final ValueChanged<int> onReviewSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final visibleReviews = dueReviews.take(4).toList();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.primaryContainer.withValues(alpha: 0.34),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: colors.primary.withValues(alpha: 0.16)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_outlined, color: colors.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'مرورهای آماده',
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
              ),
              Text(
                '${dueReviews.length} درس',
                style: theme.textTheme.labelLarge
                    ?.copyWith(color: colors.onPrimaryContainer),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'یادآوری فعال: پیش از دیدن جزوه، سه نکتهٔ کلیدی را از حافظه بنویسید یا بگویید.',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: colors.onPrimaryContainer),
          ),
          const SizedBox(height: 12),
          for (final review in visibleReviews) ...[
            _DueReviewRow(
              review: review,
              onPressed: () => onReviewSelected(review.lesson.lessonId!),
            ),
            if (review != visibleReviews.last) const SizedBox(height: 8),
          ],
          if (dueReviews.length > visibleReviews.length) ...[
            const SizedBox(height: 10),
            Text(
              '${dueReviews.length - visibleReviews.length} درس دیگر نیز آمادهٔ مرور است.',
              textAlign: TextAlign.center,
              style: theme.textTheme.labelMedium
                  ?.copyWith(color: colors.onPrimaryContainer),
            ),
          ],
        ],
      ),
    );
  }
}

class _DueReviewRow extends StatelessWidget {
  const _DueReviewRow({required this.review, required this.onPressed});

  final DueReview review;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final lesson = review.lesson;
    final accent = lessonColor(lesson.lessonId);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: 0.76),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 16,
            backgroundColor: accent,
            foregroundColor: Colors.white,
            child: Text(
              lessonInitial(lesson.name),
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  lesson.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                Text(
                  _dueLabel(review),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: colors.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton.icon(
            onPressed: onPressed,
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('مرور'),
          ),
        ],
      ),
    );
  }

  String _dueLabel(DueReview review) {
    if (review.isFirstReview) return 'اولین مرور برای تثبیت یادگیری';
    final lateDays = DateTime.now().difference(review.dueAt).inDays;
    if (lateDays <= 0) return 'امروز نوبت مرور است';
    return '$lateDays روز از زمان مرور گذشته است';
  }
}

class _ReviewPlanPanel extends StatefulWidget {
  const _ReviewPlanPanel({
    required this.scheduledReviews,
    required this.reviewIntervalsDays,
    required this.onReviewSelected,
    required this.onReviewIntervalsChanged,
  });

  final List<DueReview> scheduledReviews;
  final List<int> reviewIntervalsDays;
  final ValueChanged<int> onReviewSelected;
  final Future<void> Function(List<int>) onReviewIntervalsChanged;

  @override
  State<_ReviewPlanPanel> createState() => _ReviewPlanPanelState();
}

class _ReviewPlanPanelState extends State<_ReviewPlanPanel> {
  List<TextEditingController> _intervalControllers = [];
  bool _settingsExpanded = false;
  String? _validationMessage;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _replaceControllers(widget.reviewIntervalsDays);
  }

  @override
  void didUpdateWidget(covariant _ReviewPlanPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reviewIntervalsDays != widget.reviewIntervalsDays) {
      _replaceControllers(widget.reviewIntervalsDays);
    }
  }

  void _replaceControllers(List<int> intervals) {
    for (final controller in _intervalControllersOrEmpty) {
      controller.dispose();
    }
    _intervalControllers = [
      for (final interval in intervals)
        TextEditingController(text: interval.toString()),
    ];
  }

  Iterable<TextEditingController> get _intervalControllersOrEmpty =>
      _intervalControllers;

  @override
  void dispose() {
    for (final controller in _intervalControllersOrEmpty) {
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
    final todayStart = DateTime.now();
    final startOfToday = DateTime(
      todayStart.year,
      todayStart.month,
      todayStart.day,
    );
    final startOfTomorrow = startOfToday.add(const Duration(days: 1));
    final overdue = widget.scheduledReviews
        .where((review) => review.dueAt.isBefore(startOfToday))
        .toList();
    final today = widget.scheduledReviews
        .where(
          (review) =>
              !review.dueAt.isBefore(startOfToday) &&
              review.dueAt.isBefore(startOfTomorrow),
        )
        .toList();
    final upcoming = widget.scheduledReviews
        .where((review) => !review.dueAt.isBefore(startOfTomorrow))
        .toList();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: .7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.view_agenda_outlined, color: colors.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'صف مرور',
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      '${widget.scheduledReviews.length} درس · تنظیمات مرور',
                      style: theme.textTheme.labelMedium
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: _settingsExpanded
                    ? 'بستن تنظیمات مرور'
                    : 'بازکردن تنظیمات مرور',
                onPressed: () => setState(
                  () => _settingsExpanded = !_settingsExpanded,
                ),
                icon: AnimatedRotation(
                  turns: _settingsExpanded ? .5 : 0,
                  duration: const Duration(milliseconds: 160),
                  child: const Icon(Icons.expand_more_rounded),
                ),
              ),
            ],
          ),
          if (_settingsExpanded) ...[
            const SizedBox(height: 10),
            _ReviewIntervalSettings(
              controllers: _intervalControllers,
              isSaving: _isSaving,
              validationMessage: _validationMessage,
              onSave: _saveIntervals,
            ),
          ],
          const SizedBox(height: 10),
          if (overdue.isEmpty && today.isEmpty && upcoming.isEmpty)
            _EmptyQueueMessage(colors: colors)
          else ...[
            _ReviewPlanSection(
              title: 'مرور عقب‌افتاده',
              subtitle: overdue.isEmpty ? 'موردی عقب نیفتاده است' : null,
              icon: Icons.warning_amber_rounded,
              color: colors.error,
              reviews: overdue,
              onReviewSelected: widget.onReviewSelected,
            ),
            const SizedBox(height: 10),
            _ReviewPlanSection(
              title: 'مرور امروز',
              subtitle: today.isEmpty ? 'برای امروز موردی ثبت نشده است' : null,
              icon: Icons.today_outlined,
              color: colors.primary,
              reviews: today,
              onReviewSelected: widget.onReviewSelected,
            ),
            const SizedBox(height: 10),
            _ReviewPlanSection(
              title: 'مرور بعدی',
              subtitle: upcoming.isEmpty
                  ? 'مرور آینده‌ای برنامه‌ریزی نشده است'
                  : null,
              icon: Icons.event_available_outlined,
              color: colors.tertiary,
              reviews: upcoming,
              onReviewSelected: widget.onReviewSelected,
            ),
          ],
        ],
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
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'تنظیمات مرور',
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 2),
          Text(
            'فاصلهٔ هر مرحله را برحسب روز تعیین کنید.',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              for (var index = 0; index < controllers.length; index++)
                SizedBox(
                  width: 112,
                  child: Directionality(
                    textDirection: TextDirection.rtl,
                    child: TextField(
                      controller: controllers[index],
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.center,
                      decoration: InputDecoration(
                        labelText: 'مرور ${index + 1}',
                        suffixText: 'روز',
                        isDense: true,
                        filled: true,
                        fillColor: colors.surface.withValues(alpha: .72),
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

class _ReviewPlanSection extends StatelessWidget {
  const _ReviewPlanSection({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.reviews,
    required this.onReviewSelected,
  });

  final String title;
  final String? subtitle;
  final IconData icon;
  final Color color;
  final List<DueReview> reviews;
  final ValueChanged<int> onReviewSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visible = reviews.take(3).toList();
    if (reviews.isEmpty) {
      return SizedBox(
        height: 30,
        child: Row(
          children: [
            Icon(icon, size: 17, color: color.withValues(alpha: .58)),
            const SizedBox(width: 7),
            Text(
              title,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const Spacer(),
            Text(
              '۰',
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: .16)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 19, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall
                      ?.copyWith(color: color, fontWeight: FontWeight.w800),
                ),
              ),
              Text(
                '${reviews.length}',
                style: theme.textTheme.labelLarge
                    ?.copyWith(color: color, fontWeight: FontWeight.w800),
              ),
            ],
          ),
          if (subtitle != null)
            Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Text(
                subtitle!,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          for (final review in visible) ...[
            const SizedBox(height: 6),
            _ReviewPlanRow(
              review: review,
              color: color,
              onPressed: () => onReviewSelected(review.lesson.lessonId!),
            ),
          ],
          if (reviews.length > visible.length)
            Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Text(
                '${reviews.length - visible.length} مورد دیگر',
                textAlign: TextAlign.center,
                style: theme.textTheme.labelMedium
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }
}

class _ReviewPlanRow extends StatelessWidget {
  const _ReviewPlanRow({
    required this.review,
    required this.color,
    required this.onPressed,
  });

  final DueReview review;
  final Color color;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dueText = review.isFirstReview
        ? 'اولین مرور'
        : '${formatDateShort(review.dueAt)} · مرور ${review.reviewCount + 1}';
    return Material(
      color: colors.surface.withValues(alpha: .86),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              CircleAvatar(
                radius: 14,
                backgroundColor: color,
                foregroundColor: Colors.white,
                child: Text(
                  lessonInitial(review.lesson.name),
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      review.lesson.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      dueText,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.play_circle_outline_rounded, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyQueueMessage extends StatelessWidget {
  const _EmptyQueueMessage({required this.colors});

  final ColorScheme colors;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        color: colors.tertiaryContainer.withValues(alpha: .25),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        'هنوز برنامه‌ای برای مرور ثبت نشده است.',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyMedium,
      ),
    );
  }
}

class _LessonIdentityHeader extends StatelessWidget {
  const _LessonIdentityHeader({required this.lesson, required this.accent});

  final Lesson lesson;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CircleAvatar(
          radius: 19,
          backgroundColor: accent,
          foregroundColor: Colors.white,
          child: Text(
            lessonInitial(lesson.name),
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            lesson.name,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.headlineSmall
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );
  }
}

class _TimerSurface extends StatelessWidget {
  const _TimerSurface({
    required this.value,
    required this.accent,
    required this.running,
  });

  final String value;
  final Color accent;
  final bool running;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: 232,
      height: 232,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            accent.withValues(alpha: running ? 0.24 : 0.17),
            accent.withValues(alpha: 0.04),
          ],
        ),
        border: Border.all(color: accent.withValues(alpha: 0.38), width: 2),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: running ? 0.22 : 0.12),
            blurRadius: 30,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            running ? Icons.timer_rounded : Icons.play_circle_outline_rounded,
            color: accent,
            size: 28,
          ),
          const SizedBox(height: 8),
          Text(
            value,
            textDirection: TextDirection.ltr,
            style: theme.textTheme.displaySmall?.copyWith(
              color: accent,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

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
    final progress =
        studiedSeconds >= targetSeconds ? 1.0 : studiedSeconds / targetSeconds;
    final percentage = studiedSeconds >= targetSeconds
        ? 100
        : ((studiedSeconds * 100) / targetSeconds).round();
    final remainingSeconds =
        (targetSeconds - studiedSeconds).clamp(0, targetSeconds);
    final isComplete = studiedSeconds >= targetSeconds;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.48),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                isComplete
                    ? Icons.emoji_events_outlined
                    : Icons.track_changes_outlined,
                color: accent,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  isComplete ? 'هدف امروز تکمیل شد' : 'هدف روزانهٔ مطالعه',
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
              ),
              TextButton.icon(
                onPressed: () => _chooseGoal(context),
                icon: const Icon(Icons.tune_rounded, size: 18),
                label: const Text('تنظیم'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: progress,
            minHeight: 9,
            borderRadius: BorderRadius.circular(99),
            color: accent,
            backgroundColor: accent.withValues(alpha: 0.16),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${formatDuration(studiedSeconds)} از $goalMinutes دقیقه',
                  textDirection: TextDirection.ltr,
                  style: theme.textTheme.labelLarge?.copyWith(color: accent),
                ),
              ),
              Text(
                isComplete
                    ? '$reviewCount مرور'
                    : '$percentage٪ · ${formatDuration(remainingSeconds)} مانده',
                textDirection: TextDirection.ltr,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: colors.onSurfaceVariant),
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
                    label: Text('$minutes دقیقه'),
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
