import 'package:flutter/material.dart';

/// Bento layout for the numbers band: mixed tile sizes on one grid.
///
/// Three rules the old `Wrap` broke:
///
/// * **Equal widths.** A `Wrap` with hand-picked column counts put two 500px
///   tiles on a 1000px page and left each one mostly empty.
/// * **Equal heights per row.** `Wrap` gives each tile its own height, so a
///   row of tiles ended in a ragged line and the short ones looked padded -
///   `IntrinsicHeight` per row takes the tallest.
/// * **Widths from the content, not the window.** The page sits beside a
///   300px sidebar, so a 1400px window has 1100px of content; measuring the
///   window put the grid a column wide and made every tile too narrow.
class BentoGrid extends StatelessWidget {
  const BentoGrid({
    super.key,
    required this.children,
    this.maxTileWidth = 280,
    this.spacing = 16,
  });

  /// Lead tiles span two columns on wide layouts.
  final List<BentoTile> children;

  final double maxTileWidth;

  /// A multiple of the 8px spacing grid.
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = (width / maxTileWidth).floor().clamp(1, 6);
        if (columns == 1) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) SizedBox(height: spacing),
                children[i].child,
              ],
            ],
          );
        }

        // Group into rows of whole tiles, expanding a span-2 lead to two
        // columns and refusing to start one it cannot finish.
        final rows = <List<BentoTile>>[];
        var row = <BentoTile>[];
        var used = 0;
        for (final tile in children) {
          final span = tile.span > 1 && columns >= 2 ? tile.span : 1;
          if (used + span > columns) {
            rows.add(row);
            row = <BentoTile>[];
            used = 0;
          }
          row.add(tile);
          used += span;
        }
        if (row.isNotEmpty) rows.add(row);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var r = 0; r < rows.length; r++) ...[
              if (r > 0) SizedBox(height: spacing),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < rows[r].length; i++) ...[
                      if (i > 0) SizedBox(width: spacing),
                      // Stretch, so a short tile fills its row instead of
                      // leaving a bare band along the bottom - which is what
                      // made «تعداد مرورها» look half empty next to
                      // «این ماه».
                      Expanded(
                        flex: rows[r][i].span > 1 && columns >= 2
                            ? rows[r][i].span
                            : 1,
                        child: rows[r][i].child,
                      ),
                    ],
                  ],
                ),
              ),
            ],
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
