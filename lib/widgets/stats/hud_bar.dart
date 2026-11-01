import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/formatting/fa_format.dart';
import '../../models/range_stats.dart';
import '../../models/statistics.dart';
import '../../services/burnout_predictor.dart';
import '../../theme/app_theme.dart';
import 'stats_type.dart';

/// The page's single sticky control bar: the window selector and the three
/// facts that describe "right now".
///
/// The HUD and the range selector used to be two stacked strips that ate
/// ~260px of chrome above the first band, together with the per-band window
/// caption repeating what the selector already said. They are one row now.
///
/// It carries only what nothing else on the page says: today's progress, the
/// streak record, and the study status. The peak hour and the
/// risk count used to appear here *and* as tiles in the numbers band - the
/// tiles are gone, so each fact has exactly one home.
class HudBar extends StatelessWidget {
  const HudBar({
    super.key,
    required this.today,
    required this.goalMinutes,
    required this.range,
    required this.onRangeChanged,
    required this.longestStreak,
    required this.currentStreak,
    required this.riskCount,
    this.burnout,
  });

  final PeriodSummary today;
  final int goalMinutes;

  /// The active window and how to change it. Sticky with the facts, so the
  /// control that re-scopes the whole page never scrolls out of reach.
  final StatsRange range;
  final ValueChanged<StatsRange> onRangeChanged;

  final int longestStreak;
  final int currentStreak;
  final int riskCount;

  /// The assessment behind the study-status fact: one always-visible fact
  /// whenever an assessment exists, with the level, the trend watch and the
  /// risk count all reading off it.
  final BurnoutRisk? burnout;

  int get _studiedSeconds => today.totalSeconds;

  /// Facts give up their labels below this width rather than overflowing: the
  /// range selector is the control that must survive.
  static const _factsFitWidth = 900.0;

  /// The bar's height at 1.0 text - the floor, and the exact height the page
  /// pinned before text scaling existed.
  ///
  /// The row's height is set by its tallest child, and that is the two-line
  /// `_Fact` (value over label, ~36px) - not the range pills, which were never
  /// the tallest thing here. 52 is that 36 plus 7px of padding either side and
  /// the 1px bottom border. The bar is 4px slimmer than the 56 it was when the
  /// pills were still in it, and no thinner: the pills were not what made it
  /// tall.
  static const double height = 52;

  /// The bar's height at the current text scale: the fact's two lines from
  /// the theme's own styles plus the same chrome [height] accounts for. The
  /// page pins its sliver with this, so a doubled scaler gets a taller bar
  /// instead of a clipped fact.
  static double heightFor(BuildContext context) {
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final value = _lineHeight(
      theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800),
      'م',
      scaler,
    );
    final label = _lineHeight(theme.textTheme.labelSmall, 'م', scaler);
    return math.max(height, value + label + 16);
  }

  static double _lineHeight(TextStyle? style, String text, TextScaler scaler) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.rtl,
      textScaler: scaler,
    )..layout();
    return painter.height;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final target = goalMinutes * 60;
    final studied = _studiedSeconds;
    final progress = target <= 0 ? 0.0 : (studied / target).clamp(0.0, 1.0);
    final complete = target > 0 && studied >= target;
    final risk = burnout;
    final status = risk == null ? null : _statusView(risk, riskCount);

    return Directionality(
      textDirection: TextDirection.rtl,
      // Measured on the bar's *own* constraints, not the window's: the page
      // sits beside a 300px sidebar, so the window width says nothing about
      // how much room this row actually has.
      child: LayoutBuilder(
        builder: (context, constraints) {
          final showFacts = constraints.maxWidth >= _factsFitWidth;
          // Below that width a warning still gets the row - it gives up its
          // label and the streak fact gives up its seat - because a burnout
          // warning that only exists on a wide window is not a warning. The
          // calm reading keeps the old behaviour and steps aside with the rest.
          final compactStatus =
              !showFacts && (status?.warning ?? false) ? status : null;
          return Container(
            // Opaque: a sticky strip that the content shows through is worse than
            // one that is simply there. The colour lives inside the decoration -
            // Container takes one or the other, not both.
            //
            // The height is stated, not inferred: the delegate gives this sliver
            // exactly [heightFor], and a pinned header whose child comes out
            // shorter leaves unpainted space the sliver asserts on.
            //
            // The bottom edge is the page's section rule - the same ink rule
            // every plate below carries across its top - so the control bar
            // reads as the sheet's masthead line.
            height: heightFor(context),
            padding: const EdgeInsets.fromLTRB(24, 7, 24, 7),
            decoration: BoxDecoration(
              color: colors.surface,
              border: Border(
                bottom: BorderSide(color: colors.onSurface, width: 2),
              ),
            ),
            child: Row(
              children: [
                // The pills live in the window-total card now, so the bar opens
                // with the active window as text: the reader can always see
                // which scope they are looking at, and the control itself sits
                // with the number it re-scopes.
                Text(
                  'بازه: ${range.label}',
                  style: StatsType.micro(context, muted: true),
                ),
                const SizedBox(width: 12),
                Flexible(
                  fit: FlexFit.loose,
                  child: Text(
                    // One sentence with the facts in it, not two facts joined
                    // by a dot: «۲ مرور، ۶۲ از ۲۵۰ دقیقهٔ امروز».
                    complete
                        ? 'هدف امروز کامل شد'
                        : '${faNum(today.reviewCount)} مرور، '
                            '${faNum(studied ~/ 60)} از '
                            '${faNum(goalMinutes)} دقیقهٔ امروز',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                // The ring sits against its sentence, not at the far end of
                // the bar: a progress ring 750px from the words it measures
                // reads as a second, unrelated fact.
                const SizedBox(width: 10),
                _GoalRing(
                  progress: progress,
                  percentage: (progress * 100).round(),
                  complete: complete,
                ),
                if (showFacts) ...[
                  // The facts sit at the far end only when they fit; a compact
                  // warning takes the room itself instead, so the sentence
                  // yields to it rather than the warning being cut short.
                  const Spacer(),
                  const SizedBox(width: 8),
                  _Fact(
                    icon: Icons.local_fire_department_outlined,
                    accent: ChartColors.interactive,
                    value: '${faNum(longestStreak)} روز',
                    // A clause with its own unit, not two fragments joined by
                    // a dot: «اکنون ۱۲ روز». Zero is not a streak to announce,
                    // so it falls back to the bare noun the value explains.
                    label: currentStreak <= 0
                        ? 'رکورد'
                        : currentStreak < longestStreak
                            ? 'اکنون ${faNum(currentStreak)} روز'
                            : 'بهترین رکورد',
                  ),
                  if (status != null)
                    _Fact(
                      icon: status.icon,
                      accent: status.accent,
                      value: status.value,
                      label: 'وضعیت مطالعه',
                      tooltip: status.tooltip,
                    ),
                ] else if (compactStatus != null) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    flex: 5,
                    child: _Fact(
                      icon: compactStatus.icon,
                      accent: compactStatus.accent,
                      value: compactStatus.value,
                      tooltip: compactStatus.tooltip,
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// The study-status fact's content in one place: the level decides the
/// headline and its tone, the assessment's trend signal reads out the low
/// level, and the hover carries the assessor's next step with the risk count
/// when there is one.
({
  String value,
  IconData icon,
  Color accent,
  String? tooltip,
  bool warning,
}) _statusView(
  BurnoutRisk burnout,
  int riskCount,
) {
  final String value;
  final IconData icon;
  final Color accent;
  // Which readings are warnings, decided where the wording is decided: a
  // warning keeps a seat in the bar even below the width where the facts fit.
  final bool warning;
  // Exhaustive on purpose: a new level has to say how it reads here instead
  // of quietly arriving as a steady routine.
  switch (burnout.level) {
    case BurnoutRiskLevel.high:
      value = 'احتمال فرسودگی بالا';
      icon = Icons.bedtime_outlined;
      accent = ChartColors.negative;
      warning = true;
    case BurnoutRiskLevel.medium:
      value = 'احتمال فرسودگی متوسط';
      icon = Icons.bedtime_outlined;
      accent = ChartColors.amber;
      warning = true;
    case BurnoutRiskLevel.low:
      // The level alone is calm, so the assessment's own trend signal decides
      // which of the two remaining readings this is.
      if (burnout.isTrendDeclining) {
        value = 'روند مطالعه کاهشی';
        icon = Icons.warning_amber_rounded;
        accent = ChartColors.amber;
        warning = true;
      } else {
        value = 'روال منظم است';
        icon = Icons.check_circle_outline_rounded;
        accent = ChartColors.positive;
        warning = false;
      }
  }

  final action = burnout.recommendedAction.trim();
  return (
    value: value,
    icon: icon,
    accent: accent,
    warning: warning,
    tooltip: action.isEmpty
        ? null
        : riskCount > 0
            ? '$action\n${faNum(riskCount)} درس در خطر'
            : action,
  );
}

/// One reading in the bar: a value over its label, both on one line so the
/// strip stays a single row at every width.
class _Fact extends StatelessWidget {
  const _Fact({
    required this.icon,
    required this.accent,
    required this.value,
    this.label,
    this.tooltip,
  });

  final IconData icon;
  final Color accent;
  final String value;

  /// The line under the value, when the bar has room for it. Null drops it:
  /// the narrow bar shows the warning reading alone.
  final String? label;

  /// The full sentence behind a fact, when the bar itself only has room for
  /// its headline - the burnout action, for instance. Null adds no tooltip.
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fact = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // The colour lives in the dot, not in the words: full-strength
          // status green and red next to the teal data and the amber "now"
          // made status compete with data. The meaning survives the softening
          // because the icons themselves are unchanged.
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: accent.withValues(alpha: 0.20),
            ),
            child: Icon(icon, size: 15, color: accent),
          ),
          const SizedBox(width: 8),
          // Flexible so the reading ellipsizes rather than overflowing when
          // the bar is narrow: a Row hands its inflexible children unbounded
          // width, and the value alone is wider than a compact bar's share.
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (label != null)
                  Text(
                    label!,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    final message = tooltip;
    if (message == null) return fact;
    return Tooltip(message: message, child: fact);
  }
}

class _GoalRing extends StatelessWidget {
  const _GoalRing({
    required this.progress,
    required this.percentage,
    required this.complete,
  });

  final double progress;
  final int percentage;
  final bool complete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: 'پیشرفت هدف امروز',
      child: SizedBox(
        width: 34,
        height: 34,
        child: Stack(
          alignment: Alignment.center,
          children: [
            RepaintBoundary(
              child: CustomPaint(
                size: const Size(34, 34),
                painter: _HudRingPainter(progress: progress),
              ),
            ),
            // The unit travels with the number: a bare «۴» in a ring read as a
            // count of something.
            Text(
              complete ? '✓' : '${faNum(percentage)}٪',
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HudRingPainter extends CustomPainter {
  _HudRingPainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    const radius = 14.0;
    final rect = Rect.fromCircle(center: center, radius: radius);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = ChartColors.teal.withValues(alpha: 0.16)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5,
    );
    if (progress <= 0) return;
    canvas.drawArc(
      rect,
      -1.5708,
      3.14159 * 2 * progress.clamp(0.0, 1.0),
      false,
      Paint()
        ..color = ChartColors.teal
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _HudRingPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
