import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/formatting/fa_format.dart';
import '../core/painting/dashed_path.dart';
import '../models/session_digest.dart';
import '../theme/app_theme.dart';
import '../utils/time_utils.dart';
import 'common/chart_chip.dart';
import 'stats/stats_type.dart';

/// Pure hourly bucketing over [SessionDigest]s, whose [startedAt] is
/// already local time. A session crossing an hour boundary is split across
/// the hours it covers, so a 10:30-12:00 session fills 10, 11, and 12
/// proportionally instead of dumping everything on its start hour.
class HourlyBuckets {
  const HourlyBuckets._();

  /// Minutes per hour (index 0..23) for the local day containing [day].
  static List<double> forDay(List<SessionDigest> digests, DateTime day) {
    final start = localMidnight(day);
    final end = addLocalDays(start, 1);
    final hours = List<double>.filled(24, 0);
    for (final digest in digests) {
      if (digest.startedAt.isBefore(start) || !digest.startedAt.isBefore(end)) {
        continue;
      }
      _spread(hours, digest.startedAt, digest.durationSeconds);
    }
    return hours;
  }

  /// Local midnights (oldest first) that hold at least one session.
  static List<DateTime> activeDays(List<SessionDigest> digests) {
    final days = <DateTime>{};
    for (final digest in digests) {
      days.add(localMidnight(digest.startedAt));
    }
    final ordered = days.toList()..sort();
    return ordered;
  }

  /// Per-hour mean minutes across [activeDays]: a day with no session in
  /// hour h contributes 0 for that hour, and days with no sessions at all
  /// never dilute the average.
  static List<double> averageOver(List<SessionDigest> digests) {
    final days = activeDays(digests);
    if (days.isEmpty) return List<double>.filled(24, 0);
    final mean = List<double>.filled(24, 0);
    for (final day in days) {
      final hours = forDay(digests, day);
      for (var h = 0; h < 24; h++) {
        mean[h] += hours[h];
      }
    }
    for (var h = 0; h < 24; h++) {
      mean[h] /= days.length;
    }
    return mean;
  }

  static void _spread(
    List<double> hours,
    DateTime startedAt,
    int durationSeconds,
  ) {
    if (durationSeconds <= 0) return;
    var cursor = startedAt;
    var remaining = durationSeconds;
    while (remaining > 0) {
      final hourEnd = DateTime(
        cursor.year,
        cursor.month,
        cursor.day,
        cursor.hour + 1,
      );
      final chunk = cursor.add(Duration(seconds: remaining)).isBefore(hourEnd)
          ? remaining
          : hourEnd.difference(cursor).inSeconds;
      hours[cursor.hour] += chunk / 60.0;
      remaining -= chunk;
      cursor = hourEnd;
    }
  }
}

/// Study minutes per hour of day, à la the evilcharts monospace block: a
/// Σ/peak header over dashed rules, then 24 bars. Three pages - today,
/// yesterday, and the active-day average - switch with a horizontal drag on
/// the chart itself (a [PageView]); chips above jump for touch/keyboard.
/// Today is the default page.
class HourlyBarsChart extends StatefulWidget {
  const HourlyBarsChart({
    super.key,
    this.digests = const [],
    this.hoursForPage,
    this.now,
  });

  final List<SessionDigest> digests;

  /// Pre-bucketed minutes per page (today / yesterday / average), supplied by
  /// the range-scoped [RangeStats] so the dashboard has one source of truth
  /// for "how long today" and this chart cannot disagree with the HUD.
  final List<List<double>>? hoursForPage;

  /// Reference "today", injectable for tests.
  final DateTime? now;

  @override
  State<HourlyBarsChart> createState() => _HourlyBarsChartState();
}

class _HourlyBarsChartState extends State<HourlyBarsChart>
    with AutomaticKeepAliveClientMixin {
  late final PageController _pages;
  int _page = 0;
  int? _hotHour;

  static const _labels = ['امروز', 'دیروز', 'میانگین'];

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _pages = PageController();
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  DateTime get _reference => widget.now ?? DateTime.now();

  List<double> _hoursFor(int page) {
    final supplied = widget.hoursForPage;
    if (supplied != null && page < supplied.length) return supplied[page];
    final today = localMidnight(_reference);
    return switch (page) {
      0 => HourlyBuckets.forDay(widget.digests, today),
      1 => HourlyBuckets.forDay(widget.digests, addLocalDays(today, -1)),
      _ => HourlyBuckets.averageOver(widget.digests),
    };
  }

  void _go(int page) {
    _pages.animateToPage(
      page,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hours = _hoursFor(_page);
    final total = hours.fold<double>(0, (sum, value) => sum + value);
    var peak = 0;
    for (var h = 1; h < 24; h++) {
      if (hours[h] > hours[peak]) peak = h;
    }
    final summary = total <= 0
        ? 'ساعات مطالعه ${_labels[_page]}: هنوز داده‌ای ثبت نشده است'
        : 'ساعات مطالعه ${_labels[_page]}: مجموع ${faNum(total.round())} دقیقه، '
              'اوج ساعت ${faNum(peak)}';

    return Semantics(
      label: summary,
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('ساعات مطالعه در روز', style: StatsType.chartTitle(context)),
            const SizedBox(height: 2),
            Text(
              'هر میله یک ساعت از شبانه‌روز $kMiddleDot خط چین، میانگین',
              style: StatsType.micro(context),
            ),
            const SizedBox(height: 12),
            // Page chips: the touch/keyboard path (a drag alone would
            // strand pointer-less users on one page).
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < _labels.length; i++)
                  ChartChip(
                    label: _labels[i],
                    selected: _page == i,
                    onTap: () => _go(i),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            // Header: the day's total beside its busiest hour, with real
            // icons. No decorative rule between them and the plot - the plot
            // draws its own baseline, and an unlabelled dash above the bars
            // read as a fourth, unexplained reference line.
            // Both stats share the header with Expanded instead of taking
            // their intrinsic width: at 200% text the two numbers alone are
            // wider than the whole chart, and an intrinsic row overflowed
            // instead of letting them wrap onto a second line.
            Row(
              children: [
                Expanded(
                  child: _HeadStat(
                    icon: Icons.summarize_outlined,
                    caption: 'مجموع',
                    value: '${faNum(total.round())} دقیقه',
                  ),
                ),
                Container(
                  height: 38,
                  margin: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    border: Border(
                      right: BorderSide(color: colors.outlineVariant, width: 1),
                    ),
                  ),
                ),
                Expanded(
                  child: _HeadStat(
                    icon: Icons.trending_up_rounded,
                    caption: 'اوج',
                    value: total <= 0 ? '—' : 'ساعت ${faNum(peak)}',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              // 260, not 210: a 24-hour plot squeezed into 210 left the bars
              // so short next to the 4-week heatmap beside it that the pair
              // read as one dense card and one empty one.
              height: 260,
              // LTR so hour 0 sits left and 23 right, matching the trend
              // chart's coordinate habit on this page.
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: PageView.builder(
                  controller: _pages,
                  itemCount: _labels.length,
                  onPageChanged: (page) => setState(() {
                    _page = page;
                    _hotHour = null;
                  }),
                  itemBuilder: (context, page) {
                    final values = _hoursFor(page);
                    var pagePeak = 0;
                    for (var h = 1; h < 24; h++) {
                      if (values[h] > values[pagePeak]) pagePeak = h;
                    }
                    final maxValue = values.reduce((a, b) => a > b ? a : b);
                    if (maxValue <= 0) {
                      return const Center(
                        child: Text('در این بازه جلسه‌ای ثبت نشده است'),
                      );
                    }
                    // Three rounded gridlines: without a scale the tallest
                    // bar is just "the tallest one", and "peak hour 17"
                    // means nothing to compare it against.
                    final gridTop = _niceCeiling(maxValue);
                    final mean = values.fold<double>(0, (a, b) => a + b) / 24;
                    return Column(
                      children: [
                        Expanded(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              // Y axis, on the inline-start edge.
                              SizedBox(
                                key: const ValueKey('hourlyYAxis'),
                                width: 30,
                                child: Stack(
                                  children: [
                                    // `1 - step * 2`: step 0 (zero) lands on
                                    // the baseline (Alignment(0, 1)) and step
                                    // 1 (the ceiling) at the top
                                    // (Alignment(0, -1)), so the axis grows
                                    // upward like the bars.
                                    for (final step in const [0.0, 0.5, 1.0])
                                      Align(
                                        alignment: Alignment(0, 1 - step * 2),
                                        child: Text(
                                          faNum((gridTop * step).round()),
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                fontSize: 11,
                                                color: colors.onSurfaceVariant,
                                              ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              Expanded(
                                child: Stack(
                                  // The bar row is the only non-positioned
                                  // child that does not fill the stack, so
                                  // without this it was pinned to the top and
                                  // the whole group floated: the row is only
                                  // `peak / ceiling` tall, so on a day whose
                                  // peak is not already a round number every
                                  // bar stopped short of the baseline and the
                                  // tallest one poked past the ceiling. The
                                  // gridlines and the mean line are `Align`
                                  // children that fill the stack, so they are
                                  // unaffected.
                                  alignment: Alignment.bottomCenter,
                                  children: [
                                    // Gridlines behind the bars, matching the
                                    // axis: baseline at the bottom, ceiling
                                    // at the top.
                                    for (final step in const [0.0, 0.5, 1.0])
                                      Align(
                                        alignment: Alignment(0, 1 - step * 2),
                                        child: Container(
                                          height: 1,
                                          color: colors.outlineVariant
                                              .withValues(alpha: 0.7),
                                        ),
                                      ),
                                    // The mean-hour reference: the line
                                    // that turns "peak" into a comparison.
                                    // `1 - 2 * share` maps 0..1 of the scale
                                    // onto the baseline..top range, so the line
                                    // sits at the height its own number says.
                                    if (mean > 0 && mean < gridTop)
                                      Align(
                                        alignment: Alignment(
                                          0,
                                          1 -
                                              2 *
                                                  (mean / gridTop).clamp(
                                                    0.0,
                                                    1.0,
                                                  ),
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              // Dashed 4/3, like every other
                                              // reference line on the page:
                                              // the subtitle promises
                                              // «خط چین، میانگین».
                                              child: CustomPaint(
                                                size: const Size(
                                                  double.infinity,
                                                  1,
                                                ),
                                                painter: _DashedLine(
                                                  color: ChartColors.tealBright
                                                      .withValues(alpha: 0.9),
                                                ),
                                              ),
                                            ),
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                left: 4,
                                              ),
                                              child: Text(
                                                'میانگین ${faNum(mean.round())}',
                                                style: theme
                                                    .textTheme
                                                    .labelSmall
                                                    ?.copyWith(
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: ChartColors
                                                          .tealBright,
                                                    ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: [
                                        for (var h = 0; h < 24; h++)
                                          Expanded(
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 2,
                                                  ),
                                              child: _HourScope(
                                                hour: h,
                                                child: _HourBar(
                                                  value: values[h],
                                                  fraction: values[h] / gridTop,
                                                  isPeak: h == pagePeak,
                                                  hot: _hotHour == h,
                                                  onEnter: () => setState(
                                                    () => _hotHour = h,
                                                  ),
                                                  onExit: () => setState(
                                                    () => _hotHour = null,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        // Grounding line: without it the bars float,
                        // especially on sparse days with two tall bars.
                        Container(height: 1, color: colors.outlineVariant),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            const SizedBox(width: 30),
                            for (var h = 0; h < 24; h++)
                              Expanded(
                                child: Center(
                                  child: Text(
                                    h % 3 == 0 ? faNum(h) : '',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: h == pagePeak
                                          ? const Color(0xFFDE8A2E)
                                          : colors.onSurfaceVariant,
                                      fontWeight: h == pagePeak
                                          ? FontWeight.w800
                                          : null,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Rounds a bar maximum up to a friendly 1 / 2 / 2.5 / 5 × 10^n so the axis
/// labels read «۱۰۰ دقیقه» rather than «۹۳ دقیقه».
double _niceCeiling(double value) {
  if (value <= 0) return 10;
  final mag = math.pow(10, (math.log(value) / math.ln10).floor()).toDouble();
  for (final step in const [1.0, 2.0, 2.5, 5.0, 10.0]) {
    final candidate = step * mag;
    if (candidate >= value) return candidate;
  }
  return 10 * mag;
}

class _HeadStat extends StatelessWidget {
  const _HeadStat({
    required this.icon,
    required this.caption,
    required this.value,
  });

  final IconData icon;
  final String caption;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 5),
            Text(
              caption,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}

class _HourBar extends StatelessWidget {
  const _HourBar({
    required this.value,
    required this.fraction,
    required this.isPeak,
    required this.hot,
    required this.onEnter,
    required this.onExit,
  });

  final double value;
  final double fraction;
  final bool isPeak;
  final bool hot;
  final VoidCallback onEnter;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    const base = ChartColors.teal;
    final color = isPeak || hot
        ? base
        : base.withValues(alpha: 0.25 + fraction.clamp(0.0, 1.0) * 0.6);
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = (constraints.maxHeight * fraction.clamp(0.0, 1.0)).clamp(
          value > 0 ? 4.0 : 0.0,
          constraints.maxHeight,
        );
        // The hover lift stays inside the plot: an unclamped +6 overflows
        // the row the moment the tallest bar is hovered.
        final lifted = hot
            ? (height + 6).clamp(0.0, constraints.maxHeight)
            : height;
        return Tooltip(
          message:
              'ساعت ${faNum(_hourOf(context))} تا ${faNum((_hourOf(context) + 1) % 24)}'
              ' $kMiddleDot ${faNum(value.round())} دقیقه',
          waitDuration: const Duration(milliseconds: 250),
          child: MouseRegion(
            onEnter: (_) => onEnter(),
            onExit: (_) => onExit(),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              height: lifted,
              // One flat teal column, squared at the top like the week and
              // month bars - the whole plot prints in the same voice.
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(1),
              ),
            ),
          ),
        );
      },
    );
  }

  /// The bar's own hour, provided by the [_HourScope] the row wraps each
  /// bar in - used for the tooltip label.
  int _hourOf(BuildContext context) => _HourScope.of(context);
}

/// Inherited hour index for [_HourBar] tooltips, set per bar by the row.
class _HourScope extends InheritedWidget {
  const _HourScope({required this.hour, required super.child});

  final int hour;

  static int of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_HourScope>()?.hour ?? 0;

  @override
  bool updateShouldNotify(_HourScope oldWidget) => oldWidget.hour != hour;
}

/// The mean line: dashed 4/3 in the shared rhythm, so the «خط چین» in the
/// subtitle is true.
class _DashedLine extends CustomPainter {
  const _DashedLine({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      dashPath(
        Path()
          ..moveTo(0, 0.5)
          ..lineTo(size.width, 0.5),
        4,
        3,
      ),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant _DashedLine oldDelegate) =>
      oldDelegate.color != color;
}
