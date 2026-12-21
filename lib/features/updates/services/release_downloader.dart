/// Downloads a release asset into a local folder and verifies it before
/// keeping it.
///
/// The download streams straight to a `.part` file beside the target, reports
/// progress, checks the declared size and the SHA-256 digest when GitHub
/// publishes one, and only then renames it into place. A cancelled or failed
/// download leaves no partial file behind. It never overwrites files outside
/// the chosen folder: the asset name is reduced to a safe base name.
library;

import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../../core/config/app_config.dart';
import '../../../core/logging/app_logger.dart';
import '../models/app_release.dart';

/// Called as bytes arrive. [total] is the declared size in bytes, or null when
/// neither the asset nor the response states one.
typedef DownloadProgress = void Function(int received, int? total);

/// A download failure with a Persian sentence the dialog can show as is.
class UpdateDownloadException implements Exception {
  const UpdateDownloadException(this.message);

  final String message;

  @override
  String toString() => 'UpdateDownloadException: $message';
}

/// Thrown when the user cancels the download. The partial file is removed
/// before this reaches the dialog.
class UpdateDownloadCancelled implements Exception {
  const UpdateDownloadCancelled();
}

abstract interface class ReleaseDownloader {
  /// Downloads [asset] into [directory] and returns the saved file.
  ///
  /// [isCancelled] is checked between chunks; when it turns true the download
  /// stops with [UpdateDownloadCancelled].
  Future<File> download(
    AppReleaseAsset asset, {
    required Directory directory,
    DownloadProgress? onProgress,
    bool Function()? isCancelled,
  });
}

/// Real downloader over `dart:io`'s [HttpClient].
class HttpReleaseDownloader implements ReleaseDownloader {
  HttpReleaseDownloader({this.timeout = const Duration(seconds: 30)});

  /// How long one connect/read wait may stay silent before the download fails.
  final Duration timeout;

  @override
  Future<File> download(
    AppReleaseAsset asset, {
    required Directory directory,
    DownloadProgress? onProgress,
    bool Function()? isCancelled,
  }) async {
    if (!isAllowedAssetUri(asset.downloadUrl)) {
      throw const UpdateDownloadException(
        'نشانی دریافت نسخهٔ جدید معتبر نیست.',
      );
    }
    if (!await directory.exists()) await directory.create(recursive: true);
    final fileName = safeAssetFileName(asset.name);
    final target = File('${directory.path}${Platform.pathSeparator}$fileName');
    final part = File('${target.path}.part');

    final client = HttpClient()..connectionTimeout = timeout;
    IOSink? sink;
    try {
      final request = await client.getUrl(asset.downloadUrl).timeout(timeout);
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'StudyReviewTracker/${AppConfig.installedVersion}',
      );
      final response = await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.ok) {
        throw UpdateDownloadException(
          'سرور دریافت با خطای ${response.statusCode} پاسخ داد.',
        );
      }
      if (await part.exists()) await part.delete();
      sink = part.openWrite();
      final collector = _DigestCollector();
      final digestInput = sha256.startChunkedConversion(collector);
      final declaredTotal = asset.size ??
          (response.contentLength > 0 ? response.contentLength : null);
      var received = 0;
      await for (final chunk in response.timeout(timeout)) {
        if (isCancelled?.call() ?? false) {
          throw const UpdateDownloadCancelled();
        }
        sink.add(chunk);
        digestInput.add(chunk);
        received += chunk.length;
        onProgress?.call(received, declaredTotal);
      }
      digestInput.close();
      await sink.flush();
      await sink.close();
      sink = null;

      if (asset.size != null && asset.size! > 0 && received != asset.size) {
        throw const UpdateDownloadException(
          'حجم فایل دریافت‌شده با نسخهٔ رسمی یکسان نیست.',
        );
      }
      final expected = asset.sha256;
      final actual = collector.value?.toString();
      if (expected != null &&
          expected.isNotEmpty &&
          actual != expected.toLowerCase()) {
        throw const UpdateDownloadException(
          'رونوشت فایل دریافت‌شده با نسخهٔ رسمی یکسان نیست.',
        );
      }
      if (isCancelled?.call() ?? false) {
        throw const UpdateDownloadCancelled();
      }
      if (await target.exists()) await target.delete();
      await part.rename(target.path);
      return target;
    } on UpdateDownloadCancelled {
      await _discard(sink, part);
      rethrow;
    } on UpdateDownloadException {
      await _discard(sink, part);
      rethrow;
    } on TimeoutException {
      await _discard(sink, part);
      throw const UpdateDownloadException(
        'ارتباط با سرور دریافت قطع شد. دوباره تلاش کن.',
      );
    } catch (error) {
      await _discard(sink, part);
      AppLogger.instance.warning('Update download failed', error: error);
      throw const UpdateDownloadException(
        'دریافت نسخهٔ جدید ناموفق بود. اتصال اینترنت را بررسی کن.',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _discard(IOSink? sink, File part) async {
    try {
      await sink?.close();
    } catch (_) {
      // Closing the handle of an aborted download has nothing left to save.
    }
    try {
      if (await part.exists()) await part.delete();
    } catch (error) {
      AppLogger.instance.warning(
        'Removing a partial update download failed',
        error: error,
      );
    }
  }
}

/// Reduces a release asset name to a single safe file name inside the target
/// folder: no directory parts, no `..`, only letters, digits, dot, dash and
/// underscore. Falls back to the known Windows bundle name.
String safeAssetFileName(String name) {
  final base = name.replaceAll(r'\', '/').split('/').last.trim();
  final cleaned = base.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  if (cleaned.isEmpty || RegExp(r'^\.+$').hasMatch(cleaned)) {
    return AppRelease.windowsZipName;
  }
  return cleaned;
}

/// Collects the one [Digest] a chunked SHA-256 conversion produces on close.
class _DigestCollector implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
