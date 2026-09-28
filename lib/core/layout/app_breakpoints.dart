/// Single source of truth for responsive layout breakpoints.
///
/// Every width check in the UI must use these instead of hardcoded numbers -
/// three files used to define 760 independently and statistics_tab drifted
/// to 700, so one layout could flip while its neighbor did not.
class AppBreakpoints {
  const AppBreakpoints._();

  /// Below this width the persistent sidebar becomes a Drawer and AppBar
  /// actions collapse into an overflow menu. Matches Material's standard
  /// "compact" window-size-class breakpoint.
  static const double narrow = 760;

  /// Below this width the desktop header/sidebar switch to compact mode.
  static const double compactDesktop = 1100;
}
