import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/statistics.dart';
import '../core/formatting/fa_format.dart';
import '../theme/app_theme.dart';

/// A four-week activity overview rendered as a stable 7×4 desktop grid.
class ActivityHeatmap extends StatelessWidget {
  const ActivityHeatmap({super.key, required this.days});

  final List<DailyActivity> days;

  static const _columns = 7;
  static const _rows = 4;
  static const _cellCount = _columns * _rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final recentDays = days.length <= _cellCount
        ? days
        : days.sublist(days.length - _cellCount);
    final totalSeconds = recentDays.fold<int>(
      0,
      (sum, day) => sum + day.totalSeconds,
    );
    final totalReviews = recentDays.fold<int>(
      0,
      (sum, day) => sum + day.reviewCount,
    );
    final cells = List<DailyActivity?>.filled(_cellCount, null);
    final offset = _cellCount - recentDays.length;
    for (var index = 0; index < recentDays.length; index++) {
      cells[offset + index] = recentDays[index];
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        // The neighbouring trend card has a fixed chart height. Cap the squares
        // so all four rows remain visible within the shared desktop card height.
        const gap = 8.0;
        final widthBasedSize =
            (constraints.maxWidth - (gap * (_columns - 1))) / _columns;
        final cellSize = widthBasedSize.clamp(20.0, 40.0);
        final gridWidth = (cellSize * _columns) + (gap * (_columns - 1));
        final gridHeight = (cellSize * _rows) + (gap * (_rows - 1));

        return Semantics(
          // The 28 painted cells are hover/mouse affordances; a screen
          // reader gets the same totals as one sentence instead.
          label: 'فعالیت ${faNum(recentDays.length)} روز اخیر: '
              '${faNum(totalReviews)} مرور، مجموع ${faDurationPlain(totalSeconds)}',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _HeatmapHeader(
                days: recentDays.length,
                reviews: totalReviews,
                total: faDurationPlain(totalSeconds),
              ),
              const SizedBox(height: 12),
              Center(
                // 28 cells repaint as one isolated layer instead of with every
                // ancestor rebuild.
                child: RepaintBoundary(
                  child: SizedBox(
                    width: math.min(constraints.maxWidth, gridWidth),
                    height: gridHeight,
                    child: GridView.builder(
                      physics: const NeverScrollableScrollPhysics(),
                      padding: EdgeInsets.zero,
                      itemCount: _cellCount,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: _columns,
                        crossAxisSpacing: gap,
                        mainAxisSpacing: gap,
                        childAspectRatio: 1,
                      ),
                      itemBuilder: (context, index) => _ActivityCell(
                        day: cells[index],
                        color:
                            _cellColor(theme, cells[index]?.reviewCount ?? 0),
                        // Cells fill oldest-first, so the last filled cell is
                        // the most recent day - ringed as "today".
                        isLatest: cells[index] != null &&
                            index == offset + recentDays.length - 1,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              // A less→more key for the intensity scale above: five swatches
              // matching [_cellColor]'s buckets (1, 3, 6, 7+ reviews).
              _IntensityLegend(
                swatches: [
                  _cellColor(theme, 1),
                  _cellColor(theme, 3),
                  _cellColor(theme, 6),
                  _cellColor(theme, 8),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Color _cellColor(ThemeData theme, int count) {
    // Pinned teal (see ChartColors): heatmap intensity keeps its classic
    // scale while the app primary is free to be something else.
    const base = ChartColors.teal;
    if (count == 0) {
      return theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.58);
    }
    if (count == 1) return base.withValues(alpha: 0.28);
    if (count <= 3) return base.withValues(alpha: 0.55);
    if (count <= 6) return base.withValues(alpha: 0.80);
    return base.withValues(alpha: 0.95);
  }
}

class _HeatmapHeader extends StatelessWidget {
  const _HeatmapHeader({
    required this.days,
    required this.reviews,
    required this.total,
  });

  final int days;
  final int reviews;
  final String total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: colors.primaryContainer,
            boxShadow: [
              BoxShadow(
                color: colors.primary.withValues(alpha: 0.14),
                blurRadius: 14,
              ),
            ],
          ),
          child: Icon(
            Icons.calendar_month_rounded,
            color: colors.onPrimaryContainer,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'فعالیت روزانه',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${faNum(days)} روز اخیر · ${faNum(reviews)} مرور',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        // No forced LTR here: this string mixes Persian digits with Persian
        // unit letters, and pinning it left-to-right rendered ۱۸س ۲۶د as
        // "س ۲۶د۱۸".
        Text(
          total,
          style: theme.textTheme.labelLarge?.copyWith(
            color: colors.primary,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}

class _ActivityCell extends StatefulWidget {
  const _ActivityCell({
    required this.day,
    required this.color,
    this.isLatest = false,
  });

  final DailyActivity? day;
  final Color color;

  /// The most recent day in the grid - ringed so the eye lands on "today"
  /// instead of scanning all 28 cells.
  final bool isLatest;

  @override
  State<_ActivityCell> createState() => _ActivityCellState();
}

class _ActivityCellState extends State<_ActivityCell> {
  bool _hovered = false;

  /// The "today" ring. Amber, not the brand primary: it is the same accent
  /// the stat cards use for review urgency, so "today" reads as part of the
  /// review story rather than fighting the teal intensity scale.
  static const _todayRing = Color(0xFFDE8A2E);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final day = widget.day;
    final details = day == null
        ? 'روز بدون داده'
        : '${faDatePlain(day.date)}\n${faNum(day.reviewCount)} مرور · ${faDurationPlain(day.totalSeconds)}';
    final hot = day != null && day.reviewCount >= 4;

    return Tooltip(
      message: details,
      waitDuration: const Duration(milliseconds: 250),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedScale(
          scale: _hovered ? 1.07 : 1,
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            decoration: BoxDecoration(
              color: widget.color,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: widget.isLatest
                    ? _todayRing
                    : hot
                        // A teal border vanishes on the dense hot fill, so
                        // hot cells take a surface edge that reads on both
                        // light and dark cards.
                        ? theme.colorScheme.surface.withValues(alpha: 0.55)
                        : day != null && day.reviewCount > 0
                            ? ChartColors.teal.withValues(alpha: 0.30)
                            : theme.colorScheme.outlineVariant.withValues(
                                alpha: 0.30,
                              ),
                width: widget.isLatest ? 2 : 1,
              ),
              boxShadow: hot
                  ? [
                      BoxShadow(
                        color: ChartColors.teal.withValues(
                          alpha: 0.16,
                        ),
                        blurRadius: _hovered ? 12 : 8,
                        spreadRadius: _hovered ? 1 : 0,
                      ),
                    ]
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// The less→more key for the intensity scale: swatches sampled from the
/// same buckets the cells use, so the legend can never drift from the grid.
class _IntensityLegend extends StatelessWidget {
  const _IntensityLegend({required this.swatches});

  final List<Color> swatches;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('کم', style: theme.textTheme.labelSmall),
        const SizedBox(width: 6),
        for (var i = 0; i < swatches.length; i++) ...[
          if (i > 0) const SizedBox(width: 3),
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: swatches[i],
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                color: theme.colorScheme.outlineVariant.withValues(
                  alpha: 0.5,
                ),
              ),
            ),
          ),
        ],
        const SizedBox(width: 6),
        Text('زیاد', style: theme.textTheme.labelSmall),
      ],
    );
  }
}
