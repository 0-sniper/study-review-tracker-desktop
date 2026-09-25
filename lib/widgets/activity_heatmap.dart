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

        return Column(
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
                      color: _cellColor(theme, cells[index]?.reviewCount ?? 0),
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
            const _IntensityLegend(),
          ],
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
    if (count == 1) return base.withValues(alpha: 0.30);
    if (count <= 3) return base.withValues(alpha: 0.60);
    return base.withValues(alpha: 0.92);
  }
}

/// "Less → more" intensity key, GitHub-style but in the app's own palette.
class _IntensityLegend extends StatelessWidget {
  const _IntensityLegend();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const base = ChartColors.teal;
    final swatches = [
      theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.58),
      base.withValues(alpha: 0.30),
      base.withValues(alpha: 0.60),
      base.withValues(alpha: 0.92),
    ];
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Text(
          'کمتر',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 6),
        for (var i = 0; i < swatches.length; i++) ...[
          if (i > 0) const SizedBox(width: 3),
          Container(
            width: 11,
            height: 11,
            decoration: BoxDecoration(
              color: swatches[i],
              borderRadius: BorderRadius.circular(3.5),
            ),
          ),
        ],
        const SizedBox(width: 6),
        Text(
          'بیشتر',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final day = widget.day;
    final details = day == null
        ? 'روز بدون داده'
        : '${faDatePlain(day.date)}\n${faNum(day.reviewCount)} مرور · ${faDurationPlain(day.totalSeconds)}';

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
                // The latest-day ring uses the brand primary so "today"
                // stands apart from the teal intensity scale; everything
                // else stays pinned teal.
                color: widget.isLatest
                    ? theme.colorScheme.primary
                    : day != null && day.reviewCount > 0
                        ? ChartColors.teal.withValues(alpha: 0.30)
                        : theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.30,
                          ),
                width: widget.isLatest ? 2 : 1,
              ),
              boxShadow: day != null && day.reviewCount >= 4
                  ? [
                      BoxShadow(
                        color: ChartColors.teal.withValues(
                          alpha: 0.22,
                        ),
                        blurRadius: _hovered ? 14 : 9,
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
