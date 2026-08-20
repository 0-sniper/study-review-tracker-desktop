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
      throw const ValidationException('Please enter a lesson name.');
    }
    if (trimmed.length > 200) {
      throw const ValidationException(
        'Lesson name is too long (200 characters max).',
      );
    }
    return trimmed;
  }

  static void validateTimeRange(DateTime start, DateTime end) {
    if (!end.isAfter(start)) {
      throw const ValidationException('End time must be after start time.');
    }
    if (end.difference(start).inSeconds < AppConfig.minSessionSeconds) {
      throw ValidationException(
        'A review session must last at least ${AppConfig.minSessionSeconds} seconds.',
      );
    }
    if (end.isAfter(DateTime.now())) {
      throw const ValidationException('End time cannot be in the future.');
    }
  }
}
