import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' as intl;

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
    required this.onReviewDeleted,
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
  final Future<void> Function() onStopped;
  final Future<String?> Function(int sessionId) onReviewDeleted;
  final VoidCallback onManualEntry;

  @override
  State<ReviewTab> createState() => _ReviewTabState();
}

class _ReviewTabState extends State<ReviewTab> {
  final _titleController = TextEditingController();
  bool _countsAsReview = false;

  bool get _usesDesktopOverlay =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  void _startReview(ActiveReviewViewModel viewModel) {
    viewModel.setLesson(widget.selectedLesson);
    viewModel.start(
      title: _titleController.text,
      countsAsReview: _countsAsReview,
    );
  }

  Future<void> _stopReview(ActiveReviewViewModel viewModel) async {
    final error = await viewModel.stop();
    if (!mounted) return;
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
              if (!viewModel.isRunning) ...[
                const SizedBox(height: 14),
                _ReviewPlanPanel(
                  selectedLessonId: lesson.lessonId,
                  scheduledReviews: widget.scheduledReviews,
                  reviewIntervalsDays: widget.reviewIntervalsDays,
                  onReviewSelected: widget.onDueReviewSelected,
                  onReviewIntervalsChanged: widget.onReviewIntervalsChanged,
                  onReviewDeleted: widget.onReviewDeleted,
                ),
              ],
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
        const SizedBox(height: 14),
        if (!viewModel.isRunning) ...[
          _ReviewPlanPanel(
            selectedLessonId: lesson.lessonId,
            scheduledReviews: widget.scheduledReviews,
            reviewIntervalsDays: widget.reviewIntervalsDays,
            onReviewSelected: widget.onDueReviewSelected,
            onReviewIntervalsChanged: widget.onReviewIntervalsChanged,
            onReviewDeleted: widget.onReviewDeleted,
          ),
          const SizedBox(height: 18),
        ],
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
          textDirection: TextDirection.rtl,
          textAlign: TextAlign.right,
          textInputAction: TextInputAction.done,
          maxLength: 80,
          decoration: const InputDecoration(
            labelText: 'عنوان این مرور',
            hintText: 'مثلاً مشتق — جلسهٔ ۲',
            prefixIcon: Icon(Icons.drive_file_rename_outline_rounded),
            counterText: '',
          ),
        ),
        const SizedBox(height: 8),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('این جلسه به‌عنوان مرور در نظر گرفته شود'),
          subtitle: const Text('در آمار و صف مرور محاسبه شود'),
          value: _countsAsReview,
          onChanged: (value) => setState(() => _countsAsReview = value),
        ),
        const SizedBox(height: 8),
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
    required this.selectedLessonId,
    required this.scheduledReviews,
    required this.reviewIntervalsDays,
    required this.onReviewSelected,
    required this.onReviewIntervalsChanged,
    required this.onReviewDeleted,
  });

  final int? selectedLessonId;
  final List<DueReview> scheduledReviews;
  final List<int> reviewIntervalsDays;
  final ValueChanged<int> onReviewSelected;
  final Future<void> Function(List<int>) onReviewIntervalsChanged;
  final Future<String?> Function(int sessionId) onReviewDeleted;

  @override
  State<_ReviewPlanPanel> createState() => _ReviewPlanPanelState();
}

class _ReviewPlanPanelState extends State<_ReviewPlanPanel> {
  List<TextEditingController> _intervalControllers = [];

  String _formatFaNumber(int value) =>
      intl.NumberFormat.decimalPattern('fa_IR').format(value);

  bool _settingsExpanded = false;
  String? _validationMessage;
  bool _isSaving = false;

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
    if (!listEquals(oldWidget.reviewIntervalsDays, widget.reviewIntervalsDays)) {
      _replaceControllers(widget.reviewIntervalsDays);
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
      (review) => widget.selectedLessonId == null ||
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
    final isDark = theme.brightness == Brightness.dark;
    final containerColor = Color(isDark ? 0xFF1F2023 : 0xFFFAF9F7);
    final borderColor = Color(isDark ? 0xFF3A3B3E : 0xFFECECE8);
    final primaryText = Color(isDark ? 0xFFECECEA : 0xFF2B2B2B);
    final secondaryText = Color(isDark ? 0xFF9A9A96 : 0xFF9B9B97);
    final overdueAccent = Color(isDark ? 0xFFFFB020 : 0xFFE07C00);
    final todayAccent = Color(isDark ? 0xFF3ECF8E : 0xFF1F8A5A);
    final upcomingAccent = Color(isDark ? 0xFFECECEA : 0xFF4A4A4A);
    _rebucketIfDayChanged();
    final overdue = _overdue;
    final today = _dueToday;
    final upcoming = _upcoming;
    final visibleCount = overdue.length + today.length + upcoming.length;

    return Align(
      alignment: AlignmentDirectional.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: containerColor,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                textDirection: TextDirection.rtl,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Text(
                          'صف مرور',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: primaryText,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF3A3B3E)
                                : const Color(0xFFECECE8),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(
                            '${_formatFaNumber(visibleCount)} کارت',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: primaryText,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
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
                    icon: Icon(Icons.menu_rounded, color: secondaryText),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              Divider(height: 13, color: borderColor),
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
                  color: overdueAccent,
                  countColor: Colors.white,
                  countBackground: overdueAccent,
                  reviews: overdue,
                  onReviewSelected: widget.onReviewSelected,
                  onReviewDeleted: widget.onReviewDeleted,
                ),
                const SizedBox(height: 10),
                _ReviewPlanSection(
                  title: 'مرور امروز',
                  subtitle:
                      today.isEmpty ? 'برای امروز موردی ثبت نشده است' : null,
                  icon: Icons.today_outlined,
                  color: todayAccent,
                  countColor: Colors.white,
                  countBackground: todayAccent,
                  reviews: today,
                  onReviewSelected: widget.onReviewSelected,
                  onReviewDeleted: widget.onReviewDeleted,
                ),
                const SizedBox(height: 10),
                _ReviewPlanSection(
                  title: 'مرور بعدی',
                  subtitle: upcoming.isEmpty
                      ? 'مرور آینده‌ای برنامه‌ریزی نشده است'
                      : null,
                  icon: Icons.event_available_outlined,
                  color: upcomingAccent,
                  countColor: upcomingAccent,
                  countBackground: isDark
                      ? const Color(0xFF2A2B2E)
                      : const Color(0xFFFCFCFA),
                  reviews: upcoming,
                  onReviewSelected: widget.onReviewSelected,
                  onReviewDeleted: widget.onReviewDeleted,
                ),
              ],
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

class _QueueCountBadge extends StatelessWidget {
  const _QueueCountBadge({
    required this.value,
    required this.foreground,
    required this.background,
    required this.borderColor,
  });

  final int value;
  final Color foreground;
  final Color background;
  final Color borderColor;

  String get _label => value > 99
      ? '۹۹+'
      : intl.NumberFormat.decimalPattern('fa_IR').format(value);

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: borderColor),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
          child: Center(
            child: Text(
              _label,
              textDirection: TextDirection.ltr,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.w800,
                    height: 1.1,
                  ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ReviewPlanSection extends StatefulWidget {
  const _ReviewPlanSection({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.countColor,
    required this.countBackground,
    required this.reviews,
    required this.onReviewSelected,
    required this.onReviewDeleted,
  });

  final String title;
  final String? subtitle;
  final IconData icon;
  final Color color;
  final Color countColor;
  final Color countBackground;
  final List<DueReview> reviews;
  final ValueChanged<int> onReviewSelected;
  final Future<String?> Function(int sessionId) onReviewDeleted;

  @override
  State<_ReviewPlanSection> createState() => _ReviewPlanSectionState();
}

class _ReviewPlanSectionState extends State<_ReviewPlanSection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visible = widget.reviews.take(3).toList();
    final colors = theme.colorScheme;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: EdgeInsets.all(_expanded ? 10 : 4),
      decoration: BoxDecoration(
        color: widget.color.withValues(alpha: _expanded ? .06 : .025),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: widget.color.withValues(alpha: .12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
              child: Row(
                textDirection: TextDirection.ltr,
                children: [
                  if (widget.reviews.isNotEmpty)
                    _QueueCountBadge(
                      value: widget.reviews.length,
                      foreground: widget.countColor,
                      background: widget.countBackground,
                      borderColor: widget.countColor.withValues(alpha: .22),
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Text(
                          widget.title,
                          textAlign: TextAlign.right,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: widget.color,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Icon(widget.icon, size: 19, color: widget.color),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  AnimatedRotation(
                    turns: _expanded ? .5 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: Icon(Icons.expand_more_rounded,
                        size: 19, color: colors.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            if (widget.reviews.isEmpty || widget.subtitle != null)
              Padding(
                padding: const EdgeInsets.only(top: 5, bottom: 2),
                child: Text(
                  widget.reviews.isEmpty ? 'کارتی نیست' : widget.subtitle!,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: colors.onSurfaceVariant),
                ),
              ),
            for (final review in visible) ...[
              const SizedBox(height: 6),
              _ReviewPlanRow(
                review: review,
                color: widget.color,
                onPressed: () =>
                    widget.onReviewSelected(review.lesson.lessonId!),
                onDelete: review.sessionId == null
                    ? null
                    : () => widget.onReviewDeleted(review.sessionId!),
              ),
            ],
            if (widget.reviews.length > visible.length)
              Padding(
                padding: const EdgeInsets.only(top: 7),
                child: Text(
                  '${widget.reviews.length - visible.length} مورد دیگر',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelMedium
                      ?.copyWith(color: colors.onSurfaceVariant),
                ),
              ),
          ],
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
    required this.onDelete,
  });

  final DueReview review;
  final Color color;
  final VoidCallback onPressed;
  final Future<String?> Function()? onDelete;

  Future<void> _confirmDelete(BuildContext context) async {
    if (onDelete == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('حذف مرور از صف'),
        content: Text('مرور «${review.title ?? review.lesson.name}» حذف شود؟'),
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
    final dueText = review.isFirstReview
        ? 'اولین مرور'
        : '${formatDateShort(review.dueAt)} · مرور ${review.reviewCount + 1}';
    final rowBackground = theme.brightness == Brightness.dark
        ? const Color(0xFF2A2B2E)
        : const Color(0xFFFCFCFA);
    final rowBorder = theme.brightness == Brightness.dark
        ? const Color(0xFF3A3B3E)
        : const Color(0xFFECECE8);
    return Semantics(
      button: true,
      label: '${review.lesson.name}، $dueText',
      child: Material(
        color: rowBackground,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(13),
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: rowBorder),
            ),
            child: Row(
              textDirection: TextDirection.rtl,
              children: [
                const Icon(Icons.chevron_right_rounded, size: 20),
                const SizedBox(width: 8),
                Icon(
                  review.isFirstReview
                      ? Icons.calendar_today_outlined
                      : Icons.schedule_rounded,
                  size: 17,
                  color: color,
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
                      Text(
                        dueText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'حذف از صف مرور',
                  icon: const Icon(Icons.close_rounded, size: 18),
                  visualDensity: VisualDensity.compact,
                  onPressed: onDelete == null
                      ? null
                      : () => _confirmDelete(context),
                ),
              ],
            ),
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
    final controller = TextEditingController(text: '$goalMinutes');
    try {
      final selected = await showDialog<int>(
        context: context,
        builder: (dialogContext) {
          var customValue = goalMinutes.toString();
          return StatefulBuilder(
            builder: (context, setState) {
              final normalized = customValue
                  .trim()
                  .replaceAll('۰', '0')
                  .replaceAll('۱', '1')
                  .replaceAll('۲', '2')
                  .replaceAll('۳', '3')
                  .replaceAll('۴', '4')
                  .replaceAll('۵', '5')
                  .replaceAll('۶', '6')
                  .replaceAll('۷', '7')
                  .replaceAll('۸', '8')
                  .replaceAll('۹', '9');
              final value = int.tryParse(normalized);
              final isValid = value != null && value >= 15 && value <= 480;
              return AlertDialog(
                title: const Text('تنظیم هدف روزانه'),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('مدت هدف مطالعهٔ روزانه را انتخاب کنید یا مقدار دلخواه وارد کنید.'),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        children: [
                          for (final minutes in options)
                            ChoiceChip(
                              label: Text('$minutes دقیقه'),
                              selected: minutes == value,
                              onSelected: (_) => Navigator.of(dialogContext).pop(minutes),
                            ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      TextField(
                        controller: controller,
                        autofocus: true,
                        keyboardType: TextInputType.number,
                        textDirection: TextDirection.ltr,
                        decoration: const InputDecoration(
                          labelText: 'مقدار دلخواه (دقیقه)',
                          hintText: 'مثلاً 75',
                          helperText: 'بین ۱۵ تا ۴۸۰ دقیقه',
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (text) => setState(() => customValue = text),
                      ),
                      if (normalized.isNotEmpty && !isValid)
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: Text(
                            'مقدار باید عددی بین ۱۵ تا ۴۸۰ دقیقه باشد.',
                            style: TextStyle(color: Colors.red),
                          ),
                        ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: const Text('انصراف'),
                  ),
                  FilledButton(
                    onPressed: isValid
                        ? () => Navigator.of(dialogContext).pop(value)
                        : null,
                    child: const Text('ثبت هدف'),
                  ),
                ],
              );
            },
          );
        },
      );
      if (selected != null) await onGoalChanged(selected);
    } finally {
      controller.dispose();
    }
  }
}
