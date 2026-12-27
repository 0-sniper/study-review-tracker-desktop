/// Downloads a release asset into a local folder and verifies it before
/// keeping it.
///
/// The download streams straight to a `.part` file beside the target, reports
/// progress, checks the declared size and the SHA-256 digest when GitHub
/// publishes one, and only then renames it into place. Before writing anything
/// it checks that the disk has room for the remaining bytes, and a dropped
/// connection resumes from the bytes already written with an HTTP `Range`
/// request instead of starting over. A cancelled or failed download leaves no
/// partial file behind. It never overwrites files outside the chosen folder:
/// the asset name is reduced to a safe base name.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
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

const String _diskFullMessage =
    'فضای کافی روی دیسک برای دریافت نسخهٔ جدید وجود ندارد. فضای دیسک را آزاد '
    'کن و دوباره تلاش کن.';

const String _permissionMessage =
    'اجازهٔ نوشتن در پوشهٔ دانلود وجود ندارد. دسترسی پوشه را بررسی کن و دوباره '
    'تلاش کن.';

const String _sizeMismatchMessage =
    'حجم فایل دریافت‌شده با نسخهٔ رسمی یکسان نیست.';

const String _digestMismatchMessage =
    'رونوشت فایل دریافت‌شده با نسخهٔ رسمی یکسان نیست.';

const String _interruptedMessage =
    'ارتباط با سرور دریافت قطع شد. دوباره تلاش کن.';

const String _genericMessage =
    'دریافت نسخهٔ جدید ناموفق بود. اتصال اینترنت را بررسی کن.';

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
  HttpReleaseDownloader({
    this.timeout = const Duration(seconds: 30),
    this.maxAttempts = 3,
    this.retryDelay = const Duration(milliseconds: 300),
    Future<int?> Function(String directoryPath)? freeSpaceBytes,
    Future<RandomAccessFile> Function(File part, FileMode mode)? openPart,
    Future<void> Function(RandomAccessFile file, List<int> chunk)? writeChunk,
  })  : _freeSpaceBytes = freeSpaceBytes ?? availableDiskBytes,
        _openPart = openPart ?? ((part, mode) => part.open(mode: mode)),
        _writeChunk = writeChunk ??
            ((file, chunk) async {
              await file.writeFrom(chunk);
            });

  /// How long one connect/read wait may stay silent before the attempt fails.
  final Duration timeout;

  /// How many HTTP requests one download may use: the first one plus retries
  /// that resume a dropped stream from the bytes already on disk.
  final int maxAttempts;

  /// How long to wait before a resume request.
  final Duration retryDelay;

  /// Free bytes on the disk that holds a folder, or null when unknown. Tests
  /// replace it to simulate a full disk; the default asks the operating system.
  final Future<int?> Function(String directoryPath) _freeSpaceBytes;

  /// Opens the `.part` file. Tests replace it to inject a write failure.
  final Future<RandomAccessFile> Function(File part, FileMode mode) _openPart;

  /// Writes one received chunk to the `.part` file. Tests replace it to inject
  /// a mid-download write failure.
  final Future<void> Function(RandomAccessFile file, List<int> chunk)
      _writeChunk;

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
    final fileName = safeAssetFileName(asset.name);
    final target = File('${directory.path}${Platform.pathSeparator}$fileName');
    final part = File('${target.path}.part');
    final client = HttpClient()..connectionTimeout = timeout;
    final attempts = maxAttempts < 1 ? 1 : maxAttempts;
    try {
      await _ensureDirectory(directory);
      // A `.part` left by an earlier run may belong to another release with
      // the same file name, so it is never trusted; only bytes written in this
      // call are resumed after a dropped connection.
      if (await part.exists()) await part.delete();

      final initialSize = asset.size;
      int? checkedNeed;
      if (initialSize != null && initialSize > 0) {
        checkedNeed = initialSize;
        await _checkFreeSpace(directory.path, checkedNeed);
      }

      var attempt = 0;
      var freshRetried = false;
      while (true) {
        if (isCancelled?.call() ?? false) {
          throw const UpdateDownloadCancelled();
        }
        attempt++;
        final existing = await _partLength(part);
        final request = await client.getUrl(asset.downloadUrl).timeout(timeout);
        request.headers.set(
          HttpHeaders.userAgentHeader,
          'StudyReviewTracker/${AppConfig.installedVersion}',
        );
        if (existing > 0) {
          request.headers.set(HttpHeaders.rangeHeader, 'bytes=$existing-');
        }
        final response = await request.close().timeout(timeout);
        final status = response.statusCode;
        var start = existing;
        int? expectedTotal = initialSize;
        if (existing > 0 && status == HttpStatus.partialContent) {
          final range = _parseContentRange(
            response.headers.value(HttpHeaders.contentRangeHeader),
          );
          if (range == null ||
              range.start != existing ||
              (range.total != null &&
                  initialSize != null &&
                  range.total != initialSize)) {
            await _cancelResponse(response);
            await _discard(part);
            if (attempt < attempts) continue;
            throw const UpdateDownloadException(
              'ادامهٔ دریافت قبلی معتبر نبود. دوباره تلاش کن.',
            );
          }
          expectedTotal = range.total ?? (range.end + 1);
        } else if (status == HttpStatus.ok) {
          start = 0;
          if (existing > 0) await _discard(part);
          expectedTotal = initialSize ??
              (response.contentLength > 0 ? response.contentLength : null);
        } else if (status == HttpStatus.partialContent) {
          await _cancelResponse(response);
          throw const UpdateDownloadException(
            'پاسخ سرور دریافت معتبر نبود. دوباره تلاش کن.',
          );
        } else if (status == HttpStatus.requestedRangeNotSatisfiable &&
            existing > 0) {
          await _cancelResponse(response);
          await _discard(part);
          if (attempt < attempts) continue;
          throw const UpdateDownloadException(_genericMessage);
        } else if (status != HttpStatus.ok) {
          await _cancelResponse(response);
          throw UpdateDownloadException(
            'سرور دریافت با خطای $status پاسخ داد.',
          );
        }

        final needed = expectedTotal == null ? null : expectedTotal - start;
        if (needed != checkedNeed) {
          checkedNeed = needed;
          await _checkFreeSpace(directory.path, needed);
        }

        final resume = existing > 0 && status == HttpStatus.partialContent;
        // RandomAccessFile is awaited directly: every permission or disk
        // error from the OS reaches this try block, with no background
        // sink future that could fail while the network stream is awaited.
        RandomAccessFile? file;
        var received = start;
        final progressTotal = initialSize ?? expectedTotal;
        var connectionFailed = false;
        try {
          file = await _openPart(
            part,
            resume ? FileMode.append : FileMode.write,
          );
          onProgress?.call(received, progressTotal);
          await for (final chunk in response.timeout(timeout)) {
            if (isCancelled?.call() ?? false) {
              throw const UpdateDownloadCancelled();
            }
            await _writeChunk(file, chunk);
            received += chunk.length;
            onProgress?.call(received, progressTotal);
          }
          await file.flush();
          await file.close();
          file = null;
        } on UpdateDownloadCancelled {
          rethrow;
        } on FileSystemException catch (error) {
          await _closeFileQuietly(file);
          file = null;
          throw _writeFailure(error);
        } on TimeoutException {
          await _closeFileQuietly(file);
          file = null;
          connectionFailed = true;
        } on SocketException {
          await _closeFileQuietly(file);
          file = null;
          connectionFailed = true;
        } on HttpException {
          await _closeFileQuietly(file);
          file = null;
          connectionFailed = true;
        } finally {
          // A cancel or any other error must release the handle before the
          // partial file can be deleted: Windows refuses to delete an open
          // file (the Linux job could not see this).
          if (file != null) {
            await _closeFileQuietly(file);
            file = null;
          }
        }

        if (isCancelled?.call() ?? false) {
          throw const UpdateDownloadCancelled();
        }
        if (connectionFailed) {
          if (attempt < attempts) {
            await Future<void>.delayed(retryDelay);
            continue;
          }
          throw const UpdateDownloadException(_interruptedMessage);
        }

        // The response ended without an error but before its declared end.
        // The bytes on disk are kept and the next request resumes from them.
        if (expectedTotal != null &&
            received < expectedTotal &&
            attempt < attempts) {
          await Future<void>.delayed(retryDelay);
          continue;
        }

        if (initialSize != null && initialSize > 0 && received != initialSize) {
          if (existing > 0 && !freshRetried) {
            freshRetried = true;
            await _discard(part);
            if (attempt < attempts) continue;
          }
          throw const UpdateDownloadException(_sizeMismatchMessage);
        }
        if (expectedTotal != null && received != expectedTotal) {
          throw const UpdateDownloadException(_sizeMismatchMessage);
        }

        final expectedDigest = asset.sha256;
        if (expectedDigest != null && expectedDigest.isNotEmpty) {
          final matches = await _digestMatches(part, expectedDigest);
          if (!matches) {
            if (existing > 0 && !freshRetried) {
              freshRetried = true;
              await _discard(part);
              if (attempt < attempts) continue;
            }
            throw const UpdateDownloadException(_digestMismatchMessage);
          }
        }
        if (isCancelled?.call() ?? false) {
          throw const UpdateDownloadCancelled();
        }
        if (await target.exists()) await target.delete();
        await part.rename(target.path);
        return target;
      }
    } on UpdateDownloadCancelled {
      await _discard(part);
      rethrow;
    } on UpdateDownloadException {
      await _discard(part);
      rethrow;
    } on TimeoutException {
      await _discard(part);
      throw const UpdateDownloadException(_interruptedMessage);
    } on FileSystemException catch (error) {
      await _discard(part);
      throw _writeFailure(error);
    } catch (error) {
      await _discard(part);
      AppLogger.instance.warning('Update download failed', error: error);
      throw const UpdateDownloadException(_genericMessage);
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _ensureDirectory(Directory directory) async {
    if (!await directory.exists()) await directory.create(recursive: true);
  }

  Future<int> _partLength(File part) async {
    if (!await part.exists()) return 0;
    return part.length();
  }

  Future<void> _checkFreeSpace(String directoryPath, int? needed) async {
    if (needed == null || needed <= 0) return;
    int? free;
    try {
      free = await _freeSpaceBytes(directoryPath);
    } catch (_) {
      free = null;
    }
    if (free == null) return;
    if (free < needed) {
      throw const UpdateDownloadException(_diskFullMessage);
    }
  }

  Future<bool> _digestMatches(File part, String expected) async {
    final digest = await sha256.bind(part.openRead()).first;
    return digest.toString() == expected.toLowerCase();
  }

  Future<void> _cancelResponse(HttpClientResponse response) async {
    try {
      await response.listen(null).cancel();
    } catch (_) {
      // The response is being thrown away; nothing is left to read.
    }
  }

  Future<void> _closeFileQuietly(RandomAccessFile? file) async {
    try {
      await file?.close();
    } catch (_) {
      // Closing the handle of an aborted download has nothing left to save.
    }
  }

  /// Maps a failed write during download to a clear Persian sentence.
  UpdateDownloadException _writeFailure(Object error) {
    if (error is FileSystemException) {
      final code = error.osError?.errorCode;
      // ENOSPC (Linux/macOS), ERROR_DISK_FULL and ERROR_HANDLE_DISK_FULL
      // (Windows).
      if (code == 28 || code == 112 || code == 39) {
        return const UpdateDownloadException(_diskFullMessage);
      }
      // EACCES/EPERM/EROFS (Linux/macOS), ERROR_ACCESS_DENIED (Windows).
      if (code == 13 || code == 1 || code == 30 || code == 5) {
        return const UpdateDownloadException(_permissionMessage);
      }
    }
    return const UpdateDownloadException(
      'ذخیرهٔ فایل نسخهٔ جدید ناموفق بود. دسترسی پوشهٔ دانلود و فضای دیسک را '
      'بررسی کن.',
    );
  }

  Future<void> _discard(File part) async {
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

class _ContentRange {
  const _ContentRange(this.start, this.end, this.total);

  final int start;
  final int end;
  final int? total;
}

_ContentRange? _parseContentRange(String? header) {
  if (header == null) return null;
  final match =
      RegExp(r'^bytes\s+(\d+)-(\d+)/(\d+|\*)$').firstMatch(header.trim());
  if (match == null) return null;
  final start = int.tryParse(match.group(1)!);
  final end = int.tryParse(match.group(2)!);
  if (start == null || end == null || end < start) return null;
  final totalText = match.group(3)!;
  final total = totalText == '*' ? null : int.tryParse(totalText);
  if (totalText != '*' && total == null) return null;
  return _ContentRange(start, end, total);
}

/// Free bytes available to this process on the disk that holds [path], or null
/// when the value cannot be read. Used to refuse a download that cannot fit
/// before any bytes are requested.
Future<int?> availableDiskBytes(String path) async {
  try {
    if (Platform.isWindows) return _windowsFreeBytes(path);
    final result = Process.runSync('df', <String>['-Pk', path]);
    if (result.exitCode != 0) return null;
    final lines = const LineSplitter()
        .convert(result.stdout.toString())
        .where((line) => line.trim().isNotEmpty)
        .toList();
    if (lines.length < 2) return null;
    final columns = lines.last.trim().split(RegExp(r'\s+'));
    if (columns.length < 4) return null;
    final kilobytes = int.tryParse(columns[3]);
    if (kilobytes == null || kilobytes < 0) return null;
    return kilobytes * 1024;
  } catch (_) {
    return null;
  }
}

typedef _GetDiskFreeSpaceExWNative = Int32 Function(
  Pointer<Utf16> directoryName,
  Pointer<Uint64> freeBytesAvailable,
  Pointer<Uint64> totalBytes,
  Pointer<Uint64> totalFreeBytes,
);

typedef _GetDiskFreeSpaceExWDart = int Function(
  Pointer<Utf16> directoryName,
  Pointer<Uint64> freeBytesAvailable,
  Pointer<Uint64> totalBytes,
  Pointer<Uint64> totalFreeBytes,
);

int? _windowsFreeBytes(String path) {
  try {
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final getFree = kernel32
        .lookupFunction<_GetDiskFreeSpaceExWNative, _GetDiskFreeSpaceExWDart>(
      'GetDiskFreeSpaceExW',
    );
    final directory = path.toNativeUtf16();
    final free = calloc<Uint64>();
    final total = calloc<Uint64>();
    final totalFree = calloc<Uint64>();
    try {
      final ok = getFree(directory, free, total, totalFree);
      if (ok == 0) return null;
      return free.value;
    } finally {
      calloc.free(directory);
      calloc.free(free);
      calloc.free(total);
      calloc.free(totalFree);
    }
  } catch (_) {
    return null;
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
