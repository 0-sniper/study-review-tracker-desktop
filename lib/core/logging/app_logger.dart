/// A small rotating file log plus global error handlers.
///
/// Every diagnostic in this app used to be `debugPrint`, which goes nowhere on
/// a released desktop build - when a user reported "sync did nothing" there was
/// no artifact to inspect. This writes the same messages to
/// `<application support>/logs/app.log`, rotating to `app.1.log` once the file
/// passes [_maxBytes], and keeps `debugPrint` behaviour in debug mode.
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

enum LogLevel { debug, info, warning, error }

class AppLogger {
  AppLogger._();

  static final AppLogger instance = AppLogger._();

  static const int _maxBytes = 2 * 1024 * 1024;
  static const String _fileName = 'app.log';

  File? _file;
  bool _initializing = false;

  /// Buffered while the log file is being resolved, so messages emitted during
  /// startup are not lost.
  final List<String> _pending = [];

  /// Path of the current log file, for the diagnostics action in the UI.
  String? get logFilePath => _file?.path;

  Future<void> initialize() async {
    if (_file != null || _initializing) return;
    _initializing = true;
    try {
      final supportDir = await getApplicationSupportDirectory();
      final logDir = Directory(p.join(supportDir.path, 'logs'));
      if (!await logDir.exists()) await logDir.create(recursive: true);
      final file = File(p.join(logDir.path, _fileName));
      if (!await file.exists()) await file.create(recursive: true);
      _file = file;
      if (_pending.isNotEmpty) {
        await file.writeAsString(
          _pending.join(),
          mode: FileMode.append,
          flush: true,
        );
        _pending.clear();
      }
    } catch (e) {
      // A log that cannot be opened must never stop the app from starting.
      debugPrint('Logging unavailable: $e');
    } finally {
      _initializing = false;
    }
  }

  void log(
    LogLevel level,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) {
    final timestamp = DateTime.now().toUtc().toIso8601String();
    final buffer = StringBuffer(
      '$timestamp [${level.name.toUpperCase()}] $message',
    );
    if (error != null) buffer.write(' | $error');
    if (stackTrace != null) buffer.write('\n$stackTrace');
    buffer.writeln();
    final line = buffer.toString();

    if (kDebugMode) debugPrint(line.trimRight());

    final file = _file;
    if (file == null) {
      // Bounded so a failure before initialize() cannot grow without limit.
      if (_pending.length < 200) _pending.add(line);
      return;
    }
    unawaited(_append(file, line));
  }

  void debug(String message) => log(LogLevel.debug, message);
  void info(String message) => log(LogLevel.info, message);
  void warning(String message, {Object? error}) =>
      log(LogLevel.warning, message, error: error);
  void error(String message, {Object? error, StackTrace? stackTrace}) =>
      log(LogLevel.error, message, error: error, stackTrace: stackTrace);

  Future<void> _append(File file, String line) async {
    try {
      await file.writeAsString(line, mode: FileMode.append, flush: false);
      await _rotateIfNeeded(file);
    } catch (e) {
      debugPrint('Log write failed: $e');
    }
  }

  Future<void> _rotateIfNeeded(File file) async {
    final length = await file.length();
    if (length < _maxBytes) return;
    final rotated = File(p.join(file.parent.path, 'app.1.log'));
    if (await rotated.exists()) await rotated.delete();
    await file.rename(rotated.path);
    _file = await File(file.path).create();
  }

  /// Installs framework and platform error handlers. Call once from `main`,
  /// after `WidgetsFlutterBinding.ensureInitialized()`.
  static void installGlobalHandlers() {
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      instance.error(
        'Uncaught Flutter error: ${details.exceptionAsString()}',
        error: details.exception,
        stackTrace: details.stack,
      );
      previous?.call(details);
    };
    PlatformDispatcher.instance.onError = (error, stackTrace) {
      instance.error(
        'Uncaught platform error',
        error: error,
        stackTrace: stackTrace,
      );
      return true;
    };
  }
}
