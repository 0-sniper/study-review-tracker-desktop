import 'package:flutter/material.dart';

import '../models/lesson.dart';
import '../models/statistics.dart';
import '../theme/app_theme.dart';
import '../utils/time_utils.dart';
import '../view_models/active_review_view_model.dart';

class ReviewTab extends StatefulWidget {
  const ReviewTab({
    super.key,
    required this.viewModel,
    required this.selectedLesson,
    required this.overallStats,
    required this.onStopped,
    required this.onManualEntry,
  });

  final ActiveReviewViewModel viewModel;
  final Lesson? selectedLesson;
  final OverallStats? overallStats;
  final VoidCallback onStopped;
  final VoidCallback onManualEntry;

  @override
  State<ReviewTab> createState() => _ReviewTabState();
}

class _ReviewTabState extends State<ReviewTab> {
  final _titleController = TextEditingController();

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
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
        final stats = widget.overallStats;
        final today = stats?.today;

        return LayoutBuilder(
          builder: (context, constraints) {
            final verticalPadding = constraints.maxHeight < 560 ? 20.0 : 36.0;
            return SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(20, verticalPadding, 20, 112),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(
                        color: accent.withValues(alpha: 0.16),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: accent.withValues(alpha: 0.08),
                          blurRadius: 28,
                          offset: const Offset(0, 12),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _LessonIdentityHeader(lesson: lesson, accent: accent),
                        if (viewModel.isRunning &&
                            viewModel.sessionTitle.isNotEmpty) ...[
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
                        if (!viewModel.isRunning) ...[
                          _TodaySummary(today: today, accent: accent),
                          const SizedBox(height: 20),
                          TextField(
                            controller: _titleController,
                            textInputAction: TextInputAction.done,
                            maxLength: 80,
                            decoration: const InputDecoration(
                              labelText: 'عنوان این مرور',
                              hintText: 'مثلاً مشتق — جلسهٔ ۲',
                              prefixIcon:
                                  Icon(Icons.drive_file_rename_outline_rounded),
                              counterText: '',
                            ),
                          ),
                          const SizedBox(height: 14),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: accent,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () {
                              viewModel.setLesson(widget.selectedLesson);
                              viewModel.start(title: _titleController.text);
                            },
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: const Text('شروع مرور'),
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: widget.onManualEntry,
                            icon: const Icon(Icons.edit_calendar_outlined),
                            label: const Text('ثبت مرور دستی'),
                          ),
                        ] else ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 18, vertical: 13),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  viewModel.isPaused
                                      ? Icons.pause_circle_outline_rounded
                                      : Icons.timer_outlined,
                                  color: viewModel.isPaused
                                      ? theme.colorScheme.tertiary
                                      : accent,
                                ),
                                const SizedBox(width: 10),
                                Flexible(
                                  child: Text(
                                    viewModel.isPaused
                                        ? 'مرور متوقف است؛ از کنترل شناور ادامه دهید.'
                                        : 'مرور در حال اجراست؛ کنترل‌ها پایینِ سمت راست هستند.',
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextButton.icon(
                            onPressed: viewModel.cancel,
                            icon: const Icon(Icons.close_rounded),
                            label: const Text('لغو بدون ذخیره'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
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

class _TodaySummary extends StatelessWidget {
  const _TodaySummary({required this.today, required this.accent});

  final PeriodSummary? today;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reviewCount = today?.reviewCount ?? 0;
    final total = formatDuration(today?.totalSeconds ?? 0);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      decoration: BoxDecoration(
        color:
            theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.48),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Icon(Icons.today_outlined, color: accent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'امروز در همهٔ درس‌ها',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          Text(
            '$total · $reviewCount مرور',
            textDirection: TextDirection.ltr,
            style: theme.textTheme.labelLarge?.copyWith(color: accent),
          ),
        ],
      ),
    );
  }
}
