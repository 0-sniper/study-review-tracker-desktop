import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/formatting/fa_format.dart';
import '../models/range_stats.dart';
import '../../../shared/models/statistics.dart';
import '../services/burnout_predictor.dart';
import '../../../shared/theme/app_theme.dart';
import './stats_type.dart';

/// The page's single sticky control bar, and the sheet's opening statement:
/// today's studied minutes set as the band's own numeral, the one sentence
/// that carries the day's facts, and the readings nothing else on the page
/// says (the streak record, the study status).
///
/// The HUD and the range selector used to be two stacked strips that ate
/// ~260px of chrome above the first band. They are one row now, and the row
/// opens like a masthead: the numeral is the sentence's own today figure, so
/// today's facts keep exactly one home while the first viewport gains its
/// focal point.
///
/// Past 1.4x text scale that row cannot hold its facts without cutting them,
/// so the bar stacks instead (see [stacksFacts]): the sentence takes its own
/// line on a narrow surface and the facts flow onto as many lines as they
/// need. Every fact keeps its whole wording; none is dropped.
///
/// The peak hour and the risk count used to appear here *and* as tiles in the
/// numbers band - the tiles are gone, so each fact has exactly one home.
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

  /// Facts give up their seats below this content width rather than
  /// overflowing: the range selector is the control that must survive.
  ///
  /// Measured against the row's inner width - the bar spans its sliver edge
  /// to edge, so the sliver says nothing about the room the row really has
  /// after its own 24px side padding.
  static const _factsFitWidth = 900.0;

  /// The bar's own horizontal padding; the difference between the sliver
  /// width the [LayoutBuilder] sees and the width the row lives in.
  static const _horizontalPadding = 24.0;

  /// The lede numeral's size - today's minutes as the band opens with them.
  static const double _numeralSize = 38;

  /// The goal ring's diameter at 1.0 text; it grows with the scale so the
  /// percentage inside stays whole, and stops at 1.6 so it never dwarfs the
  /// lede numeral.
  static const double _ringSize = 34;

  static double _ringDiameter(BuildContext context) =>
      _ringSize * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6);

  /// The band's height at 1.0 text - the floor.
  ///
  /// The row's tallest child at 1.0 is the lede numeral (38px line) over the
  /// 7px padding either side and the 2px section rule it closes with. The
  /// band grew from the 52 it had as a bare fact strip: the numeral is what
  /// makes the sheet open like a masthead instead of a toolbar.
  static const double height = 68;

  /// The band's height at the current text scale: the numeral line and the
  /// fact's two lines, from the theme's own styles plus the same chrome
  /// [height] accounts for. The page pins its sliver with this, so a doubled
  /// scaler gets a taller band instead of a clipped one.
  static double heightFor(BuildContext context) {
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final numeral = _lineHeight(_numeralStyle(theme), '۳', scaler);
    final value = _lineHeight(
      theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800),
      'م',
      scaler,
    );
    final label = _lineHeight(theme.textTheme.labelSmall, 'م', scaler);
    // Only the single row is stated: the stacked bar is as tall as its own
    // facts wrap to, and that count is a question about the width, which this
    // function cannot see.
    return math.max(height, math.max(numeral + 16, value + label + 16));
  }

  /// Above this text scale the single row cannot carry its facts any more -
  /// the window caption and the sentence were already being cut at 1.5x - so
  /// the bar stacks them instead of dropping or truncating them. It is a
  /// scale rule rather than a width measurement because the page decides
  /// between a pinned header (one stated height, no width yet) and a plain
  /// sliver (intrinsic height) before the bar is laid out.
  static const _stackScale = 1.4;

  static bool stacksFacts(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(1) > _stackScale;

  static TextStyle _numeralStyle(ThemeData theme) =>
      (theme.textTheme.headlineSmall ?? const TextStyle()).copyWith(
        fontSize: _numeralSize,
        fontWeight: FontWeight.w800,
        height: 1.05,
        color: theme.colorScheme.onSurface,
      );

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
          final showFacts =
              constraints.maxWidth - 2 * _horizontalPadding >= _factsFitWidth;
          // Below that width a warning still gets the row - it gives up its
          // label and the streak fact gives up its seat - because a burnout
          // warning that only exists on a wide window is not a warning. The
          // calm reading keeps the old behaviour and steps aside with the rest.
          final compactStatus =
              !showFacts && (status?.warning ?? false) ? status : null;
          final stacked = stacksFacts(context);

          // The lede: today's studied minutes at masthead size. It is the same
          // figure the sentence below carries - one fact, one home, set at the
          // size the sheet opens with.
          final lede = Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(faNum(studied ~/ 60), style: _numeralStyle(theme)),
              const SizedBox(width: 8),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'دقیقهٔ امروز',
                    style: StatsType.micro(context, muted: true),
                  ),
                  Text(
                    'از هدف ${faNum(goalMinutes)}',
                    style: StatsType.micro(context, muted: true),
                  ),
                ],
              ),
            ],
          );

          // The hairline that separates the lede from the readings.
          final rule = Container(
            width: 1,
            height: 30,
            color: colors.outlineVariant,
          );

          // The pills live in the window-total card now, so the band keeps the
          // active window as text: the reader can always see which scope they
          // are looking at.
          Text captionText({bool wrap = false}) => Text(
                'بازه: ${range.label}',
                maxLines: wrap ? null : 1,
                overflow: wrap ? null : TextOverflow.ellipsis,
                style: StatsType.micro(context, muted: true),
              );

          // One sentence with the facts in it, not two facts joined by a dot:
          // «۲ مرور، ۶۲ از ۲۵۰ دقیقهٔ امروز».
          Text sentenceText({bool wrap = false}) => Text(
                complete
                    ? 'هدف امروز کامل شد'
                    : '${faNum(today.reviewCount)} مرور، '
                        '${faNum(studied ~/ 60)} از '
                        '${faNum(goalMinutes)} دقیقهٔ امروز',
                maxLines: wrap ? null : 1,
                overflow: wrap ? null : TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              );

          // The ring sits against its sentence, not at the far end of the bar:
          // a progress ring 750px from the words it measures reads as a
          // second, unrelated fact.
          final ring = _GoalRing(
            size: _ringDiameter(context),
            progress: progress,
            percentage: (progress * 100).round(),
            complete: complete,
          );

          // A clause with its own unit, not two fragments joined by a dot:
          // «اکنون ۱۲ روز». Zero is not a streak to announce, so it falls
          // back to the bare noun the value explains.
          _Fact streakFact({bool wrap = false}) => _Fact(
                icon: Icons.local_fire_department_outlined,
                accent: ChartColors.interactive,
                value: '${faNum(longestStreak)} روز',
                label: currentStreak <= 0
                    ? 'رکورد'
                    : currentStreak < longestStreak
                        ? 'اکنون ${faNum(currentStreak)} روز'
                        : 'بهترین رکورد',
                wrap: wrap,
              );
          _Fact? statusFact({bool wrap = false}) => status == null
              ? null
              : _Fact(
                  icon: status.icon,
                  accent: status.accent,
                  value: status.value,
                  label: 'وضعیت مطالعه',
                  tooltip: status.tooltip,
                  wrap: wrap,
                );

          // The single row abbreviates under width pressure; the stacked bar
          // keeps every fact's whole wording and lets it flow.
          final streakSingle = streakFact();
          final streakFull = streakFact(wrap: true);
          final statusSingle = statusFact();
          final statusFull = statusFact(wrap: true);
          final warning = compactStatus == null
              ? null
              : _Fact(
                  icon: compactStatus.icon,
                  accent: compactStatus.accent,
                  value: compactStatus.value,
                  tooltip: compactStatus.tooltip,
                );

          // Below this width the facts each need their own line, and the
          // sentence cannot share the lede's.
          final narrow =
              constraints.maxWidth - 2 * _horizontalPadding < _factsFitWidth;

          return Container(
            // Opaque: a sticky strip that the content shows through is worse than
            // one that is simply there. The colour lives inside the decoration -
            // Container takes one or the other, not both.
            //
            // The bottom edge is the page's section rule - the same ink rule
            // every plate below carries across its top - so the control bar
            // reads as the sheet's masthead line.
            height: stacked ? null : heightFor(context),
            constraints:
                stacked ? const BoxConstraints(minHeight: height) : null,
            padding: const EdgeInsets.fromLTRB(
              _horizontalPadding,
              7,
              _horizontalPadding,
              7,
            ),
            decoration: BoxDecoration(
              color: colors.surface,
              border: Border(
                bottom: BorderSide(color: colors.onSurface, width: 2),
              ),
            ),
            child: stacked
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (narrow)
                        Row(
                          children: [
                            lede,
                            const Spacer(),
                            ring,
                          ],
                        )
                      else
                        Row(
                          children: [
                            lede,
                            const SizedBox(width: 14),
                            rule,
                            const SizedBox(width: 14),
                            Flexible(child: sentenceText(wrap: true)),
                            const SizedBox(width: 10),
                            ring,
                          ],
                        ),
                      if (narrow) ...[
                        const SizedBox(height: 6),
                        sentenceText(wrap: true),
                      ],
                      const SizedBox(height: 6),
                      // A Wrap, not columns: on a phone at 200% a line holds
                      // one fact, and each keeps its whole wording instead of
                      // being cut to fit a share of one row.
                      Wrap(
                        spacing: 14,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          captionText(wrap: true),
                          streakFull,
                          if (statusFull != null) statusFull,
                        ],
                      ),
                    ],
                  )
                : Row(
                    children: [
                      lede,
                      const SizedBox(width: 14),
                      rule,
                      const SizedBox(width: 14),
                      // The caption and the sentence yield in reading
                      // importance under width pressure, so at the widths where
                      // everything fits (every wide desktop) nothing is cut.
                      Flexible(fit: FlexFit.loose, child: captionText()),
                      const SizedBox(width: 12),
                      Flexible(
                        fit: FlexFit.loose,
                        flex: 2,
                        child: sentenceText(),
                      ),
                      const SizedBox(width: 10),
                      ring,
                      if (showFacts) ...[
                        // The facts sit at the far end only when they fit; a
                        // compact warning takes the room itself instead, so the
                        // sentence yields to it rather than the warning being
                        // cut short.
                        const Spacer(),
                        const SizedBox(width: 8),
                        streakSingle,
                        if (statusSingle != null) statusSingle,
                      ] else if (warning != null) ...[
                        const SizedBox(width: 8),
                        // The widest share: a burnout warning that only exists
                        // on a wide window is not a warning, so on the narrow
                        // bar it outbids the sentence and the caption for the
                        // room there is.
                        Flexible(flex: 6, child: warning),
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
    this.wrap = false,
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

  /// True in the stacked bar: the reading wraps instead of ending in an
  /// ellipsis, because there is a line to spare and a shortened fact is not a
  /// fact.
  final bool wrap;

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
                  maxLines: wrap ? null : 1,
                  overflow: wrap ? null : TextOverflow.ellipsis,
                ),
                if (label != null)
                  Text(
                    label!,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: wrap ? null : 1,
                    overflow: wrap ? null : TextOverflow.ellipsis,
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
    required this.size,
    required this.progress,
    required this.percentage,
    required this.complete,
  });

  final double size;
  final double progress;
  final int percentage;
  final bool complete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: 'پیشرفت هدف امروز',
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            RepaintBoundary(
              child: CustomPaint(
                size: Size(size, size),
                painter: _HudRingPainter(progress: progress),
              ),
            ),
            // The unit travels with the number: a bare «۴» in a ring read as a
            // count of something.
            Text(
              complete ? '✓' : '${faNum(percentage)}٪',
              maxLines: 1,
              // The circle is a fixed 34px shape, so the percentage stops
              // growing before it wraps inside it.
              textScaler: MediaQuery.textScalerOf(context).clamp(
                maxScaleFactor: 1.3,
              ),
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 12,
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
    final radius = size.shortestSide / 2 - 3;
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
