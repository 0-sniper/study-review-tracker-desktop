import 'package:flutter/material.dart';

import '../models/lesson.dart';
import '../utils/time_utils.dart';
import '../view_models/active_review_view_model.dart';

class ReviewTab extends StatefulWidget {
  const ReviewTab({
    super.key,
    required this.viewModel,
    required this.selectedLesson,
    required this.onStopped,
    required this.onManualEntry,
  });

  final ActiveReviewViewModel viewModel;
  final Lesson? selectedLesson;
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
        final lesson = viewModel.isRunning ? viewModel.lesson : widget.selectedLesson;

        if (lesson == null) {
          return Center(
            child: Text('یک درس را برای شروع مرور انتخاب کنید.', style: theme.textTheme.bodyLarge),
          );
        }

        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(lesson.name, style: theme.textTheme.headlineSmall),
                if (viewModel.isRunning && viewModel.sessionTitle.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    viewModel.sessionTitle,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                Text(formatHms(viewModel.elapsed), style: theme.textTheme.displayMedium),
                const SizedBox(height: 30),
                if (!viewModel.isRunning) ...[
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
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primaryContainer.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: theme.colorScheme.primary.withValues(alpha: 0.18)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          viewModel.isPaused ? Icons.pause_circle_outline_rounded : Icons.timer_outlined,
                          color: viewModel.isPaused ? theme.colorScheme.tertiary : theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          viewModel.isPaused
                              ? 'مرور متوقف است؛ از کنترل شناور ادامه دهید.'
                              : 'مرور در حال اجراست؛ کنترل‌ها پایینِ سمت راست هستند.',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextButton.icon(
                    onPressed: viewModel.cancel,
                    icon: const Icon(Icons.close_rounded),
                    label: const Text('لغو بدون ذخیره'),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
