import 'package:flutter/material.dart';

import '../models/lesson.dart';
import '../models/statistics.dart';
import '../theme/app_theme.dart';
import '../utils/time_utils.dart';

/// The lesson list. Deliberately has no opinion about its own width or
/// border - the caller decides that, since this same widget is reused
/// inside a fixed-width panel on wide screens and inside a Drawer on
/// narrow ones, which have different natural widths.
class LessonSidebar extends StatelessWidget {
  const LessonSidebar({
    super.key,
    required this.lessons,
    required this.statsByLessonId,
    required this.selectedLessonId,
    required this.enabled,
    required this.onSelect,
    required this.onAdd,
  });

  final List<Lesson> lessons;
  final Map<int, LessonStats> statsByLessonId;
  final int? selectedLessonId;
  final bool enabled;
  final ValueChanged<int> onSelect;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                'Lessons',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (lessons.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  '${lessons.length}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              const Spacer(),
              IconButton.filledTonal(
                onPressed: enabled ? onAdd : null,
                icon: const Icon(Icons.add_rounded, size: 18),
                tooltip: 'Add lesson',
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ),
        Expanded(
          child: lessons.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.menu_book_outlined,
                        size: 40,
                        color: theme.colorScheme.onSurfaceVariant.withValues(
                          alpha: 0.6,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'No lessons yet',
                        style: theme.textTheme.titleSmall,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Add one to start tracking your review sessions.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      FilledButton.tonalIcon(
                        onPressed: enabled ? onAdd : null,
                        icon: const Icon(Icons.add),
                        label: const Text('Add lesson'),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  itemCount: lessons.length,
                  itemBuilder: (context, index) {
                    final lesson = lessons[index];
                    final stats = statsByLessonId[lesson.lessonId];
                    final reviewCount = stats?.reviewCount ?? 0;
                    final isSelected = lesson.lessonId == selectedLessonId;
                    final color = lessonColor(lesson.lessonId);

                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 170),
                      curve: Curves.easeOut,
                      margin: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 2),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? color.withValues(alpha: 0.15)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(16),
                        border: BorderDirectional(
                          start: BorderSide(
                            color: isSelected ? color : Colors.transparent,
                            width: 4,
                          ),
                        ),
                      ),
                      child: ListTile(
                        selected: false,
                        enabled: enabled,
                        leading: CircleAvatar(
                          backgroundColor: color,
                          foregroundColor: Colors.white,
                          child: Text(
                            lessonInitial(lesson.name),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        title: Text(
                          lesson.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: isSelected ? color : null,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        subtitle: Text(
                          '$reviewCount review${reviewCount == 1 ? '' : 's'} '
                          '\u00b7 ${formatDuration(stats?.totalSeconds ?? 0)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => onSelect(lesson.lessonId!),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
