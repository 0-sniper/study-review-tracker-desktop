import 'package:flutter/material.dart';

/// The pill used to switch a chart's readout (fan scenarios, radar
/// lessons, hourly pages). Selected state tints with [activeColor]; an
/// optional [dot] names the series by color.
class ChartChip extends StatelessWidget {
  const ChartChip({
    super.key,
    required this.label,
    this.dot,
    required this.selected,
    required this.onTap,
    this.activeColor,
  });

  final String label;
  final Color? dot;
  final bool selected;
  final VoidCallback onTap;

  /// Tint of the selected state. Defaults to the theme primary when the
  /// chip names no colored series of its own.
  final Color? activeColor;

  /// The chip's vertical padding and border, owned here so a chart that has
  /// to predict the strip's height reads the chip's own numbers instead of
  /// restating them and drifting when this padding changes.
  static const double _verticalPadding = 6;
  static const double _borderWidth = 1;
  static const double chromeHeight = 2 * (_verticalPadding + _borderWidth);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final active = activeColor ?? colors.primary;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        // A squared editorial tab, not a lozenge: the chips switch a chart's
        // readout, and the sheet's controls all share the same small radius.
        color: selected
            ? active.withValues(alpha: 0.16)
            : colors.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: _verticalPadding,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                width: _borderWidth,
                color: selected
                    ? active.withValues(alpha: 0.7)
                    : colors.outlineVariant.withValues(alpha: 0.6),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (dot != null) ...[
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: dot,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  // Weight, not only colour: the selected chip has to read
                  // as selected on a monochrome printout too.
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: selected ? FontWeight.w900 : FontWeight.w600,
                    color: selected ? active : colors.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
