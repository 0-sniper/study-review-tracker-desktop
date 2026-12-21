/// System tray icon and its context menu.
///
/// Kept behind [TrayAdapter] so the command policy and the window service
/// integration can be tested without a desktop build or native tray.
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:tray_manager/tray_manager.dart';

import '../config/app_config.dart';
import '../logging/app_logger.dart';
import './window_service.dart';

enum TrayCommand { showWindow, hideWindow, exitApp }

/// The native side of the tray. [TrayService] decides what commands mean;
/// the adapter only installs the icon/menu and reports clicks.
abstract interface class TrayAdapter {
  Future<void> install(Future<void> Function(TrayCommand command) onCommand);

  Future<void> uninstall();
}

class TrayService {
  TrayService({TrayAdapter? adapter, bool? supported})
      : _adapter = adapter ?? TrayManagerTrayAdapter(),
        _supported = supported ?? supportsTrayPlatform;

  static bool get supportsTrayPlatform =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  final TrayAdapter _adapter;
  final bool _supported;
  bool _installed = false;
  bool _disposed = false;
  Future<void>? _starting;

  bool get isInstalled => _installed;

  /// Installs the tray once. Failures are logged and do not stop the app:
  /// the main window still works without a tray icon.
  Future<void> start() {
    if (_installed || !_supported) return Future<void>.value();
    _disposed = false;
    return _starting ??= _install();
  }

  Future<void> _install() async {
    try {
      await _adapter.install(handleCommand);
      if (_disposed) {
        // The shell went away while the native install was still in flight.
        // Remove the icon it just created instead of leaving it behind.
        try {
          await _adapter.uninstall();
        } catch (e, stackTrace) {
          AppLogger.instance.warning('System tray cleanup failed: $e');
          AppLogger.instance.debug(stackTrace.toString());
        }
        return;
      }
      _installed = true;
    } catch (e, stackTrace) {
      AppLogger.instance.warning('System tray setup failed: $e');
      AppLogger.instance.debug(stackTrace.toString());
    } finally {
      _starting = null;
    }
  }

  /// Runs one tray/menu command through [WindowService]. Public so the
  /// adapter and tests exercise the same path.
  Future<void> handleCommand(TrayCommand command) async {
    try {
      switch (command) {
        case TrayCommand.showWindow:
          await WindowService.instance.showMainWindow();
        case TrayCommand.hideWindow:
          await WindowService.instance.hideMainWindow();
        case TrayCommand.exitApp:
          await WindowService.instance.requestExit();
      }
    } catch (e, stackTrace) {
      AppLogger.instance.warning('System tray command $command failed: $e');
      AppLogger.instance.debug(stackTrace.toString());
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    final starting = _starting;
    if (starting != null) await starting;
    if (!_installed) return;
    _installed = false;
    try {
      await _adapter.uninstall();
    } catch (e, stackTrace) {
      AppLogger.instance.warning('System tray cleanup failed: $e');
      AppLogger.instance.debug(stackTrace.toString());
    }
  }
}

/// Real [TrayAdapter] backed by `tray_manager`'s method-channel plugin.
class TrayManagerTrayAdapter with TrayListener implements TrayAdapter {
  static const String pngIconAsset = 'assets/images/app_icon.png';
  static const String icoIconAsset = 'assets/images/app_icon.ico';

  static const String showMenuKey = 'show_window';
  static const String hideMenuKey = 'hide_window';
  static const String exitMenuKey = 'exit_app';

  Future<void> Function(TrayCommand command)? _onCommand;
  bool _listening = false;

  @override
  Future<void> install(
    Future<void> Function(TrayCommand command) onCommand,
  ) async {
    _onCommand = onCommand;
    try {
      if (!_listening) {
        trayManager.addListener(this);
        _listening = true;
      }
      await trayManager.setIcon(
        Platform.isWindows ? icoIconAsset : pngIconAsset,
      );
      await trayManager.setToolTip(AppConfig.appName);
      await trayManager.setContextMenu(
        Menu(
          items: <MenuItem>[
            MenuItem(key: showMenuKey, label: 'باز کردن پنجره'),
            MenuItem(key: hideMenuKey, label: 'پنهان کردن پنجره'),
            MenuItem.separator(),
            MenuItem(key: exitMenuKey, label: 'خروج از برنامه'),
          ],
        ),
      );
    } catch (_) {
      _onCommand = null;
      _removeListener();
      try {
        await trayManager.destroy();
      } catch (_) {
        // The icon may not have been created yet; the original failure wins.
      }
      rethrow;
    }
  }

  @override
  Future<void> uninstall() async {
    _onCommand = null;
    _removeListener();
    await trayManager.destroy();
  }

  void _removeListener() {
    if (!_listening) return;
    trayManager.removeListener(this);
    _listening = false;
  }

  Future<void> _dispatch(TrayCommand command) async {
    final callback = _onCommand;
    if (callback == null) return;
    try {
      await callback(command);
    } catch (e) {
      AppLogger.instance.warning('System tray action failed: $e');
    }
  }

  void _send(TrayCommand command) => unawaited(_dispatch(command));

  @override
  void onTrayIconMouseDown() => _send(TrayCommand.showWindow);

  @override
  void onTrayIconRightMouseDown() {
    // Windows and macOS need the menu popped up explicitly; Linux panels own
    // the exported menu and open it themselves.
    if (!Platform.isLinux) unawaited(_popUpContextMenu());
  }

  Future<void> _popUpContextMenu() async {
    try {
      await trayManager.popUpContextMenu();
    } catch (e) {
      AppLogger.instance.warning('Showing the tray menu failed: $e');
    }
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case showMenuKey:
        _send(TrayCommand.showWindow);
      case hideMenuKey:
        _send(TrayCommand.hideWindow);
      case exitMenuKey:
        _send(TrayCommand.exitApp);
    }
  }
}
