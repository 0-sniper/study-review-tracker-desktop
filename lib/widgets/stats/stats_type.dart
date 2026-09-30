import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// The statistics page's type scale, in one place.
///
/// The old page set every card title at `titleMedium` and every value at
/// `titleLarge`, so seventeen cards carried seventeen identical voices and
/// the eye had nowhere to land. A strict scale is what creates hierarchy
/// without needing a single extra border or shadow.
///
/// Two floors are deliberate. Nothing on the page is set below 12px: at 11px
/// the axis ticks and captions measured under 4.5:1 and read as smudges at
/// 125% and 150% Windows scaling. And the band title sits a clear step above
/// the card title - they used to be 20px and 17px, which is not a distinction
/// anyone can see.
class StatsType {
  const StatsType._();

  /// The one number that matters on the page.
  static const double sizeHero = 44;

  /// Bento lead tile - the window's headline figure.
  static const double sizeBig = 32;

  /// Regular tile and period card.
  static const double sizeTile = 22;

  /// Section header (the pinned band title).
  static const double sizeBand = 20;

  /// Card title.
  static const double sizeChart = 16;

  /// Inline label.
  static const double sizeLabel = 14;

  /// Axis ticks, units, captions. Never below 12.
  static const double sizeMicro = 12;

  static TextStyle heroNumber(BuildContext context, Color color) =>
      _style(context, sizeHero, FontWeight.w800, color);

  static TextStyle bigNumber(BuildContext context, Color color) =>
      _style(context, sizeBig, FontWeight.w800, color);

  static TextStyle tileNumber(BuildContext context, Color color) =>
      _style(context, sizeTile, FontWeight.w800, color);

  static TextStyle chartTitle(BuildContext context) => _style(
        context,
        sizeChart,
        FontWeight.w800,
        Theme.of(context).colorScheme.onSurface,
      );

  /// The pinned section header - a clear step above a card title.
  static TextStyle bandTitle(BuildContext context) => _style(
        context,
        sizeBand,
        FontWeight.w800,
        Theme.of(context).colorScheme.onSurface,
      );

  static TextStyle label(BuildContext context) => _style(
        context,
        sizeLabel,
        FontWeight.w600,
        Theme.of(context).colorScheme.onSurfaceVariant,
      );

  /// Axis ticks, units and captions. `muted` is the measured 4.8:1 grey -
  /// these are the smallest words on the page and the easiest to lose.
  static TextStyle micro(BuildContext context, {bool muted = false}) => _style(
        context,
        sizeMicro,
        FontWeight.w500,
        muted
            ? AppText.mutedLight
            : Theme.of(context).colorScheme.onSurfaceVariant,
      );

  static TextStyle _style(
    BuildContext context,
    double size,
    FontWeight weight,
    Color color,
  ) =>
      Theme.of(context).textTheme.bodyMedium!.copyWith(
            fontSize: size,
            fontWeight: weight,
            color: color,
            height: 1.25,
          );
}
