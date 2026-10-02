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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final active = activeColor ?? colors.primary;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: selected
            ? active.withValues(alpha: 0.16)
            : colors.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(99),
        child: InkWell(
          borderRadius: BorderRadius.circular(99),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(99),
              border: Border.all(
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
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w800,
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
