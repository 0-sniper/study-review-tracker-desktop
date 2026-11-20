/// Desktop main-window setup: a protected minimum size and remembered
/// geometry.
///
/// `window_manager` was already a dependency but only the review overlay used
/// it, so the main window reset to 1280x720 at (10,10) on every launch and
/// could be dragged narrower than the AppBreakpoints.narrow layout breakpoint
/// the UI assumes.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/widgets.dart';
import 'package:nativeapi/nativeapi.dart' show Application;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import '../logging/app_logger.dart';
import 'window_close_guard.dart';

class WindowService {
  WindowService._();

  static final WindowService instance = WindowService._();

  static const String _geometryKey = 'main_window_geometry';

  /// Below this width the desktop layout stops working: the sidebar plus the
  /// centred navigation pill plus the action lane need roughly this much.
  static const Size minimumSize = Size(900, 640);
  static const Size defaultSize = Size(1280, 800);

  static bool get isSupported =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  Window? _window;
  ListenerId? _listenerId;

  Future<void> initialize() async {
    if (!isSupported) return;
    try {
      final window = WindowManager.instance.getCurrent();
      if (window == null) {
        AppLogger.instance.warning('Window setup skipped: no native window');
        return;
      }
      _window = window;
      final restored = await _loadGeometry();
      window.title = 'ردیاب مرور مطالعه';
      window.minimumSize = minimumSize.toNative();
      window.setSize((restored?.size ?? defaultSize).toNative(), false);
      final offset = restored?.offset;
      if (offset != null) {
        window.position = offset.toNative();
      } else {
        window.center();
      }
      // Listening is what turns a close request into a question instead of a
      // destroyed window that owns a running review; see [_reviewCloseGuard].
      _listenerId = window.addListener(_onWindowEvent);
      window.show();
      window.focus();
    } catch (e, stackTrace) {
      AppLogger.instance.warning('Window setup failed: $e');
      AppLogger.instance.debug(stackTrace.toString());
    }
  }

  Future<void> dispose() async {
    if (!isSupported) return;
    final window = _window;
    final listenerId = _listenerId;
    if (window != null && listenerId != null) window.removeListener(listenerId);
    _listenerId = null;
  }

  WindowCloseGuard? _reviewCloseGuard;
  bool _closing = false;

  /// Lets the screen decide whether a native close would discard a review.
  ///
  /// Registered once the active-review view model exists. Until then a close
  /// keeps its old meaning: persist geometry and exit.
  void setReviewCloseGuard({
    required bool Function() isReviewActive,
    required Future<bool> Function() confirmClose,
    required Future<void> Function() discardReview,
  }) {
    _reviewCloseGuard = WindowCloseGuard(
      isReviewActive: isReviewActive,
      confirmClose: confirmClose,
      discardReview: discardReview,
      closeWindow: _closeWindow,
    );
  }

  /// Call before the screen (and its review view model) is disposed.
  void clearReviewCloseGuard() {
    _reviewCloseGuard = null;
  }

  void _onWindowEvent(WindowEvent event) {
    switch (event) {
      case WindowCloseRequestedEvent():
        unawaited(_handleNativeClose(event.request));
      case WindowResizedEvent() || WindowMovedEvent():
        unawaited(_persistGeometry());
      default:
        break;
    }
  }

  Future<void> _handleNativeClose(EventRequest request) async {
    // The close the guard itself confirmed arrives here a second time; that
    // one must go through instead of being cancelled again.
    if (_closing) return;
    final guard = _reviewCloseGuard;
    if (guard == null) {
      await _persistGeometry();
      return;
    }
    request.cancel();
    // A close request can arrive from the taskbar while the window is
    // minimized. Bring it back before asking, or the confirmation would wait
    // on a modal the user cannot see.
    if (guard.reviewIsActive) await _revealForConfirmation();
    await guard.handleCloseRequested();
  }

  Future<void> _revealForConfirmation() async {
    try {
      final window = _window;
      if (window == null) return;
      if (window.isMinimized) window.restore();
      window.show();
      window.focus();
    } catch (e) {
      // The dialog still blocks the close; this is only a visibility help.
      AppLogger.instance.debug('Could not reveal window for close warning: $e');
    }
  }

  Future<void> _closeWindow() async {
    if (_closing) return;
    final window = _window;
    if (window == null) return;
    _closing = true;
    await _persistGeometry();
    try {
      if (!window.close()) {
        // A platform the core cannot close a window on still has to end the
        // app, as the previous close path did.
        Application.instance.quit(0);
      }
    } catch (e) {
      // Let the user try the close again if the platform refused it.
      _closing = false;
      AppLogger.instance.warning('Window close failed: $e');
    }
  }

  Future<void> _persistGeometry() async {
    try {
      final window = _window;
      if (window == null) return;
      if (window.isMaximized || window.isFullScreen) {
        // Storing a maximised frame would restore a window that cannot be
        // un-maximised back to a sensible size.
        return;
      }
      final size = window.size.toSize();
      final position = window.position.toOffset();
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(
        _geometryKey,
        jsonEncode({
          'width': size.width,
          'height': size.height,
          'x': position.dx,
          'y': position.dy,
        }),
      );
    } catch (e) {
      AppLogger.instance.debug('Could not persist window geometry: $e');
    }
  }

  Future<({Size size, Offset offset})?> _loadGeometry() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final raw = preferences.getString(_geometryKey);
      if (raw == null) return null;
      final map = jsonDecode(raw) as Map<String, Object?>;
      final width = (map['width'] as num?)?.toDouble();
      final height = (map['height'] as num?)?.toDouble();
      final x = (map['x'] as num?)?.toDouble();
      final y = (map['y'] as num?)?.toDouble();
      if (width == null || height == null || x == null || y == null) {
        return null;
      }
      // A monitor that has since been unplugged would otherwise restore the
      // window off-screen with no way to reach its title bar.
      if (x < -2000 || y < -2000 || x > 20000 || y > 20000) {
        return null;
      }
      return (
        size: Size(
          width.clamp(minimumSize.width, 10000),
          height.clamp(minimumSize.height, 10000),
        ),
        offset: Offset(x, y),
      );
    } catch (e) {
      AppLogger.instance.debug('Could not restore window geometry: $e');
      return null;
    }
  }
}
