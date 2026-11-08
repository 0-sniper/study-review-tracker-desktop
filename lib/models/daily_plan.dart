import '../core/formatting/fa_format.dart';
import 'due_review.dart';

/// How heavy the day's plan should feel.
enum DailyPlanTone { normal, light, recovery }

/// One review the daily planner picked for today.
class DailyPlanItem {
  const DailyPlanItem({
    required this.lessonId,
    required this.lessonName,
    required this.dueAt,
    required this.isOverdue,
    required this.reason,
    required this.estimatedMinutes,
    this.review,
  });

  final int lessonId;
  final String lessonName;
  final DateTime dueAt;
  final bool isOverdue;

  /// Ready-to-show Persian reason, for example «۳ روز عقب‌افتاده».
  final String reason;
  final int estimatedMinutes;

  /// The exact queue row behind this item, so the sheet can start it through
  /// the existing review flow.
  final DueReview? review;
}

/// The review tab's answer to "what should I do today?".
///
/// [items] preserve the order the view model handed over: overdue first, then
/// today, with the risk order inside each due class untouched. The planner
/// only budgets time; it never re-ranks.
class DailyPlan {
  const DailyPlan({
    required this.items,
    required this.totalMinutes,
    required this.tone,
    this.fallbackLessonId,
    this.fallbackLessonName,
    this.fallbackReason,
    this.fallbackMinutes = 15,
  });

  final List<DailyPlanItem> items;
  final int totalMinutes;
  final DailyPlanTone tone;

  /// The smart-recommendation fallback when nothing is due.
  final int? fallbackLessonId;
  final String? fallbackLessonName;
  final String? fallbackReason;
  final int fallbackMinutes;

  bool get isEmpty => items.isEmpty && fallbackLessonId == null;

  String get headline {
    if (items.isNotEmpty) {
      return '${faNum(items.length)} مرور · ${faNum(totalMinutes)} دقیقه';
    }
    if (fallbackLessonId != null) {
      return 'یک مرور پیشنهادی · ${faNum(totalMinutes)} دقیقه';
    }
    return 'برنامه‌ای برای امروز نیست';
  }

  static const empty = DailyPlan(
    items: [],
    totalMinutes: 0,
    tone: DailyPlanTone.normal,
  );
}
