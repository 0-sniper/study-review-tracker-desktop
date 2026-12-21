import 'package:flutter/widgets.dart';

import '../../shared/widgets/confirmation_dialog.dart';
import '../formatting/fa_format.dart';

/// What the main window asks before it closes while a review is running.
///
/// The caller flushes the session's draft first, so the sentence below is
/// literal: the time recorded up to the click survives, and the next launch
/// offers to resume it paused. Without the flush the draft can be up to one
/// autosave (about 30s) old, which is the difference the copy promises.
Future<bool> confirmCloseDuringActiveReview(
  BuildContext context, {
  required String lessonName,
  required Duration elapsed,
}) {
  final minutes = elapsed.inMinutes;
  final spent = minutes >= 1 ? '${faNum(minutes)} دقیقه' : 'کمتر از یک دقیقه';
  return showConfirmationDialog(
    context,
    title: 'مرور در جریان است',
    message: '«$lessonName»: $spent از این جلسه ثبت شده است.\n'
        'اگر ببندید، جلسه به‌عنوان سشن ناتمام ذخیره می‌شود و بار بعد با '
        'پیشنهاد بازیابی، در حالت مکث ادامه می‌دهید.',
    confirmLabel: 'بستن برنامه',
    cancelLabel: 'ادامهٔ مرور',
    isDestructive: true,
  );
}
