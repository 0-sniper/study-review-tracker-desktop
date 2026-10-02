import 'package:flutter/material.dart';

import '../../core/formatting/fa_format.dart';
import '../../models/range_stats.dart';
import '../../theme/app_theme.dart';
import 'stats_type.dart';

/// This week / this month, with the change against the equally long window
/// before it.
///
/// The old page showed a bare number in a 500px tile, plus a separate
/// «نسبت به هفتهٔ قبل» card whose scope was never stated. Here the delta
/// belongs to the number it describes, and the mini bars show the shape of
/// the period instead of leaving the tile empty.
class PeriodCard extends StatelessWidget {
  const PeriodCard({super.key, required this.period});

  final PeriodComparison period;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final delta = period.timeDeltaPercent;
    final up = (delta ?? 0) > 0;
    final flat = delta == null || delta == 0;

    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.6)),
      ),
      clipBehavior: Clip.antiAlias,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: ChartColors.teal.withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.calendar_view_week_outlined,
                  size: 15,
                  color: ChartColors.teal,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(period.label, style: StatsType.label(context)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Flexible(
                child: Text(
                  faDuration(period.currentSeconds),
                  style: StatsType.tileNumber(context, colors.onSurface),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              if (!flat)
                Container(
                  margin: const EdgeInsets.only(bottom: 3),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color:
                        (up ? const Color(0xFF4C7D3B) : const Color(0xFFC25767))
                            .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    rtl('${up ? '↑' : '↓'} ${faNum(delta.abs())}٪'),
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: up
                          ? const Color(0xFF4C7D3B)
                          : const Color(0xFFC25767),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 2),
          // The window's own extent, always. "این ماه" is a month-to-date and
          // can easily exceed the dashboard's 28-day window, which read as a
          // contradiction next to the window total unless the card says so.
          Text(
            faDotJoin([
              period.windowLabel,
              '${faNum(period.currentReviews)} مرور',
            ]),
            style: StatsType.micro(context),
          ),
          const SizedBox(height: 2),
          if (!flat)
            Text(
              'نسبت به ${period.label == 'این هفته' ? 'هفتهٔ قبل' : 'ماه قبل'}',
              style: StatsType.micro(context),
            ),
          const SizedBox(height: 12),
          // A fixed height, not `Expanded`: the bento row uses
          // `IntrinsicHeight` to give every tile in a row the same height, and
          // IntrinsicHeight cannot measure a LayoutBuilder. So the card keeps
          // a natural height and the row stretches it, and the bars keep a
          // height of their own rather than a share of a stretched one.
          _MiniBars(values: period.dailyMinutes),
        ],
      ),
    );
  }
}

/// The shape of a period, one thin bar per day. Older days sit to the right
/// (RTL), so the newest day is where the eye lands.
///
/// A fixed height because the bento row stretches its tiles with
/// The shape of a period, one thin bar per day. Older days sit to the right
/// (RTL), so the newest day is where the eye lands.
///
/// A fixed height because the bento row stretches its tiles with
/// `IntrinsicHeight`, which cannot measure a [LayoutBuilder] - and a
/// flexible bar would only trade dead space for a card that stretches to
/// fit whichever tile happened to be tallest.
class _MiniBars extends StatelessWidget {
  const _MiniBars({required this.values});

  final List<double> values;

  static const _barArea = 32.0;
  @override
  Widget build(BuildContext context) {
    final baseline = Theme.of(context).colorScheme.outlineVariant;
    if (values.isEmpty) {
      return Container(
        height: _barArea,
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: baseline, width: 1)),
        ),
      );
    }
    var maxValue = 0.0;
    for (final value in values) {
      if (value > maxValue) maxValue = value;
    }
    final spacing = values.length > 16 ? 2.0 : 4.0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: _barArea,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = values.length - 1; i >= 0; i--)
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: i == values.length - 1 ? 0 : spacing,
                    ),
                    child: _MiniBar(
                      value: values[i],
                      maxValue: maxValue,
                      barArea: _barArea,
                      baseline: baseline,
                    ),
                  ),
                ),
            ],
          ),
        ),
        // Grounding line: without it the bars float, especially a single
        // tall bar beside a flat rest (a month-to-date window).
        Container(height: 1, color: baseline),
      ],
    );
  }
}

/// One bar of the period shape: a vertical gradient (solid crown fading
/// down) with a rounded top, over a hairline baseline. The peak day keeps
/// full strength while the rest step back, so the eye finds the busiest day
/// without reading a single number.
class _MiniBar extends StatelessWidget {
  const _MiniBar({
    required this.value,
    required this.maxValue,
    required this.barArea,
    required this.baseline,
  });

  final double value;
  final double maxValue;
  final double barArea;
  final Color baseline;

  @override
  Widget build(BuildContext context) {
    if (value <= 0 || maxValue <= 0) {
      return Container(
        height: 2,
        decoration: BoxDecoration(
          color: baseline.withValues(alpha: 0.5),
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(2),
          ),
        ),
      );
    }
    final peak = value >= maxValue;
    final height =
        (2 + (value / maxValue) * (barArea - 2)).clamp(2.0, barArea);
    final strength = peak ? 1.0 : 0.72;
    return Container(
      height: height,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            ChartColors.teal.withValues(alpha: strength),
            ChartColors.teal.withValues(alpha: 0.30 * strength + 0.08),
          ],
        ),
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(4),
        ),
      ),
    );
  }
}
