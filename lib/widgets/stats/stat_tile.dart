import 'package:flutter/material.dart';

import '../../core/formatting/fa_format.dart';
import '../../theme/app_theme.dart';
import '../common/stat_sparkline.dart';
import 'lesson_detail_sheet.dart';
import 'stats_type.dart';

/// An icon badge in a tile's tint, at a fixed opacity. Every tile wears the
/// same one so a row of badges reads as a row, not as eight coloured dots.
const double kBadgeTint = 0.13;

/// The four roles a statistics tile may carry.
///
/// The old page derived its accent colour by matching Persian substrings in
/// the label (`if (label.contains('زمان'))`), so renaming a tile silently
/// changed its colour. The role is now passed in with the data.
enum StatRole { total, time, reviews, lesson, rhythm, goal, risk, neutral }

extension StatRoleStyle on StatRole {
  /// One rule: teal is the study-data colour, amber is now/peak/goal, green
  /// and red are status, indigo is interactive chrome. A tile's icon badge
  /// used to take the role's full-strength accent, so the page carried eight
  /// unrelated hues and none of them meant anything; roles that only differ
  /// in *kind* share the neutral so the eye reads them as a group.
  Color get accent => switch (this) {
        StatRole.total => ChartColors.teal,
        StatRole.time => ChartColors.teal,
        StatRole.reviews => ChartColors.teal,
        StatRole.lesson => ChartColors.teal,
        StatRole.rhythm => ChartColors.interactive,
        StatRole.goal => ChartColors.interactive,
        StatRole.risk => ChartColors.negative,
        StatRole.neutral => AppText.mutedLight,
      };

  IconData get icon => switch (this) {
        StatRole.total => Icons.insights_outlined,
        StatRole.time => Icons.schedule_outlined,
        StatRole.reviews => Icons.fact_check_outlined,
        StatRole.lesson => Icons.auto_stories_outlined,
        StatRole.rhythm => Icons.local_fire_department_outlined,
        StatRole.goal => Icons.emoji_events_outlined,
        StatRole.risk => Icons.warning_amber_rounded,
        StatRole.neutral => Icons.equalizer_outlined,
      };
}

/// A compact statistics tile: role-tinted icon, big number, a label, and an
/// optional sparkline of the same series the number summarises.
class StatTile extends StatelessWidget {
  const StatTile({
    super.key,
    required this.role,
    required this.label,
    required this.value,
    this.caption,
    this.spark,
    this.sparkColor,
    this.onTap,
    this.lead = false,
    this.numericValue,
  });

  final StatRole role;
  final String label;

  /// The pre-formatted number (durations, lesson names, everything the
  /// Persian formatter owns).
  final String value;

  /// Set when [value] is a plain count, so the count-up can interpolate it.
  /// Null for a duration or a name, where an animated counter would only
  /// show nonsense on the way up.
  final num? numericValue;

  /// A second line: a split, a comparison, a time range.
  final String? caption;

  /// Oldest-first series drawn behind/below the number.
  final List<double>? spark;
  final Color? sparkColor;
  final VoidCallback? onTap;

  /// Lead tiles render at the bigger step of the scale and reserve room for
  /// the sparkline, so one tile can carry a whole band on its own.
  final bool lead;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = role.accent;
    final series = spark;

    final body = Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      // Stretched, not min: a tile in a bento row shares that row's height, and
      // `mainAxisSize.min` left a bare band under the shorter ones. The
      // sparkline takes the slack, which is exactly the thing worth growing.
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(role.icon, size: 15, color: accent),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: StatsType.label(context),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          SizedBox(height: lead ? 12 : 9),
          // Counts up on first paint: a dashboard's number is the point of
          // the tile, and dropping it in at full size reads as a table.
          CountUpText(
            value: numericValue ?? 0,
            // A plain count interpolates; a duration or a name is static,
            // because counting up to "۱س ۲۳د" would only show nonsense on
            // the way there.
            format: (shown) => numericValue == null ? value : faNum(shown),
            style: (lead
                    ? StatsType.bigNumber(context, colors.onSurface)
                    : StatsType.tileNumber(context, colors.onSurface))
                .copyWith(letterSpacing: -0.4),
          ),
          if (caption != null && caption!.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              caption!,
              style: StatsType.micro(context),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (series != null)
            // The sparkline absorbs whatever height the row has left, so a
            // short tile next to a tall one grows its chart instead of
            // leaving an empty strip.
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 12),
                child: StatSparkline(
                  values: series,
                  color: sparkColor ?? accent,
                  height: lead ? 46 : 28,
                ),
              ),
            ),
          if (series == null)
            // No sparkline to grow: let the caption sit on the bottom edge so
            // a stretched tile still reads as a card rather than as a box
            // with text at the top.
            const Spacer(),
        ],
      ),
    );

    final tile = Container(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: body,
    );

    if (onTap == null) return tile;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: onTap,
        child: tile,
      ),
    );
  }
}
