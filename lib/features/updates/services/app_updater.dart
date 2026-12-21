/// The in-app updater as one object: check the newest release, download the
/// Windows bundle into the Downloads folder, and open a page or folder.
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
import 'update_service.dart';

class AppUpdater {
  AppUpdater({
    UpdateService? service,
    ReleaseDownloader? downloader,
    ExternalOpener? opener,
    Future<Directory> Function()? downloadDirectory,
    bool? canDownload,
  })  : _service = service ?? UpdateService(),
        _downloader = downloader ?? HttpReleaseDownloader(),
        _opener = opener ?? SystemExternalOpener(),
        _downloadDirectory = downloadDirectory ?? _defaultDownloadDirectory,
        canDownload = canDownload ?? Platform.isWindows;

  final UpdateService _service;
  final ReleaseDownloader _downloader;
  final ExternalOpener _opener;
  final Future<Directory> Function() _downloadDirectory;

  /// Whether this build can save the Windows bundle in-app. The published
  /// update asset is the Windows ZIP, so other platforms get the release page
  /// instead of a file they cannot run.
  final bool canDownload;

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

  Future<bool> openUrl(Uri uri) => _opener.openUrl(uri);

  Future<bool> openFolder(String path) => _opener.openFolder(path);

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
