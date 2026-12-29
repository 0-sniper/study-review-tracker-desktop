/// The in-app updater as one object: check the newest release, download the
/// Windows bundle into the Downloads folder, apply it over the installation,
/// and open a page or folder.
///
/// Every part is replaceable so the dialog and the menu can be tested without
/// a network, a browser or a file system outside the test's temporary folder.
library;

import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../../core/logging/app_logger.dart';
import '../../../core/platform/external_opener.dart';
import '../models/app_release.dart';
import 'release_downloader.dart';
import 'update_applier.dart';
import 'update_service.dart';

class AppUpdater {
  AppUpdater({
    UpdateService? service,
    ReleaseDownloader? downloader,
    UpdateApplier? applier,
    ExternalOpener? opener,
    Future<Directory> Function()? downloadDirectory,
    Future<Directory> Function()? installDirectory,
    bool? canDownload,
    bool? canApply,
    bool? isWindowsPlatform,
    Future<void> Function()? exitApp,
  })  : _service = service ?? UpdateService(),
        _downloader = downloader ?? HttpReleaseDownloader(),
        _applier = applier ?? const ZipUpdateApplier(),
        _opener = opener ?? SystemExternalOpener(),
        _downloadDirectory = downloadDirectory ?? _defaultDownloadDirectory,
        _installDirectory = installDirectory ?? _defaultInstallDirectory,
        _isWindows = isWindowsPlatform ?? Platform.isWindows,
        canDownload = canDownload ?? isWindowsPlatform ?? Platform.isWindows,
        canApply = canApply ?? isWindowsPlatform ?? Platform.isWindows,
        exitApp = exitApp ?? _exitApp;

  final UpdateService _service;
  final ReleaseDownloader _downloader;
  final UpdateApplier _applier;
  final ExternalOpener _opener;
  final Future<Directory> Function() _downloadDirectory;
  final Future<Directory> Function() _installDirectory;
  final bool _isWindows;

  /// Whether this build can save the Windows bundle in-app. The published
  /// update asset is the Windows ZIP, so other platforms get the release page
  /// instead of a file they cannot run.
  final bool canDownload;

  /// Whether this build can apply the downloaded bundle over its installation.
  final bool canApply;

  /// Closes the app after a deferred apply handed the swap to the Windows
  /// helper. Replaceable so widget tests never end their own process.
  final Future<void> Function() exitApp;

  Future<UpdateCheckResult> check() => _service.check();

  /// Downloads [asset] into the download folder and returns the saved file.
  Future<File> download(
    AppReleaseAsset asset, {
    DownloadProgress? onProgress,
    bool Function()? isCancelled,
  }) async {
    final directory = await _downloadDirectory();
    return _downloader.download(
      asset,
      directory: directory,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
  }

  /// Applies the downloaded bundle in [archive] over the installation.
  ///
  /// Without [installDirectory] the folder of the running executable is the
  /// target. On Windows that folder is locked by the running app, so the
  /// bundle is staged and a helper waits for this process to exit before
  /// swapping the folders and starting the new build.
  Future<UpdateApplyResult> applyUpdate(
    File archive, {
    Directory? installDirectory,
  }) async {
    final target = (installDirectory ?? await _installDirectory()).absolute;
    final running = File(Platform.resolvedExecutable).parent.absolute;
    if (_isWindows && _samePath(target.path, running.path)) {
      return _applier.applyAfterExit(archive, target, processId: pid);
    }
    return _applier.apply(archive, target);
  }

  /// Repairs what an interrupted apply left beside the installation folder.
  ///
  /// Called at app startup so a crash or power loss in the middle of an update
  /// never leaves the app half-installed: the complete old backup or new
  /// staging folder is restored into place and every leftover is removed
  /// before any window or database opens.
  Future<UpdateRecoveryResult> recoverInterruptedUpdate({
    Directory? installDirectory,
  }) async {
    final target = (installDirectory ?? await _installDirectory()).absolute;
    return _applier.recoverInterruptedApply(target);
  }

  Future<bool> openUrl(Uri uri) => _opener.openUrl(uri);

  Future<bool> openFolder(String path) => _opener.openFolder(path);

  static bool _samePath(String left, String right) {
    String normalize(String path) {
      var text = path.replaceAll(r'\', '/');
      while (text.length > 1 && text.endsWith('/')) {
        text = text.substring(0, text.length - 1);
      }
      return Platform.isWindows ? text.toLowerCase() : text;
    }

    return normalize(left) == normalize(right);
  }

  static Future<void> _exitApp() async {
    exit(0);
  }

  static Future<Directory> _defaultInstallDirectory() async =>
      File(Platform.resolvedExecutable).parent;

  static Future<Directory> _defaultDownloadDirectory() async {
    try {
      final downloads = await getDownloadsDirectory();
      if (downloads != null) return downloads;
      final documents = await getApplicationDocumentsDirectory();
      return Directory('${documents.path}${Platform.pathSeparator}updates');
    } catch (error) {
      AppLogger.instance.warning(
        'Reading the download folder failed',
        error: error,
      );
      return Directory(
        '${Directory.systemTemp.path}${Platform.pathSeparator}'
        'study_review_tracker_updates',
      );
    }
  }
}
