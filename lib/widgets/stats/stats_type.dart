import 'package:flutter/material.dart';

/// The statistics page's type scale, in one place.
///
/// The old page set every card title at `titleMedium` and every value at
/// `titleLarge`, so seventeen cards carried seventeen identical voices and
/// the eye had nowhere to land. A strict scale is what creates hierarchy
/// without needing a single extra border or shadow.
class StatsType {
  const StatsType._();

  /// The one number that matters on the page.
  static const double sizeHero = 44;

  /// Bento lead tile.
  static const double sizeBig = 30;

  /// Regular tile and period card.
  static const double sizeTile = 22;

  /// Chart headline.
  static const double sizeChart = 17;

  /// Inline label.
  static const double sizeLabel = 13;

  /// Axis ticks, units, hints.
  static const double sizeMicro = 11;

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

  static TextStyle label(BuildContext context) => _style(
        context,
        sizeLabel,
        FontWeight.w600,
        Theme.of(context).colorScheme.onSurfaceVariant,
      );

  static TextStyle micro(BuildContext context) => _style(
        context,
        sizeMicro,
        FontWeight.w500,
        Theme.of(context).colorScheme.onSurfaceVariant,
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
