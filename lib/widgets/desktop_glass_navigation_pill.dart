import 'package:flutter/material.dart';

import 'liquid_glass_nav_bar.dart';

/// A light desktop navigation control with permanently readable Persian labels.
/// Selection animates only color, elevation and text emphasis so tab positions
/// remain stable and do not visually jump during switching.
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
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          color: isDark ? const Color(0xFF1A292C) : const Color(0xFFF3F7F6),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.12)
                : const Color(0xFFD7E7E3),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.20 : 0.06),
              blurRadius: 14,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(4),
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
              // In an RTL row, the final child is rendered at the physical
              // left, matching the requested placement for theme switching.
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
            ? const Color(0xFF176E6A)
            : isDark
                ? colors.onSurfaceVariant
                : const Color(0xFF4F6260);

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
              borderRadius: BorderRadius.circular(21),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOutCubic,
                width: widget.showLabel ? 104 : 42,
                height: 42,
                alignment: Alignment.center,
                padding: widget.showLabel
                    ? const EdgeInsets.symmetric(horizontal: 10)
                    : EdgeInsets.zero,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(21),
                  color: widget.selected
                      ? null
                      : _hovered
                          ? const Color(0xFF2B7D7A)
                              .withValues(alpha: isDark ? 0.20 : 0.09)
                          : Colors.transparent,
                  gradient: widget.selected
                      ? const LinearGradient(
                          begin: Alignment.centerRight,
                          end: Alignment.centerLeft,
                          colors: [Color(0xFF238A82), Color(0xFF397989)],
                        )
                      : null,
                  border: Border.all(
                    color: widget.selected
                        ? Colors.white.withValues(alpha: 0.16)
                        : Colors.transparent,
                  ),
                  boxShadow: widget.selected
                      ? [
                          BoxShadow(
                            color:
                                const Color(0xFF1E7D7B).withValues(alpha: 0.20),
                            blurRadius: 9,
                            offset: const Offset(0, 3),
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
                              duration: const Duration(milliseconds: 140),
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
