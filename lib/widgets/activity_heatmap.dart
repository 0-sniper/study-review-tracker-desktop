import 'package:flutter/material.dart';

import '../core/formatting/fa_format.dart';
import '../core/formatting/jalali.dart';
import '../models/statistics.dart';
import '../theme/app_theme.dart';
import '../utils/time_utils.dart';
import 'stats/stats_type.dart';

/// Four weeks of study time laid out as a calendar: seven columns, one per
/// weekday, four rows, one per week.
///
/// The previous version filled the 7×4 grid sequentially, which meant the
/// columns mixed weekdays and a reader could not answer "which days of the
/// week do I actually study?". Here a column is always the same weekday
/// (Saturday on the right, matching the RTL reading order) and a row is
/// always a week, newest at the bottom.
///
/// Colour is minutes, not review count: every other chart on the page speaks
/// in minutes, and one screen mixing two units cannot be read.
class ActivityHeatmap extends StatelessWidget {
  const ActivityHeatmap({
    super.key,
    required this.days,
    this.weeks = 4,
    this.onDayTap,
  });

  /// Oldest-first, ending on the most recent day.
  final List<DailyActivity> days;

  /// How many week rows to show.
  final int weeks;

  final ValueChanged<DateTime>? onDayTap;

  static const _weekdayLabels = ['ش', 'ی', 'د', 'س', 'چ', 'پ', 'ج'];

  /// Largest a cell may get. Past this the calendar reads as tiles rather
  /// than as a month, and a wide card would waste the extra width.
  static const double _maxCell = 52;

  /// Vertical gap between week rows, including the cell's own margin.
  static const double _rowGap = 6;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final newest = days.isEmpty ? null : days.last.date;
    final rows = _buildRows();
    // The label claims the last weeks*7 days, so these totals fold over the
    // same visible rows the cells draw - not the whole feed, whose wider
    // dashboard range (90 days) would announce numbers no cell can show.
    //
    // Scaled to the busiest day in the *visible* window, not the whole feed:
    // a heavy day two months ago would otherwise pin every recent cell to the
    // lowest step and a whole active month would render as one flat tint.
    // Two cells with equal minutes still share one scale, so equal days
    // always read as equal intensities.
    var totalSeconds = 0;
    var totalReviews = 0;
    var busiest = 0.0;
    for (final row in rows) {
      for (final day in row) {
        if (day == null) continue;
        totalSeconds += day.totalSeconds;
        totalReviews += day.reviewCount;
        if (day.totalSeconds > busiest) {
          busiest = day.totalSeconds.toDouble();
        }
      }
    }

    return Semantics(
      // The painted grid is a hover affordance; a screen reader gets the
      // same story as one sentence instead. The window is always weeks*7
      // days (4×7=28), independent of the dashboard range.
      label: 'فعالیت ${faNum(weeks * 7)} روز اخیر: '
          '${faNum(totalReviews)} مرور، مجموع ${faDurationPlain(totalSeconds)}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('فعالیت روزانه', style: StatsType.chartTitle(context)),
          const SizedBox(height: 2),
          Text(
            '${faNum(weeks)} هفتهٔ اخیر، مستقل از بازه',
            style: StatsType.micro(context),
          ),
          const SizedBox(height: 14),
          const SizedBox(height: 6),
          // The weekday header and the grid share one LayoutBuilder so each
          // letter lands exactly over its own column. They used to be laid
          // out independently - the header across the whole card, the grid
          // centred and capped per cell - so on a wide card every letter was
          // off by the width of the leftover margin and only the middle one
          // lined up. Cells grow with the card up to 52px: on a narrow card
          // they shrink instead of overflowing, on a wide one the grid fills
          // the card instead of floating in its middle.
          LayoutBuilder(
            builder: (context, constraints) {
              final cell = ((constraints.maxWidth - 36) / 7).clamp(
                8.0,
                _maxCell,
              );
              final gridWidth = cell * 7 + 36;
              return Center(
                child: SizedBox(
                  width: gridWidth,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Semantics(
                        container: true,
                        header: true,
                        label: 'شنبه تا جمعه',
                        child: Row(
                          children: [
                            for (var i = 0; i < 7; i++)
                              Expanded(
                                child: Center(
                                  child: Semantics(
                                    excludeSemantics: true,
                                    child: Text(
                                      _weekdayLabels[i],
                                      style: StatsType.micro(context).copyWith(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (var w = 0; w < rows.length; w++)
                        _WeekRow(
                          cells: rows[w],
                          busiest: busiest,
                          newest: newest,
                          // Tag the row only where the calendar actually turns
                          // a month.
                          showMonthTag: _opensNewMonth(rows[w]),
                          onDayTap: onDayTap,
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
          // The window's own totals, under the grid they describe: how many
          // of the visible days were active, and what an active day means in
          // minutes. The grid shows shape; this line shows scale.
          Builder(
            builder: (context) {
              var active = 0;
              var seconds = 0;
              for (final row in rows) {
                for (final day in row) {
                  if (day != null && day.totalSeconds > 0) {
                    active++;
                    seconds += day.totalSeconds;
                  }
                }
              }
              if (active <= 0) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  '${faNum(active)} از ${faNum(weeks * 7)} روز فعال، '
                  'میانگین روز فعال ${faMinutes((seconds / active).round())}',
                  style: StatsType.micro(context),
                  textAlign: TextAlign.center,
                ),
              );
            },
          ),
          if (days.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Text(
                  'هنوز داده‌ای برای نمایش نیست',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Week rows oldest-first, each holding one day per weekday.
  List<List<DailyActivity?>> _buildRows() {
    if (days.isEmpty) return List.generate(weeks, (_) => List.filled(7, null));
    final byDay = <DateTime, DailyActivity>{
      for (final day in days) day.date: day,
    };
    final lastWeekStart = startOfIranianWeek(days.last.date);
    final rows = <List<DailyActivity?>>[];
    for (var w = weeks - 1; w >= 0; w--) {
      final row = List<DailyActivity?>.filled(7, null);
      for (var d = 0; d < 7; d++) {
        row[d] = byDay[addLocalDays(lastWeekStart, (w * -7) + d)];
      }
      rows.add(row);
    }
    return rows;
  }

  bool _opensNewMonth(List<DailyActivity?> week) {
    final filled = week.whereType<DailyActivity>().toList();
    if (filled.length < 2) return false;
    // Jalali boundary, not Gregorian: the app calendar is Jalali and a
    // Gregorian tag ("سپتامبر") on a Jalali grid mislabels the month.
    Jalali key(DateTime date) => Jalali.fromDateTime(date);
    final first = key(filled.first.date);
    final last = key(filled.last.date);
    return first.year != last.year || first.month != last.month;
  }
}

class _WeekRow extends StatelessWidget {
  const _WeekRow({
    required this.cells,
    required this.busiest,
    required this.newest,
    this.showMonthTag = false,
    this.onDayTap,
  });

  final List<DailyActivity?> cells;
  final double busiest;

  /// The most recent day in the window - the one the "today" ring belongs
  /// to. Passed in rather than read from the clock so a window that ended
  /// days ago can never ring the wrong cell.
  final DateTime? newest;
  final bool showMonthTag;
  final ValueChanged<DateTime>? onDayTap;

  @override
  Widget build(BuildContext context) {
    // The month the row turns into, read off its last filled day. The tag
    // sits at the row's reading start but names the month being entered -
    // labelling it with the first cell's (old) month would stamp every
    // boundary row with the month it is leaving.
    String? monthTag;
    if (showMonthTag) {
      for (var i = cells.length - 1; i >= 0; i--) {
        final day = cells[i];
        if (day != null) {
          monthTag = Jalali.fromDateTime(day.date).monthName;
          break;
        }
      }
    }
    // No headroom above the row for the month tag: the tag is a pill
    // straddling the row boundary (half over the gap, half over the cell),
    // so every inter-row gap stays exactly _rowGap. Reserving 14px above the
    // tagged row widened that one gap to ~20px against ~6px elsewhere.
    return Padding(
      padding: const EdgeInsets.only(bottom: ActivityHeatmap._rowGap),
      child: Row(
        children: [
          for (var i = 0; i < cells.length; i++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: _DayCell(
                  day: cells[i],
                  busiest: busiest,
                  isNewest: cells[i] != null && cells[i]!.date == newest,
                  monthTag: i == 0 ? monthTag : null,
                  onTap: onDayTap,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DayCell extends StatefulWidget {
  const _DayCell({
    required this.day,
    required this.busiest,
    this.isNewest = false,
    this.monthTag,
    this.onTap,
  });

  final DailyActivity? day;
  final double busiest;
  final bool isNewest;

  /// Jalali month label floated above the row's first cell. Null for rows
  /// that stay inside one month.
  final String? monthTag;
  final ValueChanged<DateTime>? onTap;

  @override
  State<_DayCell> createState() => _DayCellState();
}

class _DayCellState extends State<_DayCell> {
  bool _hovered = false;

  /// Five steps over the busiest day in the window, so a typical week
  /// spreads across the scale instead of collapsing onto its darkest step.
  ///
  /// The cut points sit low. With the old 0.18 / 0.42 / 0.68 an ordinary week
  /// piled most of its days onto steps 1 and 2 - the two palest ones - which
  /// is what made the whole grid look like a flat wash.
  static const _thresholds = [0.0, 0.10, 0.30, 0.58];

  /// This day's time as a fraction of the busiest day in the window, 0..1.
  ///
  /// [busiest] is in **seconds** and [DailyActivity.totalSeconds] is too, so
  /// both sides of the division stay in seconds. This used to convert the day
  /// to minutes and then divide by a seconds-valued busiest, which made every
  /// share 1/60th of its true size - every cell pinned to the lowest step and
  /// a whole study week rendered as an empty grid.
  double get _share {
    if (widget.busiest <= 0) return 0;
    return (widget.day?.totalSeconds ?? 0) / widget.busiest;
  }

  /// Which of the five steps this day sits on. 0 is "no study", so a day with
  /// any minutes always gets at least step 1 and can never be mistaken for an
  /// untouched one.
  int get _step {
    if ((widget.day?.totalSeconds ?? 0) <= 0) return 0;
    final share = _share;
    var step = 1;
    for (var i = 1; i < _thresholds.length; i++) {
      if (share > _thresholds[i]) step = i;
    }
    return step;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final day = widget.day;
    final step = _step;
    final hot = step >= 3;
    final empty = day == null;

    final details = empty
        ? 'روز بدون داده'
        : '${faDatePlain(day.date)}\n${faNum(day.reviewCount)} مرور '
            '$kMiddleDot ${faDurationPlain(day.totalSeconds)}';

    // Minutes inside the cell, so a light day is still legible as a number
    // rather than only as a tint.
    final showMinutes = day != null && step >= 3 && widget.busiest > 0;

    final cell = AspectRatio(
      aspectRatio: 1,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            decoration: BoxDecoration(
              // Five literal steps, not one hue at five opacities: an alpha
              // ramp over teal bottoms out into the card on a light theme and
              // every studied cell ends up the same tint. Step 0 (untouched)
              // is a hair off the card so the grid is legible as a grid.
              color: step == 0
                  ? ChartColors.heatmapRamp[0]
                  : ChartColors.heatmapRamp[step],
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                // The today ring wins over every fill; the darkest step takes
                // a surface edge so it reads on both themes.
                color: widget.isNewest
                    ? ChartColors.amber
                    : step == 0
                        ? colors.outlineVariant
                        : hot
                            ? colors.surface.withValues(alpha: 0.5)
                            : Colors.transparent,
                width: widget.isNewest ? 2 : 1,
              ),
              boxShadow: hot
                  ? [
                      BoxShadow(
                        color: ChartColors.teal.withValues(alpha: 0.14),
                        blurRadius: _hovered ? 12 : 7,
                      ),
                    ]
                  : null,
            ),
          ),
          if (showMinutes)
            Positioned.fill(
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      faNum((day.totalSeconds / 60).round()),
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: colors.onPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (widget.monthTag != null)
            // The month pill straddles the row boundary: 6px over the gap,
            // 6px over the cell, on a solid surface so it reads over either.
            // It takes no layout space of its own, which is what keeps every
            // row gap uniform. Deliberate exception to the 11px axis floor:
            // at 11px the pill would need 16px of height and eat into both
            // rows; a 9px tag inside a 12px pill is the smallest honest mark.
            Positioned(
              top: -6,
              right: 2,
              child: Container(
                height: 12,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: colors.outlineVariant),
                ),
                child: Center(
                  child: Text(
                    widget.monthTag!,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    final interactive = widget.onTap == null || day == null
        ? cell
        : InkWell(
            borderRadius: BorderRadius.circular(9),
            onTap: () => widget.onTap!(day.date),
            child: cell,
          );

    return Tooltip(
      message: details,
      waitDuration: const Duration(milliseconds: 250),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: interactive,
      ),
    );
  }
}
