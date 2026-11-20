/// Where the always-on-top review overlay sits inside a display's work area.
///
/// A pure calculation so the placement can be tested without a desktop
/// window: the overlay used to be aligned with `Alignment.bottomRight`, and
/// since window_manager's native API has no alignment call, the corner is
/// computed from the display's work area instead.
library;

import 'dart:ui' show Offset, Rect, Size;

/// The top-left corner that puts a [windowSize] window in the bottom-right
/// corner of [workArea].
///
/// The work area already excludes the taskbar, so the overlay never lands
/// under it.
Offset bottomRightPosition({required Size windowSize, required Rect workArea}) {
  return Offset(
    workArea.right - windowSize.width,
    workArea.bottom - windowSize.height,
  );
}
