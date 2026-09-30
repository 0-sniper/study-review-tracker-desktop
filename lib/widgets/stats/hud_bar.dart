import 'package:flutter/material.dart';

import '../../core/formatting/fa_format.dart';
import '../../models/range_stats.dart';
import '../../models/statistics.dart';

/// The sticky summary strip.
///
/// Before this, "today" lived in three places at once - the hero, the pulse
/// strip and an hour-bars page - and all of it scrolled away. The HUD keeps
/// one authoritative reading of the current state pinned to the top, and
/// fades in as the page scrolls so it costs no attention while reading.
class HudBar extends StatelessWidget {
  const HudBar({
    super.key,
    required this.today,
    required this.goalMinutes,
    required this.window,
    required this.longestStreak,
    required this.currentStreak,
    required this.peakHour,
    required this.riskCount,
  });

  final PeriodSummary today;
  final int goalMinutes;

  /// The active window, so the HUD can label what the numbers refer to.
  final StatsRange window;
  final int longestStreak;
  final int currentStreak;
  final int? peakHour;
  final int riskCount;

  int get _studiedSeconds => today.totalSeconds;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final target = goalMinutes * 60;
    final studied = _studiedSeconds;
    final progress = target <= 0 ? 0.0 : (studied / target).clamp(0.0, 1.0);
    final complete = target > 0 && studied >= target;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        decoration: BoxDecoration(
          color: colors.surface.withValues(alpha: 0.86),
          border: Border(
            bottom: BorderSide(
              color: colors.outlineVariant.withValues(alpha: 0.6),
            ),
          ),
        ),
        child: Row(
          children: [
            _GoalRing(
              progress: progress,
              percentage: (progress * 100).round(),
              complete: complete,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    complete
                        ? 'هدف امروز کامل شد'
                        : '${faNum(studied ~/ 60)} از ${faNum(goalMinutes)} دقیقه',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      fontSize: 17,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'امروز $kMiddleDot ${faNum(today.reviewCount)} مرور',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            _HudFact(
              icon: Icons.local_fire_department_outlined,
              iconColor: const Color(0xFF7C65C7),
              value: '${faNum(longestStreak)} روز',
              label: 'رکورد ۹۰ روز اخیر',
              hint: currentStreak < longestStreak
                  ? 'اکنون: ${faNum(currentStreak)} روز'
                  : null,
            ),
            _HudFact(
              icon: Icons.schedule_outlined,
              iconColor: const Color(0xFF4C7D3B),
              value: peakHour == null ? '—' : faTimeRangePeak(peakHour!),
              label: 'بهترین ساعت',
            ),
            _HudFact(
              icon: riskCount > 0
                  ? Icons.warning_amber_rounded
                  : Icons.check_circle_outline_rounded,
              iconColor: riskCount > 0 ? colors.error : const Color(0xFF4C7D3B),
              value: riskCount > 0 ? '${faNum(riskCount)} درس' : 'همه امن',
              label: 'اکنون',
            ),
          ],
        ),
      ),
    );
  }
}

/// «۰۴:۰۰» for a peak hour, LTR-pinned so the colon does not migrate.
String faTimeRangePeak(int hour) =>
    ltr('${toPersianDigits(hour.toString().padLeft(2, '0'))}:۰۰');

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
    return SizedBox(
      width: 46,
      height: 46,
      child: Stack(
        alignment: Alignment.center,
        children: [
          RepaintBoundary(
            child: CustomPaint(
              size: const Size(46, 46),
              painter: _HudRingPainter(progress: progress, complete: complete),
            ),
          ),
          Text(
            complete ? '✓' : '${faNum(percentage)}٪',
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: theme.colorScheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}

class _HudRingPainter extends CustomPainter {
  _HudRingPainter({required this.progress, required this.complete});

  final double progress;
  final bool complete;

  static const _mint = Color(0xFF0F766E);

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    const radius = 20.0;
    final rect = Rect.fromCircle(center: center, radius: radius);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = _mint.withValues(alpha: 0.16)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5,
    );
    if (progress <= 0) return;
    canvas.drawArc(
      rect,
      -1.5708,
      3.14159 * 2 * progress.clamp(0.0, 1.0),
      false,
      Paint()
        ..color = _mint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _HudRingPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.complete != complete;
}

/// One HUD reading. Flexible rather than a fixed width: the facts carry
/// Persian text of different lengths ("همه امن" beside "۰۴:۰۰"), and a fixed
/// box either wastes space or clips the longer one.
class _HudFact extends StatelessWidget {
  const _HudFact({
    required this.icon,
    required this.iconColor,
    required this.value,
    required this.label,
    this.hint,
  });

  final IconData icon;
  final Color iconColor;
  final String value;
  final String label;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Flexible(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 13, color: iconColor),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    value,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 1),
            Text(
              hint ?? label,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 10,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
