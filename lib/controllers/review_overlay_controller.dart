import 'dart:async';
import 'dart:io' show Platform;

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';

import '../core/logging/app_logger.dart';
import '../view_models/active_review_view_model.dart';

/// Owns the always-on-top review overlay window and the IPC channel that
/// drives it.
///
/// This used to be ~110 lines inside `home_screen.dart`, mixed in with the
/// sidebar, the menus, the import/export actions, and the responsive layout.
/// Pulled out, it can be reasoned about (and tested) on its own, and the
/// screen goes back to being a screen.
class ReviewOverlayController {
  ReviewOverlayController({
    required this.viewModel,
    required this.onSessionSaved,
    required this.onError,
    this.onSessionRated,
  });

  static const String overlayArgument = 'review-overlay';

  final ActiveReviewViewModel viewModel;

  /// Called after the overlay's stop command persists a session, so the screen
  /// can refresh.
  final Future<void> Function() onSessionSaved;

  /// Optional hook so the main window can offer the post-session quality
  /// rating after the overlay's stop, exactly like its own stop button does.
  final Future<void> Function()? onSessionRated;

  /// Called with a user-presentable Persian message when a stop fails.
  final void Function(String message) onError;

  /// The overlay is a second Flutter engine that configures its own native
  /// window through window_manager/nativeapi. On Windows that pair currently
  /// kills the process with an ACCESS_VIOLATION inside flutter_windows.dll a
  /// moment after a review starts - no Dart error, no log line, which is why
  /// the crash had no trace. Until that window setup is reworked on a Windows
  /// runner, the window stays closed: starting a review then touches nothing
  /// native and the in-page timer is the only running UI.
  static const bool overlayWindowEnabled = false;

  static bool get isSupported =>
      debugForceSupported ??
      (overlayWindowEnabled &&
          (Platform.isWindows || Platform.isLinux || Platform.isMacOS));

  /// Test-only override so the channel logic runs on Linux CI too.
  @visibleForTesting
  static bool? debugForceSupported;

  /// How long a fresh overlay engine gets to signal `overlay_ready` before a
  /// push goes out best-effort anyway. Short in tests, seconds in production.
  @visibleForTesting
  Duration readyTimeout = const Duration(seconds: 2);

  /// Window ids whose engines have finished booting and registered their
  /// `review_state` handler. A push that lands before that registration is
  /// rejected with `CHANNEL_UNREGISTERED` - the month of paired log spam.
  final Set<String> _readyWindowIds = {};

  WindowController? _overlayWindow;
  bool _visible = false;
  bool _detached = false;

  /// View-model notifications are also emitted by the one-second timer. Queue
  /// window work so two overlapping callbacks cannot create two overlay
  /// engines.
  Future<void> _serial = Future<void>.value();

  Future<void> attach() async {
    if (!isSupported) return;
    viewModel.addListener(_scheduleSync);
    viewModel.elapsedListenable.addListener(_scheduleSync);
    await _installCommandHandler();
  }

  /// Unregisters the overlay command handler and hides every overlay window.
  ///
  /// The handler closes over the view model, so leaving it registered means a
  /// late IPC call touches a disposed ChangeNotifier. desktop_multi_window
  /// 0.3.x has no API to destroy a secondary engine, so hiding is as far as
  /// this can go.
  Future<void> detach() async {
    if (!isSupported) return;
    _detached = true;
    _readyWindowIds.clear();
    viewModel.removeListener(_scheduleSync);
    viewModel.elapsedListenable.removeListener(_scheduleSync);
    try {
      final mainWindow = await WindowController.fromCurrentEngine();
      await mainWindow.setWindowMethodHandler(null);
      await _hideAll();
    } catch (e) {
      AppLogger.instance.warning('Review overlay teardown failed', error: e);
    }
    _overlayWindow = null;
    _visible = false;
  }

  Future<void> _installCommandHandler() async {
    final mainWindow = await WindowController.fromCurrentEngine();
    await mainWindow.setWindowMethodHandler((call) async {
      if (call.method == 'overlay_ready') {
        final windowId = (call.arguments as Map?)?['windowId'];
        if (windowId is String) _readyWindowIds.add(windowId);
        return null;
      }
      if (call.method != 'review_command') return null;
      // The handler outlives a detach() that happens mid-call otherwise, and
      // touching a disposed ChangeNotifier throws.
      if (_detached) return null;
      final command = (call.arguments as Map?)?['command'] as String?;
      switch (command) {
        case 'pause':
          viewModel.pause();
          break;
        case 'resume':
          viewModel.resume();
          break;
        case 'stop':
          final error = await viewModel.stop();
          if (_detached) return null;
          if (error == null) await _hideAll();
          await onSessionSaved();
          if (error != null) {
            onError(error);
          } else if (onSessionRated != null) {
            // Same single-consume marker as the in-page stop: whichever
            // path saved the session offers the rating exactly once.
            await onSessionRated!();
          }
          break;
      }
      return null;
    });
  }

  void _scheduleSync() {
    if (!isSupported || _detached) return;
    _serial = _serial
        // Logged rather than silently dropped: a swallowed failure here means
        // the overlay quietly stops updating with no trace.
        .catchError(
          (Object e) => AppLogger.instance.warning(
            'Review overlay update failed',
            error: e,
          ),
        )
        .then<void>((_) => _detached ? null : _pushState());
  }

  Future<void> _pushState() async {
    try {
      if (!viewModel.isRunning) {
        await _hideAll();
        return;
      }

      final overlay = await _ensureSingleOverlay();
      if (!_visible) {
        await overlay.show();
        _visible = true;
      }
      if (!_readyWindowIds.contains(overlay.windowId)) {
        await _waitForReady(overlay.windowId);
      }
      await overlay.invokeMethod('review_state', {
        'lessonName': viewModel.lesson?.name ?? 'مرور',
        'sessionTitle': viewModel.sessionTitle,
        'elapsedSeconds': viewModel.elapsed.inSeconds,
        'paused': viewModel.isPaused,
      });
    } on WindowChannelException catch (e) {
      // The overlay engine boots asynchronously after create()/show(), so a
      // push can land before its handler is registered. That push is lost,
      // not fatal: the next tick retries. Logged, never escaping as an
      // uncaught platform error the way it used to.
      AppLogger.instance.warning('Review overlay update failed', error: e);
    }
  }

  /// Polls the ready set until the overlay engine signals `overlay_ready`
  /// or the budget runs out - then the push goes out best-effort anyway so
  /// an overlay that never signals cannot stall the serial push queue.
  Future<void> _waitForReady(String windowId) async {
    final deadline = DateTime.now().add(readyTimeout);
    while (!_readyWindowIds.contains(windowId) &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  Future<WindowController> _ensureSingleOverlay() async {
    final allWindows = await WindowController.getAll();
    final overlays = allWindows
        .where((window) => window.arguments == overlayArgument)
        .toList(growable: false);

    WindowController? selected = _overlayWindow;
    if (selected != null &&
        !overlays.any((window) => window.windowId == selected!.windowId)) {
      selected = null;
    }
    selected ??= overlays.isNotEmpty ? overlays.last : null;
    selected ??= await WindowController.create(
      const WindowConfiguration(
        arguments: overlayArgument,
        hiddenAtLaunch: true,
      ),
    );
    _readyWindowIds.retainAll(overlays.map((window) => window.windowId));

    for (final overlay in overlays) {
      if (overlay.windowId != selected.windowId) await overlay.hide();
    }
    _overlayWindow = selected;
    return selected;
  }

  Future<void> _hideAll() async {
    final allWindows = await WindowController.getAll();
    for (final overlay in allWindows) {
      if (overlay.arguments == overlayArgument) await overlay.hide();
    }
    _visible = false;
  }
}
