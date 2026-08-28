import 'package:flutter/material.dart';

import 'liquid_glass_nav_bar.dart';

/// A light desktop navigation control with Persian labels that stay visible.
/// Only color and text emphasis animate, keeping every destination fixed in
/// place while the user switches tabs.
class DesktopGlassNavigationPill extends StatelessWidget {
  const DesktopGlassNavigationPill({
    super.key,
    required this.tabs,
    required this.selectedIndex,
    required this.onTabSelected,
  });

  final List<GlassNavTab> tabs;
  final int selectedIndex;
  final ValueChanged<int> onTabSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return RepaintBoundary(
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          color: isDark ? const Color(0xFF1B292B) : const Color(0xFFF6F9F8),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.11)
                : const Color(0xFFDCEBE7),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.18 : 0.045),
              blurRadius: 12,
              offset: const Offset(0, 4),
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
                  onTap: () => onTabSelected(index),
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
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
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
            ? const Color(0xFF167A73)
            : isDark
                ? colors.onSurfaceVariant
                : const Color(0xFF516360);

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
                duration: const Duration(milliseconds: 120),
                curve: Curves.easeOutCubic,
                width: 104,
                height: 42,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(21),
                  color: widget.selected
                      ? const Color(0xFF12877D)
                      : _hovered
                          ? const Color(0xFF2B7D7A)
                              .withValues(alpha: isDark ? 0.18 : 0.075)
                          : Colors.transparent,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  textDirection: TextDirection.rtl,
                  children: [
                    Icon(widget.icon, size: 19, color: foreground),
                    const SizedBox(width: 7),
                    Flexible(
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 120),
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
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
