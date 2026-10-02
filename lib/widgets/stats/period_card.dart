import 'package:flutter/material.dart';

import '../../core/formatting/fa_format.dart';
import '../../models/range_stats.dart';
import '../../theme/app_theme.dart';
import 'stats_type.dart';

/// This week / this month, with the change against the equally long window
/// before it.
///
/// A number tile only: the day-by-day shape lives in the dedicated week and
/// month charts ahead of the radar, so the tile stays compact and no shape
/// is drawn twice.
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
        ],
      ),
    );
  }
}
