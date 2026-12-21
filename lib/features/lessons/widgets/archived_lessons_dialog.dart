import 'package:flutter/material.dart';

import '../../../shared/models/lesson.dart';

/// Shows the lessons that were archived, each with a button that brings it
/// back.
///
/// Archiving tells the user the history is kept, but until this dialog there
/// was no way back from it: the archived lesson left every screen and only
/// restoring a JSON backup returned it. The caller rebuilds the dialog from the
/// view model, so a restored lesson leaves the list at once.
Future<void> showArchivedLessonsDialog(
  BuildContext context, {
  required List<Lesson> lessons,
  required ValueChanged<int> onRestore,
}) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => ArchivedLessonsDialog(
      lessons: lessons,
      onRestore: onRestore,
      onClose: () => Navigator.of(dialogContext).pop(),
    ),
  );
}

class ArchivedLessonsDialog extends StatelessWidget {
  const ArchivedLessonsDialog({
    super.key,
    required this.lessons,
    required this.onRestore,
    required this.onClose,
  });

  final List<Lesson> lessons;
  final ValueChanged<int> onRestore;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('درس‌های بایگانی‌شده'),
        content: SizedBox(
          width: 420,
          child: lessons.isEmpty
              ? Text(
                  'درسی در بایگانی نیست.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                )
              : SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final lesson in lessons)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(lesson.name),
                          trailing: Semantics(
                            button: true,
                            label: 'بازگردانی درس ${lesson.name}',
                            onTap: lesson.lessonId == null
                                ? null
                                : () => onRestore(lesson.lessonId!),
                            excludeSemantics: true,
                            child: TextButton(
                              onPressed: lesson.lessonId == null
                                  ? null
                                  : () => onRestore(lesson.lessonId!),
                              child: const Text('بازگردانی'),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: onClose,
            child: const Text('بستن'),
          ),
        ],
      ),
    );
  }
}
