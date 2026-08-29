import '../config/app_config.dart';
import '../data/exceptions.dart';

/// Small, reusable validators. Each throws ValidationException with a
/// user-presentable message, so dialogs can catch just that type and show
/// the message directly without translation.
class Validators {
  Validators._();

  static String validateLessonName(String? name) {
    final trimmed = (name ?? '').trim();
    if (trimmed.isEmpty) {
      throw const ValidationException('نام درس را وارد کنید.');
    }
    if (trimmed.length > 200) {
      throw const ValidationException(
        'نام درس نباید بیشتر از ۲۰۰ نویسه باشد.',
      );
    }
    return trimmed;
  }

  static void validateTimeRange(DateTime start, DateTime end) {
    if (!end.isAfter(start)) {
      throw const ValidationException('زمان پایان باید بعد از زمان شروع باشد.');
    }
    if (end.difference(start).inSeconds < AppConfig.minSessionSeconds) {
      throw ValidationException(
        'هر مرور باید دست‌کم ${AppConfig.minSessionSeconds} ثانیه باشد.',
      );
    }
    if (end.isAfter(DateTime.now())) {
      throw const ValidationException('زمان پایان نمی‌تواند در آینده باشد.');
    }
  }
}
