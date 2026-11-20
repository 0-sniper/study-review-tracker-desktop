/// Decides what a native window-close request does while a review exists.
///
/// The desktop close button and Alt+F4 bypass Flutter's navigation stack, so
/// `PopScope` cannot protect a running session. `WindowService` owns the
/// native listener; this pure class owns the policy and is testable without a
/// window or a plugin channel:
///
/// - no session: close immediately, as before;
/// - session running or paused: ask first;
/// - declined: leave the window and the timer exactly as they were;
/// - confirmed: discard and close.
///
/// Re-entrant close requests (a second click while the dialog is still open)
/// are ignored instead of stacking dialogs or destroying twice.
class WindowCloseGuard {
  WindowCloseGuard({
    required this.isReviewActive,
    required this.confirmClose,
    required this.discardReview,
    required this.closeWindow,
  });

  /// Whether closing now would discard an in-progress review.
  final bool Function() isReviewActive;

  /// Asks the user. Must return true only when they chose to discard.
  final Future<bool> Function() confirmClose;

  /// Stops the timer and removes its recovery draft. Must finish before the
  /// window is destroyed, or the next launch would offer to recover the
  /// session the user just chose to discard.
  final Future<void> Function() discardReview;

  /// Performs the irreversible close (persist geometry, destroy the window).
  final Future<void> Function() closeWindow;

  bool get reviewIsActive => isReviewActive();

  bool _handling = false;

  Future<void> handleCloseRequested() async {
    if (_handling) return;
    _handling = true;
    try {
      if (!isReviewActive()) {
        await closeWindow();
        return;
      }
      final confirmed = await confirmClose();
      if (!confirmed) return;
      await discardReview();
      await closeWindow();
    } finally {
      _handling = false;
    }
  }
}
