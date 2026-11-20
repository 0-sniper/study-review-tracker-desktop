import 'package:material_ui/material_ui.dart';

/// Warns that closing the window now would discard the running review.
///
/// Returns true only for the explicit destructive choice. A dismissed barrier
/// is impossible by design (`barrierDismissible: false`), and an Escape press
/// resolves to null, which also keeps the window open.
Future<bool> confirmReviewWindowClose(BuildContext context) async {
  final confirmed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) {
      final colors = Theme.of(dialogContext).colorScheme;
      return AlertDialog(
        icon: Icon(Icons.timer_outlined, color: colors.error),
        title: const Text('جلسهٔ مرور در حال اجراست'),
        content: const Text(
          'اگر برنامه را الان ببندید، زمان این جلسه ذخیره نمی‌شود. '
          'برای ثبت، «بازگشت به مرور» را بزنید و جلسه را با '
          '«پایان و ثبت» تمام کنید.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('بازگشت به مرور'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: colors.error),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('بستن بدون ثبت'),
          ),
        ],
      );
    },
  );
  return confirmed ?? false;
}
