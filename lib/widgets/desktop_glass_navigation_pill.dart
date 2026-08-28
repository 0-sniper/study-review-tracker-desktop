import 'dart:ui';

import 'package:flutter/material.dart';

import 'liquid_glass_nav_bar.dart';

/// Desktop navigation with readable Persian labels on every destination.
/// The selected destination expands subtly while the compact appearance and
/// reduced backdrop blur keep desktop rendering smooth.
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
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              color: isDark
                  ? colors.surfaceContainerHigh.withValues(alpha: 0.82)
                  : colors.surfaceContainerLow.withValues(alpha: 0.90),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.15)
                    : colors.primary.withValues(alpha: 0.12),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.07),
                  blurRadius: 18,
                  offset: const Offset(0, 7),
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.all(5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                textDirection: Directionality.of(context),
                children: [
                  for (var index = 0; index < tabs.length; index++)
                    _DesktopPillTab(
                      icon: tabs[index].icon,
                      label: tabs[index].label,
                      selected: selectedIndex == index,
                      showLabel: true,
                      onTap: () => onTabSelected(index),
                    ),
                  _DesktopPillTab(
                    icon: themeIcon,
                    label: themeTooltip,
                    selected: false,
                    showLabel: false,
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

class _DesktopPillTab extends StatefulWidget {
  const _DesktopPillTab({
    required this.icon,
    required this.label,
    required this.selected,
    required this.showLabel,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool showLabel;
  final VoidCallback onTap;

  @override
  State<_DesktopPillTab> createState() => _DesktopPillTabState();
}

class _DesktopPillTabState extends State<_DesktopPillTab> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final foreground = widget.selected
        ? Colors.white
        : _hovered
            ? colors.primary
            : colors.onSurfaceVariant;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Tooltip(
        message: widget.label,
        child: Semantics(
          button: true,
          selected: widget.selected,
          label: widget.label,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: widget.onTap,
              borderRadius: BorderRadius.circular(22),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                width: widget.selected
                    ? 132
                    : widget.showLabel
                        ? 110
                        : 42,
                height: 42,
                alignment: Alignment.center,
                padding: widget.showLabel
                    ? const EdgeInsets.symmetric(horizontal: 11)
                    : EdgeInsets.zero,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  color: widget.selected
                      ? null
                      : _hovered
                          ? colors.primary
                              .withValues(alpha: isDark ? 0.18 : 0.09)
                          : Colors.transparent,
                  gradient: widget.selected
                      ? const LinearGradient(
                          begin: Alignment.topRight,
                          end: Alignment.bottomLeft,
                          colors: [Color(0xFF087F87), Color(0xFF176C9C)],
                        )
                      : null,
                  border: Border.all(
                    color: widget.selected
                        ? Colors.white.withValues(alpha: 0.20)
                        : Colors.transparent,
                  ),
                  boxShadow: widget.selected
                      ? [
                          BoxShadow(
                            color:
                                const Color(0xFF087F87).withValues(alpha: 0.24),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ]
                      : null,
                ),
                child: widget.showLabel
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        textDirection: TextDirection.rtl,
                        children: [
                          Icon(widget.icon, size: 19, color: foreground),
                          const SizedBox(width: 7),
                          Flexible(
                            child: AnimatedDefaultTextStyle(
                              duration: const Duration(milliseconds: 180),
                              curve: Curves.easeOutCubic,
                              style: theme.textTheme.labelMedium!.copyWith(
                                color: foreground,
                                fontWeight: widget.selected
                                    ? FontWeight.w800
                                    : FontWeight.w700,
                              ),
                              child: Text(
                                widget.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                      )
                    : Icon(widget.icon, size: 20, color: foreground),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
