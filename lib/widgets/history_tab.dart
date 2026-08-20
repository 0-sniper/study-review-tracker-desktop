import 'package:flutter/material.dart';

import '../models/lesson.dart';
import '../models/review_session.dart';
import '../theme/app_theme.dart';
import '../utils/time_utils.dart';

class HistoryTab extends StatelessWidget {
  const HistoryTab({
    super.key,
    required this.sessions,
    required this.lessons,
    required this.filterLessonId,
    required this.onFilterChanged,
    required this.onDelete,
  });

  final List<ReviewSession> sessions;
  final List<Lesson> lessons;
  final int? filterLessonId;
  final ValueChanged<int?> onFilterChanged;
  final ValueChanged<int> onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Text('Lesson:', style: theme.textTheme.bodyMedium),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButton<int?>(
                  isExpanded: true,
                  value: filterLessonId,
                  hint: const Text('All lessons'),
                  items: [
                    const DropdownMenuItem<int?>(
                      value: null,
                      child: Text('All lessons'),
                    ),
                    ...lessons.map(
                      (l) => DropdownMenuItem<int?>(
                        value: l.lessonId,
                        child: Text(l.name, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  ],
                  onChanged: onFilterChanged,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: sessions.isEmpty
              ? Center(
                  child: Text(
                    'No review history yet.',
                    style: theme.textTheme.bodyLarge,
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
                  itemCount: sessions.length,
                  separatorBuilder: (context, index) =>
                      const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final s = sessions[index];
                    final start = DateTime.parse(s.startTime);
                    final end = DateTime.parse(s.endTime);
                    final hasNotes = s.notes != null && s.notes!.isNotEmpty;
                    return ListTile(
                      leading: CircleAvatar(
                        backgroundColor: lessonColor(s.lessonId),
                        foregroundColor: Colors.white,
                        child: Text(
                          lessonInitial(s.lessonName ?? '?'),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      title: Text(s.lessonName ?? 'Unknown lesson'),
                      subtitle: Text(
                        '${formatDateShort(start)} \u00b7 '
                        '${formatTimeShort(start)}\u2013${formatTimeShort(end)} '
                        '\u00b7 ${formatDuration(s.durationSeconds)}'
                        '${hasNotes ? '\n${s.notes}' : ''}',
                      ),
                      isThreeLine: hasNotes,
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        tooltip: 'Delete',
                        onPressed: () => _confirmDelete(context, s),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _confirmDelete(BuildContext context, ReviewSession s) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete review'),
        content: const Text(
          'Delete this review session? This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true && s.sessionId != null) {
      onDelete(s.sessionId!);
    }
  }
}
