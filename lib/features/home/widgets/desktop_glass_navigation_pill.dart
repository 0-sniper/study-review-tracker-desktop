import 'package:flutter/material.dart';

import '../../../core/formatting/fa_format.dart';
import '../../../shared/theme/app_theme.dart';
import './nav_pill.dart';

/// The desktop navigation: numbered editorial sections, not a floating pill.
/// Each destination prints as «۰۱ مرور» - a small index beside its name -
/// and the active section is a solid ink block, the way a masthead signs the
/// page you are reading. Only color and text emphasis animate, keeping every
/// destination fixed in place while the user switches tabs.
///
/// The class keeps its historical name (and [GlassNavTab] its shape) because
/// both bars share one tab model and the shell composes them generically.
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
    return RepaintBoundary(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        textDirection: Directionality.of(context),
        children: [
          for (var index = 0; index < tabs.length; index++)
            _DesktopNavTab(
              index: index,
              icon: tabs[index].icon,
              label: tabs[index].label,
              selected: selectedIndex == index,
              onTap: () => onTabSelected(index),
            ),
        ],
      ),
    );
  }
}

class _DesktopNavTab extends StatefulWidget {
  const _DesktopNavTab({
    required this.index,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final int index;
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_DesktopNavTab> createState() => _DesktopNavTabState();
}

class _DesktopNavTabState extends State<_DesktopNavTab> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // The ink block is the selection; the number and the name invert on it.
    final foreground = widget.selected
        ? colors.onPrimary
        : _hovered
            ? colors.onSurface
            : colors.onSurfaceVariant;
    final indexLabel = toPersianDigits('${widget.index + 1}'.padLeft(2, '0'));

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
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                curve: Curves.easeOutCubic,
                width: 104,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  color: widget.selected
                      ? colors.primary
                      : _hovered
                          ? colors.primary.withValues(alpha: 0.06)
                          : Colors.transparent,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  textDirection: TextDirection.rtl,
                  children: [
                    // The section index is typeset ornament, not content: the
                    // tab's name is the whole accessibility label, so the
                    // number is kept out of the semantics tree.
                    ExcludeSemantics(
                      child: Text(
                        indexLabel,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: foreground.withValues(alpha: 0.65),
                        ),
                      ),
                    ),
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
