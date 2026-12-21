import 'package:flutter/material.dart';

import '../../../core/formatting/fa_format.dart';
import '../../../core/formatting/jalali.dart';
import '../services/insight_generator.dart';
import '../../../shared/theme/app_theme.dart';
import './stats_type.dart';

/// The weekly report's home on the statistics page: a collapsible card, one
/// row per line, each row iconed by its role. The card starts open - the
/// report is the page's shortest chapter - and the open/closed state is
/// deliberately not persisted: a week that changed reopens the question,
/// which is exactly what a weekly report wants.
///
/// The caller hands in a ready [WeeklyReport] and does not render this widget
/// when it is empty, so the empty state never appears here.
class WeeklyReportCard extends StatefulWidget {
  const WeeklyReportCard({super.key, required this.report});

  final WeeklyReport report;

  @override
  State<WeeklyReportCard> createState() => _WeeklyReportCardState();
}

class _WeeklyReportCardState extends State<WeeklyReportCard> {
  bool _expanded = true;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The header is the single control: a real button (Semantics, so the
        // accessibility tree keeps its one label per control, the same rule
        // the rest of the page obeys).
        Semantics(
          label: _expanded ? 'جمع کردن گزارش هفته' : 'باز کردن گزارش هفته',
          button: true,
          onTap: () => setState(() => _expanded = !_expanded),
          // InkWell, not GestureDetector: the header is a button, so it must
          // take keyboard focus and paint the theme's focus indicator.
          child: InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: ChartColors.interactive.withValues(alpha: 0.20),
                    ),
                    child: const Icon(
                      Icons.summarize_outlined,
                      size: 15,
                      color: ChartColors.interactive,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'گزارش هفته',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  AnimatedRotation(
                    turns: _expanded ? 0 : 0.5,
                    duration: const Duration(milliseconds: 140),
                    child: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 20,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_expanded) ...[
          const SizedBox(height: 8),
          for (var i = 0; i < widget.report.lines.length; i++) ...[
            if (i > 0) ...[
              const SizedBox(height: 8),
              Divider(
                height: 1,
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
              ),
              const SizedBox(height: 8),
            ],
            _ReportRow(line: widget.report.lines[i]),
          ],
        ],
        const SizedBox(height: 10),
        // The week the report is about, on the report itself - the reader
        // never has to remember which Saturday the window opened on, and
        // the range stays visible even collapsed, so the header is the only
        // thing the section needs to keep its answer.
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Text(
            _weekRangeLabel(widget.report.weekStart),
            style: StatsType.micro(context),
          ),
        ),
      ],
    );
  }

  /// «هفتهٔ شنبه ۲۵ مهر – جمعه ۳۱ مهر»: enough to date the window once, in
  /// the Jalali calendar the page already prints everywhere. One rtl run for
  /// the whole label, so no control character ever splits a word from
  /// itself.
  static String _weekRangeLabel(DateTime weekStart) {
    final start = Jalali.fromDateTime(weekStart);
    final end = Jalali.fromDateTime(
      weekStart.add(const Duration(days: 6)),
    );
    return rtl(
      'هفتهٔ ${Jalali.weekDayNames.first} ${faNum(start.day)} '
      '${start.monthName} تا ${Jalali.weekDayNames.last} '
      '${faNum(end.day)} ${end.monthName}',
    );
  }
}

class _ReportRow extends StatelessWidget {
  const _ReportRow({required this.line});

  final WeeklyReportLine line;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final icon = switch (line.kind) {
      WeeklyReportLineKind.focus => Icons.timelapse_outlined,
      WeeklyReportLineKind.risk => Icons.flag_outlined,
      WeeklyReportLineKind.action => Icons.task_alt_outlined,
    };
    final color = switch (line.kind) {
      WeeklyReportLineKind.focus => ChartColors.teal,
      WeeklyReportLineKind.risk => ChartColors.amber,
      WeeklyReportLineKind.action => ChartColors.positive,
    };

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 15, color: color),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: line.title,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
                const TextSpan(text: '، '),
                TextSpan(
                  text: line.text,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
