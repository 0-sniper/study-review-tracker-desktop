import 'dart:ui';

import 'package:flutter/material.dart';

/// One tab entry in a [LiquidGlassNavBar].
class GlassNavTab {
  const GlassNavTab({required this.icon, required this.label});

  final IconData icon;
  final String label;
}

/// A floating, frosted-glass pill tab switcher with a separate circular
/// action button beside it - the "Liquid Glass" look (iOS 26's Apple News
/// tab bar + search button), translated to Material.
///
/// Meant to be used as a [Scaffold.floatingActionButton] with
/// [FloatingActionButtonLocation.centerFloat], so it floats above the
/// scrolling body rather than taking up its own row in the layout.
class LiquidGlassNavBar extends StatelessWidget {
  const LiquidGlassNavBar({
    super.key,
    required this.tabs,
    required this.selectedIndex,
    required this.onTabSelected,
    required this.actionIcon,
    required this.actionTooltip,
    required this.onAction,
  });

  final List<GlassNavTab> tabs;
  final int selectedIndex;
  final ValueChanged<int> onTabSelected;
  final IconData actionIcon;
  final String actionTooltip;

  /// Null disables the action button (shown dimmed, but never hidden -
  /// tab switching must stay available even when the action can't run).
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _GlassPill(
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < tabs.length; i++)
                  _NavTabButton(
                    icon: tabs[i].icon,
                    label: tabs[i].label,
                    selected: i == selectedIndex,
                    onTap: () => onTabSelected(i),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 12),
        AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: onAction == null ? 0.45 : 1,
          child: _GlassCircle(
            color: colorScheme.primary,
            child: Tooltip(
              message: actionTooltip,
              child: InkWell(
                onTap: onAction,
                customBorder: const CircleBorder(),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Icon(
                    actionIcon,
                    color: colorScheme.onPrimary,
                    size: 26,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _NavTabButton extends StatelessWidget {
  const _NavTabButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final color = selected
        ? colorScheme.onPrimaryContainer
        : colorScheme.onSurfaceVariant;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(22),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          color: selected ? colorScheme.primaryContainer : Colors.transparent,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22, color: color),
            const SizedBox(height: 2),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: color,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The frosted pill behind the tabs: a blurred backdrop, a translucent
/// tonal fill, a hairline highlight border, and a soft shadow - the three
/// ingredients that read as "glass" rather than just "a rounded card".
class _GlassPill extends StatelessWidget {
  const _GlassPill({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            color: theme.colorScheme.surface.withValues(
              alpha: isDark ? 0.55 : 0.78,
            ),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.12)
                  : Colors.white.withValues(alpha: 0.75),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.4 : 0.1),
                blurRadius: 28,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Same glass recipe as [_GlassPill], circular and tinted with an accent
/// color so it reads as the one primary action floating beside the tabs.
class _GlassCircle extends StatelessWidget {
  const _GlassCircle({required this.child, required this.color});

  final Widget child;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ClipOval(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color.withValues(alpha: isDark ? 0.85 : 0.92),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.16)
                  : Colors.white.withValues(alpha: 0.75),
            ),
            boxShadow: [
              BoxShadow(
                color: color.withValues(alpha: 0.35),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}
