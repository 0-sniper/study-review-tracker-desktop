import 'package:flutter/material.dart';

/// The one panel treatment of the observatory: a flat plate with a hairline
/// body and a solid ink rule laid over its top edge - the section rule of a
/// printed data sheet. Where the old UI separated content with rounded,
/// identically-bordered cards, every plate here carries the same single
/// signature: the reader scans the page for the ink rules the way they
/// would scan a broadsheet for its section rules.
///
/// The rule is painted as an overlay rather than declared as a border side
/// because Flutter only rounds uniform borders; an overlay also costs zero
/// layout height, so a plate's content geometry is exactly the old card's.
///
/// The geometry is stated in one place because it is measured in another:
/// the statistics page computes shared heights for paired plates from
/// [verticalPadding] and [contentWidthOf], so the padding and the borders
/// both live here and nowhere else.
class EditorialPlate extends StatelessWidget {
  const EditorialPlate({super.key, required this.child});

  static const double _padTop = 12;
  static const double _padBottom = 14;
  static const double _padSide = 14;
  static const double _ruleWidth = 2;
  static const double _hairWidth = 1;

  /// The plate's own vertical chrome, shared with the height a paired plate
  /// is given: two places measuring the same padding is how they drift
  /// apart. The ink rule is an overlay (see the class comment), so only the
  /// two hairlines take height.
  static const double verticalPadding = _padTop + _padBottom + 2 * _hairWidth;

  /// The width this plate's child really gets: the side padding and the side
  /// hairlines are both inside the plate's box.
  static double contentWidthOf(double plateWidth) =>
      plateWidth - 2 * (_padSide + _hairWidth);

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          // The section rule. Positioned, so it takes no layout height; it
          // rides over the top hairline and the first pixels of the padding.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Container(height: _ruleWidth, color: colors.onSurface),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              _padSide,
              _padTop,
              _padSide,
              _padBottom,
            ),
            // No Flexible or Expanded here: the plate lives in a sliver, so
            // the height is unbounded and a flex child would throw. Every
            // child that scrolls declares its own height.
            child: child,
          ),
        ],
      ),
    );
  }
}
