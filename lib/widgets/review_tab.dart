import 'package:flutter/material.dart';

import '../models/lesson.dart';
import '../utils/time_utils.dart';
import '../view_models/active_review_view_model.dart';

class ReviewTab extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return ListenableBuilder(
      listenable: viewModel,
      builder: (context, _) {
        // While running, keep showing the lesson the timer is actually
        // tracking, not whatever the (disabled) sidebar selection says.
        final lesson = viewModel.isRunning ? viewModel.lesson : selectedLesson;

        if (lesson == null) {
          return Center(
            child: Text(
              'Select a lesson to start reviewing.',
              style: theme.textTheme.bodyLarge,
            ),
          );
        }

        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(lesson.name, style: theme.textTheme.headlineSmall),
              const SizedBox(height: 24),
              Text(
                formatHms(viewModel.elapsed),
                style: theme.textTheme.displayMedium,
              ),
              const SizedBox(height: 32),
              if (!viewModel.isRunning) ...[
                FilledButton.icon(
                  onPressed: () {
                    viewModel.setLesson(selectedLesson);
                    viewModel.start();
                  },
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Start review'),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: onManualEntry,
                  icon: const Icon(Icons.edit_calendar_outlined),
                  label: const Text('Add manual entry'),
                ),
              ] else ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: theme.colorScheme.primary.withValues(alpha: 0.18),
                    ),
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
                            : theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        viewModel.isPaused
                            ? 'Review is paused — use the floating controls to continue.'
                            : 'Review is running — controls are available at the bottom right.',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                TextButton.icon(
                  onPressed: viewModel.cancel,
                  icon: const Icon(Icons.close_rounded),
                  label: const Text('Cancel without saving'),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
