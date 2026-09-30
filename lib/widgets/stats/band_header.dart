import 'package:flutter/material.dart';

import 'stats_type.dart';

/// A band title that pins to the top of the viewport while its section is
/// open.
///
/// Cheap navigation: no jump bar, no drawer, no extra tap - the reader
/// simply always knows which chapter of the dashboard they are in. The header
/// is opaque from the first pixel so content never shows through it while
/// pinning.
class BandHeader extends StatelessWidget {
  const BandHeader({
    super.key,
    required this.icon,
    required this.title,
    required this.trailing,
  });

  final IconData icon;
  final String title;

  /// A short scope note on the inline end - the window the band's numbers
  /// belong to, so no card has to say it twice.
  final String trailing;

  static const double height = 46;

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
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: colors.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 15, color: colors.primary),
          ),
          const SizedBox(width: 9),
          Text(title, style: StatsType.chartTitle(context)),
          const SizedBox(width: 10),
          Text(trailing, style: StatsType.micro(context)),
          const SizedBox(width: 12),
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

/// A pinned [BandHeader], always opaque.
///
/// The header stays put while its band is open; no fade, no [IgnorePointer]
/// dance - an opaque pinned bar never needs to get out of the way of the
/// content sliding under it.
class SliverBandHeader extends StatelessWidget {
  const SliverBandHeader({
    super.key,
    required this.icon,
    required this.title,
    required this.trailing,
  });

  final IconData icon;
  final String title;
  final String trailing;

  @override
  Widget build(BuildContext context) {
    return SliverPersistentHeader(
      pinned: true,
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
    required this.trailing,
    required this.theme,
  });

  final IconData icon;
  final String title;
  final String trailing;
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
