// The backtest card: the calibration's own held-out evidence, shown to the
// user.
//
// The optimizer fits the scheduler's parameters on the older graded reviews
// and judges the fit on the most recent ones, which the search never trained
// on. This card prints that held-out comparison - default vs fitted log-loss
// and Brier - and states the decision the app already made from it
// ([FsrsCalibration.personalized]). It runs no replay of its own, so the
// numbers here can never disagree with the scheduler about the fit.

import 'package:flutter/material.dart';

import '../../core/formatting/fa_format.dart';
import '../../services/fsrs_optimizer.dart';
import '../../theme/app_theme.dart';

class BacktestCard extends StatelessWidget {
  const BacktestCard({super.key, required this.calibration});

  /// The latest calibration outcome, or null before the first fit attempt.
  final FsrsCalibration? calibration;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fit = calibration;

    // Every state decision lives in [FsrsCalibration] - the widget only
    // maps the calibration's state to its copy and its numbers.
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      child: switch (fit.cardVerdict) {
        CalibrationVerdict.notAttempted => _emptyState(theme, true),
        CalibrationVerdict.notEnoughData => _emptyState(theme, false),
        _ => _results(theme, fit!),
      },
    );
  }

  Widget _emptyState(ThemeData theme, bool neverRan) {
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
                neverRan
                    ? 'داده کافی برای ارزیابی نیست'
                    : 'هنوز دادهٔ کافی برای شخصی‌سازی نیست',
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

  Widget _results(ThemeData theme, FsrsCalibration fit) {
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
                '${faNum(fit.holdoutEvents)} مرور اخیر',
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
                logLoss: fit.calibratedHoldoutLogLoss,
                brier: fit.calibratedHoldoutBrier,
                emphasized: true,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _Column(
                label: 'پیش‌فرض',
                logLoss: fit.defaultHoldoutLogLoss,
                brier: fit.defaultHoldoutBrier,
                emphasized: false,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _verdict(theme, fit),
        const SizedBox(height: 8),
        Text(
          'قضاوت روی ${faNum(fit.holdoutEvents)} مرور اخیر که فیت آن‌ها را '
          'ندیده است (شامل ${faNum(fit.holdoutLapses)} فراموشی).',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  /// The verdict is computed once, in [FsrsCalibration.verdict] - the single
  /// owner of the significance call - and the card only renders the copy.
  /// A win is named only when both held-out penalties clear the calibration
  /// significance threshold, and the message names exactly both displayed
  /// penalties - no claim may name a basis the columns never printed. A
  /// thin *accepted* fit reads not-measurable (the scheduler may still run
  /// it, but this text claims nothing); a rejected fit confirms the
  /// defaults.
  Widget _verdict(ThemeData theme, FsrsCalibration fit) {
    final String message;
    final IconData icon;
    final Color accent;
    switch (fit.verdict) {
      case CalibrationVerdict.personalizedWin:
        message = 'مدل شخصی‌سازی‌شده خطای لگاریتمی را '
            '${faPercent(fit.displayedLogLossGain)} و خطای مربعی را '
            '${faPercent(fit.displayedBrierGain)} کم کرد';
        icon = Icons.trending_up;
        accent = ChartColors.interactive;
      case CalibrationVerdict.notMeasurable:
        message = 'تفاوت قابل اندازه‌گیری نیست';
        icon = Icons.remove;
        accent = theme.colorScheme.onSurfaceVariant;
      case CalibrationVerdict.defaultsConfirmed:
        message = 'پارامترهای پیش‌فرض روی مرورهای کنارگذاشته‌شده تأیید شدند';
        icon = Icons.info_outline;
        accent = theme.colorScheme.onSurfaceVariant;
      // Not reachable through [FsrsCalibrationCard.cardVerdict] - the two
      // no-evidence states render as the empty state above this branch -
      // but the switch stays explicit so the compiler pins the exhaustion.
      case CalibrationVerdict.notEnoughData:
      case CalibrationVerdict.notAttempted:
        throw StateError('no-evidence states render via _emptyState');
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
    required this.logLoss,
    required this.brier,
    required this.emphasized,
  });

  final String label;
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
          'خطای لگاریتمی: ${faNum(logLoss, fractionDigits: 2)}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: accent,
            fontWeight: FontWeight.w600,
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
