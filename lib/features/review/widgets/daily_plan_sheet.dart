import 'package:flutter/material.dart';

import '../../../core/formatting/fa_format.dart';
import '../models/daily_plan.dart';
import '../models/due_review.dart';
import '../../../shared/theme/app_theme.dart';

/// Opens the daily plan without adding a second boxed surface to the review
/// tab. The sheet is the detail view; the queue header keeps only one line.
Future<void> showDailyPlanSheet(
  BuildContext context, {
  required DailyPlan plan,
  required ValueChanged<DueReview> onStartReview,
  required ValueChanged<int> onSelectLesson,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AppRadius.lg),
      ),
    ),
    builder: (context) => DailyPlanSheet(
      plan: plan,
      onStartReview: onStartReview,
      onSelectLesson: onSelectLesson,
    ),
  );
}

/// The one quiet line under the queue title. It is a text control, not a
/// card, so the queue panel stays the only boxed surface on this screen.
class DailyPlanLine extends StatelessWidget {
  const DailyPlanLine({
    super.key,
    required this.plan,
    required this.onTap,
  });

  final DailyPlan plan;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      button: true,
      label: 'برنامهٔ امروز: ${plan.headline}',
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
          child: Row(
            children: [
              Icon(
                Icons.auto_awesome_rounded,
                size: 16,
                color: colors.primary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  rtl('برنامهٔ امروز، ${plan.headline}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Icon(
                Icons.chevron_left_rounded,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Detail view for the plan: the budget, the reasons, and one action that
/// uses the existing queue callbacks.
class DailyPlanSheet extends StatelessWidget {
  const DailyPlanSheet({
    super.key,
    required this.plan,
    required this.onStartReview,
    required this.onSelectLesson,
  });

  final DailyPlan plan;
  final ValueChanged<DueReview> onStartReview;
  final ValueChanged<int> onSelectLesson;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final firstReview = plan.items.isEmpty ? null : plan.items.first.review;
    final fallbackId = plan.fallbackLessonId;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: SafeArea(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              20,
              0,
              20,
              24 + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.auto_awesome_rounded,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'برنامهٔ امروز',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'بستن',
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  rtl(plan.headline),
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                // The cap is deliberate, so the sheet names what it left out
                // instead of ending a full day's list without a word.
                if (plan.isTruncated) ...[
                  const SizedBox(height: 4),
                  Text(
                    rtl(plan.truncationNote),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                if (plan.tone != DailyPlanTone.normal) ...[
                  _ToneNote(tone: plan.tone),
                  const SizedBox(height: 12),
                ],
                if (plan.items.isNotEmpty)
                  for (final item in plan.items)
                    _PlanItemRow(
                      item: item,
                      onTap: () => _select(context, item.lessonId),
                      onStart: item.review == null
                          ? null
                          : () => _start(context, item.review!),
                    )
                else if (fallbackId != null && plan.fallbackLessonName != null)
                  _FallbackRow(
                    plan: plan,
                    onTap: () => _select(context, fallbackId),
                  ),
                const SizedBox(height: 20),
                if (firstReview != null)
                  _SheetActionButton(
                    icon: Icons.play_arrow_rounded,
                    label: 'شروع اولین مرور',
                    onPressed: () => _start(context, firstReview),
                  )
                else if (fallbackId != null)
                  _SheetActionButton(
                    icon: Icons.chevron_left_rounded,
                    label: 'انتخاب درس پیشنهادی',
                    onPressed: () => _select(context, fallbackId),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _start(BuildContext context, DueReview review) {
    Navigator.of(context).maybePop();
    onStartReview(review);
  }

  void _select(BuildContext context, int lessonId) {
    Navigator.of(context).maybePop();
    onSelectLesson(lessonId);
  }
}

class _ToneNote extends StatelessWidget {
  const _ToneNote({required this.tone});

  final DailyPlanTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isLight = tone == DailyPlanTone.light;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.primaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isLight ? Icons.nights_stay_outlined : Icons.restart_alt_rounded,
            size: 18,
            color: colors.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              rtl(
                isLight
                    ? 'بار امروز سبک است؛ هدف روزانه با مرورهای ضروری پیش می‌رود.'
                    : 'دو روز اخیر افت داشته؛ یک جلسهٔ کوتاه برای برگشتن به ریتم کافی است.',
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanItemRow extends StatelessWidget {
  const _PlanItemRow({
    required this.item,
    required this.onTap,
    required this.onStart,
  });

  final DailyPlanItem item;
  final VoidCallback onTap;
  final VoidCallback? onStart;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
        child: Row(
          children: [
            Icon(
              item.isOverdue
                  ? Icons.error_outline_rounded
                  : Icons.schedule_rounded,
              size: 20,
              color: item.isOverdue ? colors.error : colors.primary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.lessonName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    rtl(
                      '${item.reason}، ${faNum(item.estimatedMinutes)} دقیقه',
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (onStart != null)
              IconButton(
                tooltip: 'شروع این مرور',
                onPressed: onStart,
                icon: const Icon(Icons.play_circle_outline_rounded),
                color: colors.primary,
                visualDensity: VisualDensity.compact,
              )
            else
              Icon(
                Icons.chevron_left_rounded,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
          ],
        ),
      ),
    );
  }
}

class _SheetActionButton extends StatelessWidget {
  const _SheetActionButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
        ),
        onPressed: onPressed,
        child: Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            Icon(icon, size: 20),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

class _FallbackRow extends StatelessWidget {
  const _FallbackRow({required this.plan, required this.onTap});

  final DailyPlan plan;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
        child: Row(
          children: [
            Icon(
              Icons.auto_awesome_rounded,
              size: 20,
              color: colors.primary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    plan.fallbackLessonName ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if ((plan.fallbackReason ?? '').isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      rtl(plan.fallbackReason!),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Text(
              rtl('${faNum(plan.fallbackMinutes)} دقیقه'),
              style: theme.textTheme.labelLarge?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.chevron_left_rounded,
              size: 18,
              color: colors.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}
