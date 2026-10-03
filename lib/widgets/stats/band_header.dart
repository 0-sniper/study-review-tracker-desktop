import 'package:flutter/material.dart';

import 'stats_type.dart';

/// A band title that reads as one line in the page, not as a strip.
///
/// The headers used to pin while their section was open, alongside the HUD -
/// cheap navigation on paper, but three sticky strips of equal weight and the
/// one real control ended up looking like one of three equals. The HUD is the
/// page's only pinned strip now; the headers scroll away with their bands.
class BandHeader extends StatelessWidget {
  const BandHeader({
    super.key,
    required this.icon,
    required this.title,
    required this.trailing,
  });

  final IconData icon;
  final String title;

  /// A short scope note on the inline end. Optional: the window is a global
  /// choice made in the sticky control bar, so repeating it on every band
  /// header was four copies of one fact. Only a band that is scoped
  /// differently from the selector (the heatmap, which is always four weeks)
  /// needs to say so.
  final String? trailing;

  /// 48, not 46: the title stepped up to 20px and the caption to 12px, and
  /// the row has to hold both on one line without clipping at 150% scaling.
  /// Every value here is a multiple of 8 (the page's spacing grid).
  static const double height = 48;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      height: height,
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 0),
      color: colors.surface,
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              // Neutral: Indigo is interactive chrome only, and a band header
              // is a wayfinding mark rather than a wayfinding control. The old
              // code carried a comment saying exactly this and then used the
              // interactive colour anyway.
              color: colors.onSurfaceVariant.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 16, color: colors.onSurfaceVariant),
          ),
          const SizedBox(width: 8),
          Text(title, style: StatsType.bandTitle(context)),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            Text(trailing!, style: StatsType.micro(context, muted: true)),
          ],
          const SizedBox(width: 16),
          Expanded(
            child: Container(
              height: 1.5,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    colors.outlineVariant.withValues(alpha: 0.85),
                    colors.outlineVariant.withValues(alpha: 0.0),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A [BandHeader] in a sliver, kept for the delegate's fixed extent: the bar
/// has one height and the [SliverMainAxisGroup] lays it out without guessing.
class SliverBandHeader extends StatelessWidget {
  const SliverBandHeader({
    super.key,
    required this.icon,
    required this.title,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    return SliverPersistentHeader(
      // Not pinned: the HUD is the page's one sticky strip, and a band header
      // is a wayfinding mark rather than a wayfinding control. Pinning both
      // made the control read as one strip of three equals.
      pinned: false,
      delegate: _BandHeaderDelegate(
        icon: icon,
        title: title,
        trailing: trailing,
        theme: Theme.of(context).brightness,
      ),
    );
  }
}

class _BandHeaderDelegate extends SliverPersistentHeaderDelegate {
  _BandHeaderDelegate({
    required this.icon,
    required this.title,
    this.trailing,
    required this.theme,
  });

  final IconData icon;
  final String title;
  final String? trailing;
  final Brightness theme;

  @override
  double get minExtent => BandHeader.height;

  @override
  double get maxExtent => BandHeader.height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return BandHeader(icon: icon, title: title, trailing: trailing);
  }

  @override
  bool shouldRebuild(covariant _BandHeaderDelegate oldDelegate) =>
      oldDelegate.title != title ||
      oldDelegate.trailing != trailing ||
      oldDelegate.icon != icon ||
      oldDelegate.theme != theme;
}
