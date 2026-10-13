// The backtest card: how well the scheduler's own parameters predict the
// user's actual recall grades, measured against the published defaults.
//
// This is the user-facing evidence for "your fit helps" - the optimizer's
// own held-out validation is a fitting-time diagnostic, while this card
// replays the recent graded history and counts what the predictions got
// right. Two columns compare the parameter sets on the same reviews, and
// the verdict band says which one won on the two displayed penalties.

import 'package:flutter/material.dart';

import '../../core/formatting/fa_format.dart';
import '../../models/backtest_result.dart';
import '../../theme/app_theme.dart';

class BacktestCard extends StatelessWidget {
  const BacktestCard({super.key, required this.result});

  final BacktestResult result;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      child: result.isEmpty
          ? _emptyState(theme)
          : _results(theme, result.totalReviews),
    );
  }

  Widget _emptyState(ThemeData theme) {
    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.12),
          ),
          child: Icon(
            Icons.psychology_outlined,
            size: 15,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'ارزیابی مدل پیش‌بینی',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                'داده کافی برای ارزیابی نیست',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _results(ThemeData theme, int total) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: ChartColors.interactive.withValues(alpha: 0.20),
              ),
              child: const Icon(
                Icons.psychology_outlined,
                size: 15,
                color: ChartColors.interactive,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'ارزیابی مدل پیش‌بینی',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                '${faNum(total)} مرور در ${faNum(result.windowDays)} روز',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _Column(
                label: 'شخصی‌سازی‌شده',
                accuracy: result.calibratedAccuracy,
                logLoss: result.calibratedLogLoss,
                brier: result.calibratedBrier,
                emphasized: true,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _Column(
                label: 'پیش‌فرض',
                accuracy: result.defaultAccuracy,
                logLoss: result.defaultLogLoss,
                brier: result.defaultBrier,
                emphasized: false,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _verdict(theme),
      ],
    );
  }

  /// Three exactly-partitioned states: the calibrated model won, the
  /// defaults won, or no parameter set is measurably better on these data.
  /// The verdict decides on the two penalties the columns print
  /// (log-loss and Brier), and each message names exactly that basis -
  /// accuracy is displayed but only ever summarizes; it has no vote, so no
  /// message may quote it.
  Widget _verdict(ThemeData theme) {
    final String message;
    final IconData icon;
    final Color accent;
    if (result.calibratedIsBetter) {
      message =
          'مدل شخصی‌سازی‌شده در هر دو خطای نمایش‌داده‌شده بهتر پیش‌بینی می‌کند';
      icon = Icons.trending_up;
      accent = ChartColors.interactive;
    } else if (result.defaultIsBetter) {
      message =
          'پارامترهای پیش‌فرض در هر دو خطای نمایش‌داده‌شده بهتر پیش‌بینی می‌کنند';
      icon = Icons.info_outline;
      accent = theme.colorScheme.onSurfaceVariant;
    } else {
      message = 'تفاوت قابل اندازه‌گیری نیست';
      icon = Icons.info_outline;
      accent = theme.colorScheme.onSurfaceVariant;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(icon, size: 14, color: accent),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: accent,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Column extends StatelessWidget {
  const _Column({
    required this.label,
    required this.accuracy,
    required this.logLoss,
    required this.brier,
    required this.emphasized,
  });

  final String label;
  final double accuracy;
  final double logLoss;
  final double brier;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = emphasized
        ? ChartColors.interactive
        : theme.colorScheme.onSurfaceVariant;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          faPercent((accuracy * 100).round()),
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w800,
            color: accent,
          ),
        ),
        Text(
          'خطای لگاریتمی: ${faNum(logLoss, fractionDigits: 2)}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          'خطای مربعی: ${faNum(brier, fractionDigits: 2)}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
