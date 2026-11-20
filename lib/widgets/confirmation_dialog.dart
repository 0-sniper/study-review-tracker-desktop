import 'package:material_ui/material_ui.dart';

/// Shared confirmation dialog used for all irreversible and sensitive actions.
Future<bool> showConfirmationDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  bool isDestructive = false,
}) async {
  final theme = Theme.of(context);
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      icon: Icon(
        isDestructive
            ? Icons.warning_amber_rounded
            : Icons.help_outline_rounded,
        color: isDestructive
            ? theme.colorScheme.error
            : theme.colorScheme.primary,
      ),
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('انصراف'),
        ),
        FilledButton(
          style: isDestructive
              ? FilledButton.styleFrom(
                  backgroundColor: theme.colorScheme.error,
                  foregroundColor: theme.colorScheme.onError,
                )
              : null,
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// Shared single-close info dialog (shortcuts, diagnostics): one width cap
/// and one close action everywhere, instead of hand-built AlertDialogs that
/// drift apart. [actions] renders extra buttons before the close action.
Future<void> showAppInfoDialog(
  BuildContext context, {
  required String title,
  required Widget content,
  double width = 420,
  List<Widget>? actions,
}) async {
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: SizedBox(width: width, child: content),
      actions: [
        ...?actions,
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('بستن'),
        ),
      ],
    ),
  );
}
