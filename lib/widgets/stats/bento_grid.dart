import 'package:flutter/material.dart';

/// Bento layout for the numbers band: mixed tile sizes on one grid.
///
/// Replaces the old `Wrap` with hand-picked column counts (4 / 2 / 1), which
/// put two 500px tiles on a 1000px page and left each one mostly empty. A
/// grid with a maximum extent gives every tile the same *width* at any
/// window size, so nothing ever runs long and nothing ever floats.
class BentoGrid extends StatelessWidget {
  const BentoGrid({
    super.key,
    required this.children,
    this.maxTileWidth = 260,
    this.spacing = 12,
  });

  /// Lead tiles span two columns on wide layouts.
  final List<BentoTile> children;

  final double maxTileWidth;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = (width / maxTileWidth).floor().clamp(1, 6);
        final tileWidth = (width - (spacing * (columns - 1))) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final entry in children)
              SizedBox(
                width: entry.span > 1 && columns >= 2
                    ? (tileWidth * entry.span) + (spacing * (entry.span - 1))
                    : tileWidth,
                child: entry.child,
              ),
          ],
        );
      },
    );
  }
}

class BentoTile {
  const BentoTile({required this.child, this.span = 1});

  final Widget child;

  /// How many grid columns this tile occupies (ignored below two columns).
  final int span;
}
