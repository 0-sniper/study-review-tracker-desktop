/// Desktop main-window setup: a protected minimum size and remembered
/// geometry.
///
/// `window_manager` was already a dependency but only the review overlay used
/// it, so the main window reset to 1280x720 at (10,10) on every launch and
/// could be dragged narrower than the AppBreakpoints.narrow layout breakpoint
/// the UI assumes.
library;

import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import '../logging/app_logger.dart';

class WindowService with WindowListener {
  WindowService._();

  static final WindowService instance = WindowService._();

  static const String _geometryKey = 'main_window_geometry';

  /// Below this width the desktop layout stops working: the sidebar plus the
  /// centred navigation pill plus the action lane need roughly this much.
  static const Size minimumSize = Size(900, 640);
  static const Size defaultSize = Size(1280, 800);

  static bool get isSupported =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  /// The two window_manager calls the close path makes, replaceable so the
  /// contract in [onWindowClose] is provable without a desktop build.
  @visibleForTesting
  Future<void> Function()? closeWindow;

  @visibleForTesting
  Future<void> Function(bool value)? setPreventClose;

  /// Show/hide/focus calls used by the tray and the app menu, replaceable so
  /// those commands are provable without a desktop build.
  @visibleForTesting
  Future<void> Function()? showWindow;

  @visibleForTesting
  Future<void> Function()? hideWindow;

  @visibleForTesting
  Future<void> Function()? focusWindow;

  Future<void> _setPreventClose(bool value) =>
      (setPreventClose ?? windowManager.setPreventClose)(value);

  Future<void> _closeWindow() => (closeWindow ?? windowManager.close)();

  Future<void> _showWindow() => (showWindow ?? windowManager.show)();

  Future<void> _hideWindow() => (hideWindow ?? windowManager.hide)();

  Future<void> _focusWindow() => (focusWindow ?? windowManager.focus)();

  /// Brings the main window back from the tray or the app menu.
  Future<void> showMainWindow() async {
    if (!isSupported) return;
    try {
      await _showWindow();
      await _focusWindow();
    } catch (e) {
      AppLogger.instance.warning('Showing the main window failed: $e');
    }
  }

  /// Hides the main window while the tray icon stays reachable.
  Future<void> hideMainWindow() async {
    if (!isSupported) return;
    try {
      await _hideWindow();
    } catch (e) {
      AppLogger.instance.warning('Hiding the main window failed: $e');
    }
  }

  /// Exits from the tray or the app menu through the same close guard as the
  /// OS close button: a running review gets its warning, and the window is
  /// shown first so that warning is not hidden behind a hidden window.
  Future<void> requestExit() async {
    if (!isSupported) return;
    await showMainWindow();
    if (!await handleCloseRequest()) return;
    await _finishClose();
  }

  /// Answers "may the window close right now?". The shell assigns this while
  /// it is mounted; null means nothing wants a say and the close goes through.
  Future<bool> Function()? confirmClose;

  /// The single place the close policy is decided, so the native close event
  /// and any future caller cannot disagree about it.
  Future<bool> handleCloseRequest() async {
    final guard = confirmClose;
    if (guard == null) return true;
    try {
      return await guard();
    } catch (e) {
      // A broken guard must never trap the user in an unclosable window.
      AppLogger.instance.warning('Close guard failed, allowing close: $e');
      return true;
    }
  }

  @override
  Future<void> onWindowClose() async {
    if (!await handleCloseRequest()) return;
    await _finishClose();
  }

  Future<void> _finishClose() async {
    try {
      // `setPreventClose(true)` is what holds the X button; it has to be
      // released before the close we just approved can go through.
      await _setPreventClose(false);
      await _closeWindow();
    } catch (e) {
      AppLogger.instance.warning('Window close failed: $e');
      // The window is still here, so the guard has to be too: releasing it
      // above is one-way, and a failed close would otherwise leave the next
      // X unguarded for the rest of the session.
      try {
        await _setPreventClose(true);
      } catch (restoreError) {
        AppLogger.instance
            .warning('Could not restore close guard: $restoreError');
      }
    }
  }

  Future<void> initialize() async {
    if (!isSupported) return;
    try {
      await windowManager.ensureInitialized();
      final restored = await _loadGeometry();
      final options = WindowOptions(
        size: restored?.size ?? defaultSize,
        minimumSize: minimumSize,
        center: restored == null,
        title: 'ردیاب مرور مطالعه',
      );
      await windowManager.waitUntilReadyToShow(options, () async {
        await windowManager.setMinimumSize(minimumSize);
        final offset = restored?.offset;
        if (offset != null) await windowManager.setPosition(offset);
        await windowManager.show();
        await windowManager.focus();
      });
      windowManager.addListener(this);
      // The OS close button is intercepted from here on: `onWindowClose`
      // decides whether the session in progress gets a word first.
      await windowManager.setPreventClose(true);
    } catch (e, stackTrace) {
      AppLogger.instance.warning('Window setup failed: $e');
      AppLogger.instance.debug(stackTrace.toString());
    }
  }

  Future<void> dispose() async {
    if (!isSupported) return;
    windowManager.removeListener(this);
  }

  @override
  void onWindowResized() => _persistGeometry();

  @override
  void onWindowMoved() => _persistGeometry();

  Future<void> _persistGeometry() async {
    try {
      if (await windowManager.isMaximized() ||
          await windowManager.isFullScreen()) {
        // Storing a maximised frame would restore a window that cannot be
        // un-maximised back to a sensible size.
        return;
      }
      final size = await windowManager.getSize();
      final position = await windowManager.getPosition();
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
