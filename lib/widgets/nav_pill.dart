import 'package:flutter/material.dart';

/// One destination in a pill-style navigation bar. Lives here - not inside
/// either bar - so the desktop pill and the narrow floating bar share the
/// same tab model instead of one importing the other for it.
class GlassNavTab {
  const GlassNavTab({required this.icon, required this.label});

  final IconData icon;
  final String label;
}

/// Shared semantics wrapper for a pill tab/action: a screen reader hears a
/// selected-aware button in both bars.
///
/// The label is deliberately not set here: the tab's own Text already names
/// the merged node, and a second label on this wrapper made every pill
/// announce its name twice.
class PillSemantics extends StatelessWidget {
  const PillSemantics({
    super.key,
    required this.selected,
    required this.child,
  });

  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: child,
    );
  }
}
