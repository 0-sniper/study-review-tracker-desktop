import 'package:flutter/material.dart';

import '../services/adaptive_memory_service.dart';
import '../../../shared/theme/app_theme.dart';

/// The optional self-rating asked after a review session is saved.
///
/// Records one of four qualities (0 = forgot, 1 = normal, 2 = easy,
/// 3 = hard) on the just-saved session, which is what lets the adaptive
/// review plan tune that lesson's next interval - and the hard grade is
/// what lets the FSRS calibration fit its hard-keyed parameters (w1/w15).
/// Always dismissible: a session the user does not rate simply stays
/// unrated (null), exactly like every pre-v8 row - no session is ever held
/// hostage by the dialog.
///
/// [sessionId] is null only when the session could not be identified after
/// saving (an unsaved lesson row); the dialog is skipped by the caller then.
Future<int?> showQualityRatingDialog(BuildContext context) {
  return showDialog<int>(
    context: context,
    builder: (dialogContext) => const _QualityRatingDialog(),
  );
}

class _QualityRatingDialog extends StatelessWidget {
  const _QualityRatingDialog();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return AlertDialog(
      title: const Text('این مرور چطور بود؟'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'پاسخ شما فاصلهٔ مرور بعدی این درس را تنظیم می‌کند. '
            'اگر نمی‌دانید، بدون پاسخ ادامه دهید.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          _QualityOption(
            icon: Icons.sentiment_very_dissatisfied_rounded,
            label: 'فراموش کردم',
            description: 'مرور بعدی خیلی زودتر',
            color: colors.error,
            onTap: () =>
                Navigator.of(context).pop(AdaptiveMemoryService.qualityForgot),
          ),
          const SizedBox(height: 8),
          _QualityOption(
            icon: Icons.sentiment_dissatisfied_rounded,
            label: 'سخت بود',
            description: 'یادم ماند، اما با زحمت؛ مرور بعدی کمی زودتر',
            color: ChartColors.amber,
            onTap: () =>
                Navigator.of(context).pop(AdaptiveMemoryService.qualityHard),
          ),
          const SizedBox(height: 8),
          _QualityOption(
            icon: Icons.sentiment_neutral_rounded,
            label: 'معمولی',
            description: 'مطابق برنامهٔ ادامه',
            color: colors.onSurfaceVariant,
            onTap: () =>
                Navigator.of(context).pop(AdaptiveMemoryService.qualityNormal),
          ),
          const SizedBox(height: 8),
          _QualityOption(
            icon: Icons.sentiment_very_satisfied_rounded,
            label: 'راحت بودم',
            description: 'مرور بعدی دیرتر',
            color: theme.colorScheme.primary,
            onTap: () =>
                Navigator.of(context).pop(AdaptiveMemoryService.qualityEasy),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('بدون بازخورد'),
        ),
      ],
    );
  }
}

class _QualityOption extends StatelessWidget {
  const _QualityOption({
    required this.icon,
    required this.label,
    required this.description,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String description;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: Row(
            children: [
              Icon(icon, size: 22, color: color),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      description,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_left_rounded,
                size: 20,
                color: Colors.transparent,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
