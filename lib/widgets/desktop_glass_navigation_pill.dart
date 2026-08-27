import 'dart:ui';

import 'package:flutter/material.dart';

import 'liquid_glass_nav_bar.dart';

/// Compact top-level desktop navigation styled as a true frosted glass pill.
/// The active destination carries the label; inactive destinations stay
/// icon-only, keeping the header quiet and space-efficient.
class DesktopGlassNavigationPill extends StatelessWidget {
  const DesktopGlassNavigationPill({
    super.key,
    required this.tabs,
    required this.selectedIndex,
    required this.onTabSelected,
    required this.themeIcon,
    required this.themeTooltip,
    required this.onThemeTap,
  });

  final List<GlassNavTab> tabs;
  final int selectedIndex;
  final ValueChanged<int> onTabSelected;
  final IconData themeIcon;
  final String themeTooltip;
  final VoidCallback onThemeTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              color: theme.colorScheme.surface.withValues(
                alpha: isDark ? 0.42 : 0.30,
              ),
              border: Border.all(
                color: Colors.white.withValues(alpha: isDark ? 0.22 : 0.70),
              ),
              boxShadow: [
                BoxShadow(
                  color: theme.colorScheme.primary.withValues(
                    alpha: isDark ? 0.16 : 0.10,
                  ),
                  blurRadius: 22,
                  offset: const Offset(0, 8),
                ),
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.26 : 0.06),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.all(5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var index = 0; index < tabs.length; index++)
                    _DesktopPillTab(
                      icon: tabs[index].icon,
                      label: tabs[index].label,
                      selected: selectedIndex == index,
                      onTap: () => onTabSelected(index),
                    ),
                  _DesktopPillTab(
                    icon: themeIcon,
                    label: themeTooltip,
                    selected: false,
                    onTap: onThemeTap,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DesktopPillTab extends StatelessWidget {
  const _DesktopPillTab({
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
    final colors = theme.colorScheme;
    final foreground = selected ? colors.onPrimary : colors.onSurfaceVariant;

    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(22),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              width: selected ? 132 : 48,
              height: 42,
              alignment: Alignment.center,
              padding: selected
                  ? const EdgeInsets.symmetric(horizontal: 12)
                  : EdgeInsets.zero,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                gradient: selected
                    ? LinearGradient(
                        colors: [
                          colors.primary.withValues(alpha: 0.94),
                          colors.tertiary.withValues(alpha: 0.88),
                        ],
                      )
                    : null,
              ),
              child: selected
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: 20, color: foreground),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: foreground,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    )
                  : Center(
                      child: Icon(icon, size: 21, color: foreground),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
