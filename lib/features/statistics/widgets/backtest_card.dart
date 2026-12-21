// The backtest card: the calibration's own held-out evidence, shown to the
// user.
//
// The optimizer fits the scheduler's parameters on the older graded reviews
// and judges the fit on the most recent ones, which the search never trained
// on. This card prints that held-out comparison - default vs fitted log-loss
// and Brier - and states the decision the app already made from it
// ([FsrsCalibration.personalized]). It runs no replay of its own, so the
// numbers here can never disagree with the scheduler about the fit.
//
// Trust comes from the rest of the evidence as well: how much of the graded
// history the curve can read ([FsrsCalibration.coverage]), how far the
// running model's predicted recall sat from what happened
// ([FsrsCalibration.expectedCalibrationError]), and the reliability curve
// those two numbers summarize. A thin held-out window says so rather than
// printing a confident-looking ECE.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/formatting/fa_format.dart';
import '../../review/services/fsrs_optimizer.dart';
import '../../../shared/theme/app_theme.dart';
import '../../../shared/widgets/common/editorial_plate.dart';

class BacktestCard extends StatelessWidget {
  const BacktestCard({super.key, required this.calibration});

  /// The latest calibration outcome, or null before the first fit attempt.
  final FsrsCalibration? calibration;

  /// Below this many held-out reviews the reliability curve rests on too few
  /// points to read as settled; the card warns instead of letting the ECE
  /// look more precise than the window can support.
  static const int lowEvidenceHoldout = 16;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fit = calibration;

    // Every state decision lives in [FsrsCalibration] - the widget only
    // maps the calibration's state to its copy and its numbers, and the
    // surface it prints on is the page's own plate.
    return EditorialPlate(
      child: switch (fit.cardVerdict) {
        CalibrationVerdict.notAttempted => _neverRan(theme),
        CalibrationVerdict.notEnoughData => _notEnoughData(theme, fit!),
        _ => _results(theme, fit!),
      },
    );
  }

  Widget _titleRow(ThemeData theme, {required bool active, Widget? trailing}) {
    final accent =
        active ? ChartColors.interactive : theme.colorScheme.onSurfaceVariant;
    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: accent.withValues(alpha: active ? 0.20 : 0.12),
          ),
          child: Icon(
            Icons.psychology_outlined,
            size: 15,
            color: accent,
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
        if (trailing != null) trailing,
      ],
    );
  }

  Widget _neverRan(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _titleRow(theme, active: false),
        const SizedBox(height: 6),
        Text(
          'داده کافی برای ارزیابی نیست',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _notEnoughData(ThemeData theme, FsrsCalibration fit) {
    final required = fit.requiredInformativeEvents;
    final missing = math.max(0, required - fit.informativeEvents);
    final progress = required <= 0
        ? 0.0
        : (fit.informativeEvents / required).clamp(0.0, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _titleRow(theme, active: false),
        const SizedBox(height: 8),
        if (missing > 0) ...[
          Text(
            '${faNum(fit.informativeEvents)} از ${faNum(required)} مرور لازم',
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 5,
              backgroundColor: theme.colorScheme.surfaceContainerHighest,
              color: ChartColors.interactive,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${faNum(missing)} مرور مؤثر دیگر تا شخصی‌سازی',
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'مرورهای هم‌روز و اولین مرور هر درس در این شمارش نمی‌آیند.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ] else if (fit.blocker == CalibrationBlocker.holdoutMix) ...[
          Text(
            'مرور کافی هست، اما پنجرهٔ اخیر برای سنجش کافی نیست',
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'برای سنجش، پنجرهٔ اخیر باید دست‌کم ۲ فراموشی و ۶ یادآوری '
            'داشته باشد (اکنون ${faNum(fit.holdoutLapses)} فراموشی و '
            '${faNum(fit.holdoutEvents - fit.holdoutLapses)} یادآوری).',
            style: theme.textTheme.bodySmall?.copyWith(
              height: 1.5,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'یک پنجرهٔ همه‌یادآوری برای هیچ پارامتری قابل سنجش نیست.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ] else if (fit.blocker == CalibrationBlocker.tierTooThin) ...[
          Text(
            'مرورهای آموزشی برای فیت کافی نیست',
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'پنجرهٔ اخیر مرورهای زیادی را کنار گذاشته و برای جست‌وجوی '
            'پارامترها چیز کافی نمانده است.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ] else
          Text(
            'هنوز دادهٔ کافی برای شخصی‌سازی نیست',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        if (fit.gradedEvents > 0) ...[
          const SizedBox(height: 8),
          Text(
            '${faNum(fit.informativeEvents)} مرور از '
            '${faNum(fit.gradedEvents)} مرور نمره‌دار قابل خواندن است.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }

  Widget _results(ThemeData theme, FsrsCalibration fit) {
    // On a rejection the deployed model is the fallback, so the left column
    // prints the refused fit's own held-out scores (kept in
    // attemptedHoldout*), not the baseline again under a "personalized"
    // label. Accepted fits print the deployed fitted scores as before.
    final hasAttempted = fit.attemptedHoldoutLogLoss != null &&
        fit.attemptedHoldoutBrier != null;
    final leftLabel = fit.personalized
        ? 'شخصی‌سازی‌شده'
        : (hasAttempted ? 'فیت‌شده' : 'مدل پیشنهادی');
    final leftLogLoss = fit.personalized
        ? fit.calibratedHoldoutLogLoss
        : (fit.attemptedHoldoutLogLoss ?? fit.calibratedHoldoutLogLoss);
    final leftBrier = fit.personalized
        ? fit.calibratedHoldoutBrier
        : (fit.attemptedHoldoutBrier ?? fit.calibratedHoldoutBrier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _titleRow(
          theme,
          active: true,
          trailing: Container(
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
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _Column(
                label: leftLabel,
                logLoss: leftLogLoss,
                brier: leftBrier,
                emphasized: fit.personalized,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _Column(
                label: 'پیش‌فرض',
                logLoss: fit.defaultHoldoutLogLoss,
                brier: fit.defaultHoldoutBrier,
                emphasized: !fit.personalized,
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
        if (fit.gradedEvents > 0 || fit.reliability.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              if (fit.gradedEvents > 0)
                Text(
                  'پوشش: ${faPercent((fit.coverage * 100).round())} از '
                  '${faNum(fit.gradedEvents)} مرور نمره‌دار',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              if (fit.reliability.isNotEmpty)
                Text(
                  'خطای کالیبراسیون: '
                  '${faPercent((fit.expectedCalibrationError * 100).round())}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ],
        if (fit.reliability.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            'نمودار اعتماد',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 5),
          _ReliabilityChart(bins: fit.reliability),
          const SizedBox(height: 5),
          Text(
            'خط مورب، کالیبراسیون کامل است.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        if (fit.reliability.isNotEmpty &&
            fit.holdoutEvents < lowEvidenceHoldout) ...[
          const SizedBox(height: 8),
          _lowEvidence(theme, fit),
        ],
      ],
    );
  }

  Widget _lowEvidence(ThemeData theme, FsrsCalibration fit) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: ChartColors.amber.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.info_outline,
            size: 14,
            color: ChartColors.amber,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'شاهد کم: ${faNum(fit.holdoutEvents)} مرور برای خواندن مطمئن '
              'این نمودار کم است.',
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: ChartColors.amber,
              ),
            ),
          ),
        ],
      ),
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
        if (fit.attemptedHoldoutLogLoss != null) {
          final bar =
              faPercent((fit.requiredRelativeImprovement * 100).round());
          message = 'فیت پیشنهادی به مرز $bar نرسید؛ پارامترهای پیش‌فرض ماندند';
        } else {
          message = 'پارامترهای پیش‌فرض روی مرورهای کنارگذاشته‌شده تأیید شدند';
        }
        icon = Icons.info_outline;
        accent = theme.colorScheme.onSurfaceVariant;
      // Not reachable through [FsrsCalibrationCard.cardVerdict] - the two
      // no-evidence states render as the empty state above this branch -
      // but the switch stays explicit so the compiler pins the exhaustion.
      case CalibrationVerdict.notEnoughData:
      case CalibrationVerdict.notAttempted:
        throw StateError('no-evidence states render via _notEnoughData');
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

/// The reliability curve: each dot is one probability bin, its horizontal
/// position the model's mean prediction and its vertical position the share
/// the user actually recalled. The diagonal is perfect calibration; a model
/// below it is over-confident, above it under-confident.
class _ReliabilityChart extends StatelessWidget {
  const _ReliabilityChart({required this.bins});

  final List<CalibrationBin> bins;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: 'نمودار اعتماد مدل',
      child: SizedBox(
        height: 104,
        width: double.infinity,
        child: CustomPaint(
          painter: _ReliabilityPainter(
            bins: bins,
            accent: ChartColors.interactive,
            guide: colors.onSurfaceVariant.withValues(alpha: 0.35),
            frame: colors.outlineVariant,
          ),
        ),
      ),
    );
  }
}

class _ReliabilityPainter extends CustomPainter {
  const _ReliabilityPainter({
    required this.bins,
    required this.accent,
    required this.guide,
    required this.frame,
  });

  final List<CalibrationBin> bins;
  final Color accent;
  final Color guide;
  final Color frame;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || bins.isEmpty) return;
    const pad = 4.0;
    final rect = Rect.fromLTRB(
      pad,
      pad,
      size.width - pad,
      size.height - pad,
    );
    if (rect.width <= 0 || rect.height <= 0) return;

    canvas.drawRect(
      rect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = frame.withValues(alpha: 0.7),
    );

    // Perfect calibration: predicted == observed.
    canvas.drawLine(
      rect.bottomLeft,
      rect.topRight,
      Paint()
        ..strokeWidth = 1
        ..color = guide,
    );

    final ordered = [...bins]
      ..sort((a, b) => a.predicted.compareTo(b.predicted));
    Offset pointOf(CalibrationBin bin) => Offset(
          rect.left + rect.width * bin.predicted,
          rect.bottom - rect.height * bin.observed,
        );

    if (ordered.length > 1) {
      final first = pointOf(ordered.first);
      final path = Path()..moveTo(first.dx, first.dy);
      for (final bin in ordered.skip(1)) {
        final point = pointOf(bin);
        path.lineTo(point.dx, point.dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..strokeCap = StrokeCap.round
          ..color = accent.withValues(alpha: 0.55),
      );
    }

    final maxCount = ordered.fold<int>(
      0,
      (most, bin) => math.max(most, bin.count),
    );
    for (final bin in ordered) {
      final radius = 2.5 + 2.5 * math.sqrt(bin.count / maxCount);
      canvas.drawCircle(pointOf(bin), radius, Paint()..color = accent);
    }
  }

  @override
  bool shouldRepaint(_ReliabilityPainter oldDelegate) =>
      oldDelegate.bins != bins ||
      oldDelegate.accent != accent ||
      oldDelegate.guide != guide ||
      oldDelegate.frame != frame;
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
