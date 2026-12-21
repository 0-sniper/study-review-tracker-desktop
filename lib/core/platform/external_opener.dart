/// Opens a web page or a folder with the platform's own handler.
///
/// Behind [ExternalOpener] so the update dialog can be tested without starting
/// a browser, and so the command line is built in one place: the URL is passed
/// as an argument to the system opener, never through a shell string.
library;

import 'dart:io';

import '../logging/app_logger.dart';

abstract interface class ExternalOpener {
  /// Opens [uri] in the default browser. Only HTTPS addresses are accepted.
  Future<bool> openUrl(Uri uri);

  /// Shows [path] in the file manager.
  Future<bool> openFolder(String path);
}

class SystemExternalOpener implements ExternalOpener {
  SystemExternalOpener({
    Future<bool> Function(String executable, List<String> arguments)?
        startDetached,
  }) : _start = startDetached ?? _defaultStart;

  final Future<bool> Function(String executable, List<String> arguments) _start;

  static Future<bool> _defaultStart(
    String executable,
    List<String> arguments,
  ) async {
    try {
      await Process.start(
        executable,
        arguments,
        mode: ProcessStartMode.detached,
      );
      return true;
    } catch (error) {
      AppLogger.instance.warning(
        'Starting $executable failed',
        error: error,
      );
      return false;
    }
  }

  @override
  Future<bool> openUrl(Uri uri) async {
    if (uri.scheme != 'https' || uri.host.isEmpty) return false;
    final target = uri.toString();
    if (Platform.isWindows) {
      return _start('rundll32', ['url.dll,FileProtocolHandler', target]);
    }
    if (Platform.isMacOS) return _start('open', [target]);
    if (Platform.isLinux) return _start('xdg-open', [target]);
    return false;
  }

  @override
  Future<bool> openFolder(String path) async {
    if (path.trim().isEmpty) return false;
    if (Platform.isWindows) return _start('explorer.exe', [path]);
    if (Platform.isMacOS) return _start('open', [path]);
    if (Platform.isLinux) return _start('xdg-open', [path]);
    return false;
  }
}
