import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'nav_pill.dart';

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
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return RepaintBoundary(
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          color: colors.surfaceContainerHigh,
          border: Border.all(color: colors.outlineVariant),
          boxShadow: [
            BoxShadow(
              color: colors.shadow.withValues(alpha: isDark ? 0.22 : 0.05),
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
        ? colors.onPrimary
        : _hovered
            ? colors.primary
            : colors.onSurfaceVariant;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Tooltip(
        message: widget.label,
        // The tooltip repeats the tab's own name, which the merged node
        // already speaks once; keep it out of the semantics tree.
        excludeFromSemantics: true,
        child: PillSemantics(
          selected: widget.selected,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: widget.onTap,
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                curve: Curves.easeOutCubic,
                width: 104,
                height: 42,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  color: widget.selected
                      ? colors.primary
                      : _hovered
                          ? colors.primary
                              .withValues(alpha: isDark ? 0.18 : 0.08)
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
