import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/config/app_config.dart';
import 'package:study_review_tracker/core/platform/external_opener.dart';
import 'package:study_review_tracker/features/updates/models/app_release.dart';
import 'package:study_review_tracker/features/updates/services/app_updater.dart';
import 'package:study_review_tracker/features/updates/services/release_downloader.dart';
import 'package:study_review_tracker/features/updates/services/update_applier.dart';
import 'package:study_review_tracker/features/updates/services/update_service.dart';

class _StubFeed implements ReleaseFeed {
  _StubFeed(this.response);

  Map<String, dynamic>? response;
  Object? error;
  int calls = 0;

  @override
  Future<Map<String, dynamic>?> latestRelease() async {
    calls++;
    if (error != null) throw error!;
    return response;
  }
}

Map<String, dynamic> releaseJson({
  String tag = 'v1.5.32-52-abc1234',
  String? name = 'Study Review Tracker v1.5.32',
  Object? body = '  اصلاح خطاها و بهبود سرعت  ',
  String? page =
      'https://github.com/0-sniper/study-review-tracker-desktop/releases/tag/v1.5.32-52-abc1234',
  List<Object?>? assets,
  Object? digest,
}) {
  return <String, dynamic>{
    'tag_name': tag,
    'name': name,
    'body': body,
    'html_url': page,
    'assets': assets ??
        <Object?>[
          <String, dynamic>{
            'name': AppRelease.windowsZipName,
            'browser_download_url':
                'https://github.com/0-sniper/study-review-tracker-desktop/releases/download/$tag/${AppRelease.windowsZipName}',
            'size': 13000000,
            'digest': digest ?? 'sha256:${'a' * 64}',
          },
        ],
  };
}

void main() {
  group('AppRelease parsing', () {
    test('reads the tag, title, notes, page and Windows asset', () {
      final release = AppRelease.fromGitHubJson(releaseJson());
      expect(release, isNotNull);
      expect(release!.tagName, 'v1.5.32-52-abc1234');
      expect(release.title, 'Study Review Tracker v1.5.32');
      expect(release.notes, 'اصلاح خطاها و بهبود سرعت');
      expect(release.pageUri.path, contains('/releases/tag/'));
      expect(release.assets, hasLength(1));
      final asset = release.windowsZip!;
      expect(asset.name, AppRelease.windowsZipName);
      expect(asset.size, 13000000);
      expect(asset.sha256, 'a' * 64);
    });

    test('refuses a release with no tag or a non-GitHub page', () {
      expect(AppRelease.fromGitHubJson(releaseJson(tag: '  ')), isNull);
      expect(
        AppRelease.fromGitHubJson(releaseJson(page: 'http://example.com/x')),
        isNull,
      );
      expect(
        AppRelease.fromGitHubJson(
          releaseJson(page: 'https://github.com.evil.example/x'),
        ),
        isNull,
      );
    });

    test('missing notes and title fall back instead of failing', () {
      final release = AppRelease.fromGitHubJson(
        releaseJson(name: null, body: null),
      );
      expect(release, isNotNull);
      expect(release!.title, 'v1.5.32-52-abc1234');
      expect(release.notes, isEmpty);
    });

    test('long notes are cut at the bound with an ellipsis', () {
      final long = 'الف' * (AppRelease.maxNotesCharacters);
      final release = AppRelease.fromGitHubJson(releaseJson(body: long))!;
      expect(
        release.notes.length,
        lessThanOrEqualTo(AppRelease.maxNotesCharacters + 1),
      );
      expect(release.notes, endsWith('…'));
    });

    test('only GitHub asset URLs are kept and a malformed digest is ignored',
        () {
      final release = AppRelease.fromGitHubJson(
        releaseJson(
          digest: 'md5:abc',
          assets: <Object?>[
            <String, dynamic>{
              'name': 'evil.zip',
              'browser_download_url': 'https://example.com/evil.zip',
              'size': 10,
            },
            <String, dynamic>{
              'name': 'StudyReviewTracker-Linux.tar.gz',
              'browser_download_url':
                  'https://github.com/0-sniper/x/releases/download/v1/a.tar.gz',
              'size': 10,
            },
            <String, dynamic>{
              'name': 'custom-windows-build.zip',
              'browser_download_url':
                  'https://github.com/0-sniper/x/releases/download/v1/b.zip',
              'size': 10,
              'digest': 'md5:abc',
            },
          ],
        ),
      )!;
      expect(release.assets.map((a) => a.name), [
        'StudyReviewTracker-Linux.tar.gz',
        'custom-windows-build.zip',
      ]);
      expect(release.assets.every((a) => a.sha256 == null), isTrue);
      expect(release.windowsZip?.name, 'custom-windows-build.zip');
    });
  });

  group('UpdateService check', () {
    test('an installed version older than the release is a new update',
        () async {
      final service = UpdateService(
        feed: _StubFeed(releaseJson()),
        installedVersion: '1.5.31+51',
      );
      final result = await service.check();
      expect(result.availability, UpdateAvailability.updateAvailable);
      expect(result.release?.tagName, 'v1.5.32-52-abc1234');
      expect(result.installedVersion, '1.5.31+51');
    });

    test('the same build number or a newer local build is up to date',
        () async {
      final same = UpdateService(
        feed: _StubFeed(releaseJson(tag: 'v1.5.31-51-f341039')),
        installedVersion: '1.5.31+51',
      );
      expect((await same.check()).availability, UpdateAvailability.upToDate);

      final ahead = UpdateService(
        feed: _StubFeed(releaseJson(tag: 'v1.5.31-51-f341039')),
        installedVersion: '1.6.0+52',
      );
      expect((await ahead.check()).availability, UpdateAvailability.upToDate);
    });

    test('a missing, throwing or unreadable feed is unavailable, not an error',
        () async {
      final missing = UpdateService(
        feed: _StubFeed(null),
        installedVersion: '1.5.31+51',
      );
      expect(
        (await missing.check()).availability,
        UpdateAvailability.unavailable,
      );
      expect((await missing.check()).release, isNull);

      final offline = UpdateService(
        feed: _StubFeed(null)..error = const SocketException('offline'),
        installedVersion: '1.5.31+51',
      );
      expect(
        (await offline.check()).availability,
        UpdateAvailability.unavailable,
      );

      final bad = UpdateService(
        feed: _StubFeed(releaseJson(tag: 'not-a-version')),
        installedVersion: '1.5.31+51',
      );
      expect((await bad.check()).availability, UpdateAvailability.unavailable);
    });

    test('the default repository points at the project release API', () {
      expect(
        AppConfig.updateRepository,
        '0-sniper/study-review-tracker-desktop',
      );
      expect(
        AppConfig.latestReleaseUri.toString(),
        'https://api.github.com/repos/'
        '0-sniper/study-review-tracker-desktop/releases/latest',
      );
      expect(
        AppConfig.releasesPageUri.toString(),
        'https://github.com/0-sniper/study-review-tracker-desktop/releases',
      );
    });
  });

  group('GitHubReleaseFeed over HTTP', () {
    late HttpServer server;
    late Future<void> Function(HttpRequest request) handler;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        await handler(request);
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    Uri endpoint() => Uri(
          scheme: 'http',
          host: '127.0.0.1',
          port: server.port,
          path: '/releases/latest',
        );

    test('a 200 JSON body becomes a map', () async {
      handler = (request) async {
        expect(
          request.headers.value(HttpHeaders.acceptHeader),
          'application/vnd.github+json',
        );
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(releaseJson()));
        await request.response.close();
      };
      final feed = GitHubReleaseFeed(endpoint: endpoint());
      final json = await feed.latestRelease();
      expect(json?['tag_name'], 'v1.5.32-52-abc1234');
    });

    test('a 404 (private repository) or bad JSON returns null', () async {
      handler = (request) async {
        request.response.statusCode = HttpStatus.notFound;
        request.response.write('{"message":"Not Found"}');
        await request.response.close();
      };
      final feed = GitHubReleaseFeed(endpoint: endpoint());
      expect(await feed.latestRelease(), isNull);

      handler = (request) async {
        request.response.write('not json');
        await request.response.close();
      };
      expect(await feed.latestRelease(), isNull);
    });

    test('a silent server times out to null', () async {
      handler = (request) async {
        await Future<void>.delayed(const Duration(seconds: 2));
        try {
          await request.response.close();
        } catch (_) {
          // The client already gave up on the timed-out request.
        }
      };
      final feed = GitHubReleaseFeed(
        endpoint: endpoint(),
        timeout: const Duration(milliseconds: 150),
      );
      expect(await feed.latestRelease(), isNull);
    });
  });

  group('HttpReleaseDownloader', () {
    late HttpServer server;
    late List<int> payload;
    late int statusCode;
    late Future<void> Function(HttpRequest request) handler;
    late Directory directory;

    setUp(() async {
      payload = List<int>.generate(5000, (i) => i % 251);
      statusCode = HttpStatus.ok;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        await handler(request);
      });
      directory = await Directory.systemTemp.createTemp('srt_update_test');
    });

    tearDown(() async {
      await server.close(force: true);
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    Uri assetUrl() => Uri(
          scheme: 'http',
          host: '127.0.0.1',
          port: server.port,
          path: '/asset.zip',
        );

    void servePayload({bool slow = false}) {
      handler = (request) async {
        request.response.statusCode = statusCode;
        request.response.headers.contentLength = payload.length;
        if (slow) {
          request.response.add(payload.sublist(0, 1000));
          await request.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 200));
          request.response.add(payload.sublist(1000));
        } else {
          request.response.add(payload);
        }
        await request.response.close();
      };
    }

    test('streams the asset, verifies digest and size, and reports progress',
        () async {
      servePayload();
      final digest = sha256.convert(payload).toString();
      final asset = AppReleaseAsset(
        name: AppRelease.windowsZipName,
        downloadUrl: assetUrl(),
        size: payload.length,
        sha256: digest,
      );
      final progress = <int>[];
      final file = await HttpReleaseDownloader().download(
        asset,
        directory: directory,
        onProgress: (received, total) {
          expect(total, payload.length);
          progress.add(received);
        },
      );
      expect(file.path, endsWith(AppRelease.windowsZipName));
      expect(await file.readAsBytes(), payload);
      expect(progress.last, payload.length);
      expect(
        await File('${file.path}.part').exists(),
        isFalse,
        reason: 'no partial file may stay behind',
      );
    });

    test('a wrong digest or size fails and leaves no file', () async {
      servePayload();
      final badDigest = AppReleaseAsset(
        name: 'update.zip',
        downloadUrl: assetUrl(),
        size: payload.length,
        sha256: 'b' * 64,
      );
      await expectLater(
        HttpReleaseDownloader().download(badDigest, directory: directory),
        throwsA(
          isA<UpdateDownloadException>().having(
            (e) => e.message,
            'message',
            contains('رونوشت'),
          ),
        ),
      );
      expect(await File('${directory.path}/update.zip').exists(), isFalse);
      expect(await File('${directory.path}/update.zip.part').exists(), isFalse);

      final badSize = AppReleaseAsset(
        name: 'update.zip',
        downloadUrl: assetUrl(),
        size: payload.length + 1,
      );
      await expectLater(
        HttpReleaseDownloader().download(badSize, directory: directory),
        throwsA(
          isA<UpdateDownloadException>().having(
            (e) => e.message,
            'message',
            contains('حجم'),
          ),
        ),
      );
      expect(await File('${directory.path}/update.zip').exists(), isFalse);
    });

    test('a cancel stops mid-stream and removes the partial file', () async {
      servePayload(slow: true);
      final asset = AppReleaseAsset(
        name: 'update.zip',
        downloadUrl: assetUrl(),
        size: payload.length,
      );
      var checks = 0;
      await expectLater(
        HttpReleaseDownloader().download(
          asset,
          directory: directory,
          isCancelled: () => ++checks > 1,
        ),
        throwsA(isA<UpdateDownloadCancelled>()),
      );
      expect(await File('${directory.path}/update.zip').exists(), isFalse);
      expect(await File('${directory.path}/update.zip.part').exists(), isFalse);
    });

    test('a non-200 status, unsafe URL or traversal name is handled', () async {
      statusCode = HttpStatus.notFound;
      servePayload();
      await expectLater(
        HttpReleaseDownloader().download(
          AppReleaseAsset(name: 'update.zip', downloadUrl: assetUrl()),
          directory: directory,
        ),
        throwsA(
          isA<UpdateDownloadException>().having(
            (e) => e.message,
            'message',
            contains('404'),
          ),
        ),
      );

      await expectLater(
        HttpReleaseDownloader().download(
          AppReleaseAsset(
            name: 'update.zip',
            downloadUrl: Uri.parse('http://example.com/update.zip'),
          ),
          directory: directory,
        ),
        throwsA(isA<UpdateDownloadException>()),
      );

      statusCode = HttpStatus.ok;
      servePayload();
      final file = await HttpReleaseDownloader().download(
        AppReleaseAsset(name: '../../evil.zip', downloadUrl: assetUrl()),
        directory: directory,
      );
      expect(file.parent.path, directory.path);
      expect(file.path, endsWith('evil.zip'));
      expect(await file.readAsBytes(), payload);
    });

    test('a download that cannot fit is refused before the request', () async {
      var requests = 0;
      handler = (request) async {
        requests++;
        await request.response.close();
      };
      final asset = AppReleaseAsset(
        name: 'update.zip',
        downloadUrl: assetUrl(),
        size: payload.length,
        sha256: sha256.convert(payload).toString(),
      );
      await expectLater(
        HttpReleaseDownloader(
          freeSpaceBytes: (_) async => payload.length - 1,
        ).download(asset, directory: directory),
        throwsA(
          isA<UpdateDownloadException>().having(
            (e) => e.message,
            'message',
            contains('فضای کافی'),
          ),
        ),
      );
      expect(requests, 0, reason: 'no byte is requested when it cannot fit');
      expect(directory.listSync(), isEmpty);

      servePayload();
      final file = await HttpReleaseDownloader(
        freeSpaceBytes: (_) async => payload.length,
      ).download(asset, directory: directory);
      expect(await file.readAsBytes(), payload);
    });

    test('an unknown free-space value does not block the download', () async {
      servePayload();
      final asset = AppReleaseAsset(
        name: 'update.zip',
        downloadUrl: assetUrl(),
        size: payload.length,
        sha256: sha256.convert(payload).toString(),
      );
      final file = await HttpReleaseDownloader(
        freeSpaceBytes: (_) async => null,
      ).download(asset, directory: directory);
      expect(await file.readAsBytes(), payload);
    });

    test('a full-disk OS error during write is mapped and cleaned up',
        () async {
      final asset = AppReleaseAsset(
        name: 'update.zip',
        downloadUrl: assetUrl(),
        size: payload.length,
      );
      for (final code in <int>[28, 112, 39]) {
        servePayload();
        await expectLater(
          HttpReleaseDownloader(
            retryDelay: Duration.zero,
            openPart: (part, mode) => throw FileSystemException(
              'write failed',
              part.path,
              OSError('disk full', code),
            ),
          ).download(asset, directory: directory),
          throwsA(
            isA<UpdateDownloadException>().having(
              (e) => e.message,
              'message',
              contains('فضای کافی'),
            ),
          ),
        );
        expect(directory.listSync(), isEmpty, reason: 'code $code');
      }

      servePayload();
      await expectLater(
        HttpReleaseDownloader(
          retryDelay: Duration.zero,
          openPart: (part, mode) => part.open(mode: mode),
          writeChunk: (file, chunk) async {
            throw FileSystemException(
              'write failed',
              file.path,
              const OSError('disk full', 28),
            );
          },
        ).download(asset, directory: directory),
        throwsA(
          isA<UpdateDownloadException>().having(
            (e) => e.message,
            'message',
            contains('فضای کافی'),
          ),
        ),
      );
      expect(directory.listSync(), isEmpty);
    });

    test('a permission OS error during write is mapped and cleaned up',
        () async {
      final asset = AppReleaseAsset(
        name: 'update.zip',
        downloadUrl: assetUrl(),
        size: payload.length,
      );
      for (final code in <int>[13, 1, 30, 5]) {
        servePayload();
        await expectLater(
          HttpReleaseDownloader(
            retryDelay: Duration.zero,
            openPart: (part, mode) => throw FileSystemException(
              'write failed',
              part.path,
              OSError('denied', code),
            ),
          ).download(asset, directory: directory),
          throwsA(
            isA<UpdateDownloadException>().having(
              (e) => e.message,
              'message',
              contains('اجازهٔ نوشتن'),
            ),
          ),
        );
        expect(directory.listSync(), isEmpty, reason: 'code $code');
      }
    });

    test(
      'a read-only download folder gives the permission message',
      () async {
        final parent = await Directory.systemTemp.createTemp('srt_dl_ro');
        addTearDown(() async {
          Process.runSync('chmod', <String>['0755', parent.path]);
          if (await parent.exists()) await parent.delete(recursive: true);
        });
        final locked = Directory('${parent.path}/sub');
        Process.runSync('chmod', <String>['0555', parent.path]);
        try {
          await expectLater(
            HttpReleaseDownloader().download(
              AppReleaseAsset(
                name: 'update.zip',
                downloadUrl: assetUrl(),
                size: payload.length,
              ),
              directory: locked,
            ),
            throwsA(
              isA<UpdateDownloadException>().having(
                (e) => e.message,
                'message',
                contains('اجازهٔ نوشتن'),
              ),
            ),
          );
        } finally {
          Process.runSync('chmod', <String>['0755', parent.path]);
        }
        expect(parent.listSync(), isEmpty);
      },
      skip: Platform.isWindows
          ? 'POSIX folder permissions are not enforced on Windows'
          : false,
    );

    test(
      'a read-only existing download folder maps its open error',
      () async {
        final locked = await Directory.systemTemp.createTemp('srt_dl_ro2');
        addTearDown(() async {
          Process.runSync('chmod', <String>['0755', locked.path]);
          if (await locked.exists()) await locked.delete(recursive: true);
        });
        servePayload();
        Process.runSync('chmod', <String>['0555', locked.path]);
        try {
          await expectLater(
            HttpReleaseDownloader().download(
              AppReleaseAsset(
                name: 'update.zip',
                downloadUrl: assetUrl(),
                size: payload.length,
                sha256: sha256.convert(payload).toString(),
              ),
              directory: locked,
            ),
            throwsA(
              isA<UpdateDownloadException>().having(
                (e) => e.message,
                'message',
                contains('اجازهٔ نوشتن'),
              ),
            ),
          );
          expect(locked.listSync(), isEmpty);
        } finally {
          Process.runSync('chmod', <String>['0755', locked.path]);
        }
      },
      skip: Platform.isWindows
          ? 'POSIX folder permissions are not enforced on Windows'
          : false,
    );

    test('a dropped stream resumes with Range and verifies the full file',
        () async {
      final ranges = <String?>[];
      handler = (request) async {
        final range = request.headers.value(HttpHeaders.rangeHeader);
        ranges.add(range);
        if (range == null) {
          request.response.add(payload.sublist(0, 2000));
          await request.response.close();
        } else {
          request.response.statusCode = HttpStatus.partialContent;
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes 2000-${payload.length - 1}/${payload.length}',
          );
          request.response.contentLength = payload.length - 2000;
          request.response.add(payload.sublist(2000));
          await request.response.close();
        }
      };
      final asset = AppReleaseAsset(
        name: 'update.zip',
        downloadUrl: assetUrl(),
        size: payload.length,
        sha256: sha256.convert(payload).toString(),
      );
      final progress = <int>[];
      final file = await HttpReleaseDownloader(
        retryDelay: Duration.zero,
      ).download(
        asset,
        directory: directory,
        onProgress: (received, total) => progress.add(received),
      );
      expect(ranges, <String?>[null, 'bytes=2000-']);
      expect(await file.readAsBytes(), payload);
      expect(progress.last, payload.length);
      expect(await File('${file.path}.part').exists(), isFalse);
    });

    test('a stale partial from an earlier run is deleted before requesting',
        () async {
      final stale = File('${directory.path}/update.zip.part')
        ..writeAsBytesSync(List<int>.filled(1200, 7));
      expect(await stale.exists(), isTrue);
      final ranges = <String?>[];
      handler = (request) async {
        ranges.add(request.headers.value(HttpHeaders.rangeHeader));
        request.response.headers.contentLength = payload.length;
        request.response.add(payload);
        await request.response.close();
      };
      final asset = AppReleaseAsset(
        name: 'update.zip',
        downloadUrl: assetUrl(),
        size: payload.length,
        sha256: sha256.convert(payload).toString(),
      );
      final file = await HttpReleaseDownloader(
        retryDelay: Duration.zero,
      ).download(asset, directory: directory);
      expect(ranges, <String?>[null]);
      expect(await file.readAsBytes(), payload);
      expect(await File('${file.path}.part').exists(), isFalse);
    });

    test('a server that ignores Range restarts the part from zero', () async {
      final ranges = <String?>[];
      handler = (request) async {
        final range = request.headers.value(HttpHeaders.rangeHeader);
        ranges.add(range);
        if (range == null) {
          request.response.add(payload.sublist(0, 2000));
          await request.response.close();
        } else {
          request.response.headers.contentLength = payload.length;
          request.response.add(payload);
          await request.response.close();
        }
      };
      final asset = AppReleaseAsset(
        name: 'update.zip',
        downloadUrl: assetUrl(),
        size: payload.length,
        sha256: sha256.convert(payload).toString(),
      );
      final file = await HttpReleaseDownloader(
        retryDelay: Duration.zero,
      ).download(asset, directory: directory);
      expect(ranges, <String?>[null, 'bytes=2000-']);
      expect(await file.readAsBytes(), payload);
      expect(await File('${file.path}.part').exists(), isFalse);
    });

    test('bad bytes after a resume trigger one fresh verified attempt',
        () async {
      final ranges = <String?>[];
      handler = (request) async {
        final range = request.headers.value(HttpHeaders.rangeHeader);
        ranges.add(range);
        if (ranges.length == 1) {
          request.response.add(List<int>.filled(2000, 9));
          await request.response.close();
        } else if (range != null) {
          request.response.statusCode = HttpStatus.partialContent;
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes 2000-${payload.length - 1}/${payload.length}',
          );
          request.response.contentLength = payload.length - 2000;
          request.response.add(payload.sublist(2000));
          await request.response.close();
        } else {
          request.response.headers.contentLength = payload.length;
          request.response.add(payload);
          await request.response.close();
        }
      };
      final asset = AppReleaseAsset(
        name: 'update.zip',
        downloadUrl: assetUrl(),
        size: payload.length,
        sha256: sha256.convert(payload).toString(),
      );
      final file = await HttpReleaseDownloader(
        retryDelay: Duration.zero,
      ).download(asset, directory: directory);
      expect(ranges, <String?>[null, 'bytes=2000-', null]);
      expect(await file.readAsBytes(), payload);
      expect(await File('${file.path}.part').exists(), isFalse);
    });

    test('a stream that keeps stalling gives the interrupted message',
        () async {
      handler = (request) async {
        request.response.add(payload.sublist(0, 500));
        await request.response.flush();
        await Future<void>.delayed(const Duration(milliseconds: 400));
        try {
          await request.response.close();
        } catch (_) {
          // The client already gave up.
        }
      };
      final asset = AppReleaseAsset(
        name: 'update.zip',
        downloadUrl: assetUrl(),
        size: payload.length,
      );
      await expectLater(
        HttpReleaseDownloader(
          timeout: const Duration(milliseconds: 120),
          maxAttempts: 2,
          retryDelay: Duration.zero,
        ).download(asset, directory: directory),
        throwsA(
          isA<UpdateDownloadException>().having(
            (e) => e.message,
            'message',
            contains('قطع شد'),
          ),
        ),
      );
      expect(directory.listSync(), isEmpty);
    });

    test('the real free-space probe answers for a folder here', () async {
      final bytes = await availableDiskBytes(directory.path);
      expect(bytes, isNotNull);
      expect(bytes!, greaterThan(0));
    });

    test('safeAssetFileName strips folders and rejects dot-only names', () {
      expect(safeAssetFileName('../../a b.zip'), 'a_b.zip');
      expect(safeAssetFileName(r'C:\temp\bundle.zip'), 'bundle.zip');
      expect(safeAssetFileName('..'), AppRelease.windowsZipName);
      expect(safeAssetFileName('   '), AppRelease.windowsZipName);
    });
  });

  group('SystemExternalOpener', () {
    test('passes the URL and folder as arguments without a shell', () async {
      final started = <String>[];
      final opener = SystemExternalOpener(
        startDetached: (executable, arguments) async {
          started.add('$executable ${arguments.join(' ')}');
          return true;
        },
      );
      expect(
        await opener.openUrl(Uri.parse('https://github.com/a/b/releases')),
        isTrue,
      );
      expect(await opener.openFolder('/tmp/updates'), isTrue);
      expect(started, hasLength(2));
      expect(started.first, contains('https://github.com/a/b/releases'));
      expect(started.last, contains('/tmp/updates'));

      expect(
        await opener.openUrl(Uri.parse('file:///etc/passwd')),
        isFalse,
        reason: 'only https pages may be opened',
      );
      expect(await opener.openFolder('  '), isFalse);
    });
  });

  group('AppUpdater', () {
    test('forwards check, download directory and open calls', () async {
      final temp = await Directory.systemTemp.createTemp('srt_updater_test');
      addTearDown(() async {
        if (await temp.exists()) await temp.delete(recursive: true);
      });
      final feed = _StubFeed(releaseJson());
      File? downloaded;
      Uri? requestedDirectory;
      Uri? openedUrl;
      String? openedFolder;
      final expectedFile = File('${temp.path}/update.zip');

      final updater = AppUpdater(
        service: UpdateService(feed: feed, installedVersion: '1.5.31+51'),
        downloader: _RecordingDownloader((asset, directory) async {
          requestedDirectory = directory.uri;
          downloaded = expectedFile;
          return expectedFile;
        }),
        opener: _RecordingOpener(
          onUrl: (uri) async {
            openedUrl = uri;
            return true;
          },
          onFolder: (path) async {
            openedFolder = path;
            return true;
          },
        ),
        downloadDirectory: () async => temp,
        canDownload: true,
      );

      final result = await updater.check();
      expect(result.availability, UpdateAvailability.updateAvailable);
      final asset = result.release!.windowsZip!;
      final saved = await updater.download(asset);
      expect(saved.path, downloaded!.path);
      expect(requestedDirectory, temp.uri);
      expect(updater.canDownload, isTrue);
      await updater.openUrl(result.release!.pageUri);
      expect(openedUrl, result.release!.pageUri);
      await updater.openFolder(temp.path);
      expect(openedFolder, temp.path);
      expect(feed.calls, 1);
    });

    test('applyUpdate forwards the archive and target folder to the applier',
        () async {
      final temp = await Directory.systemTemp.createTemp('srt_updater_test');
      addTearDown(() async {
        if (await temp.exists()) await temp.delete(recursive: true);
      });
      final archive = File('${temp.path}/update.zip')
        ..writeAsBytesSync(<int>[1, 2, 3]);
      final install = Directory('${temp.path}/Study')..createSync();
      final applier = _RecordingApplier();
      final updater = AppUpdater(
        applier: applier,
        isWindowsPlatform: false,
      );

      final result = await updater.applyUpdate(
        archive,
        installDirectory: install,
      );

      expect(applier.appliedArchives.single.path, archive.path);
      expect(applier.appliedTargets.single.path, install.absolute.path);
      expect(applier.deferredCalls, 0);
      expect(result.appliedFiles, 32);
      expect(result.deferred, isFalse);
      expect(updater.canApply, isFalse);
    });

    test('on Windows the running folder is handed to the helper after exit',
        () async {
      final temp = await Directory.systemTemp.createTemp('srt_updater_test');
      addTearDown(() async {
        if (await temp.exists()) await temp.delete(recursive: true);
      });
      final archive = File('${temp.path}/update.zip')
        ..writeAsBytesSync(<int>[1, 2, 3]);
      final applier = _RecordingApplier();
      final updater = AppUpdater(
        applier: applier,
        isWindowsPlatform: true,
      );

      final result = await updater.applyUpdate(archive);

      expect(applier.deferredCalls, 1);
      expect(applier.lastProcessId, pid);
      expect(
        applier.appliedTargets.single.path,
        File(Platform.resolvedExecutable).parent.absolute.path,
      );
      expect(result.deferred, isTrue);
      expect(result.appliedFiles, 32);
      expect(updater.canApply, isTrue);
    });

    test('recoverInterruptedUpdate repairs the install folder at startup',
        () async {
      final temp = await Directory.systemTemp.createTemp('srt_updater_test');
      addTearDown(() async {
        if (await temp.exists()) await temp.delete(recursive: true);
      });
      final install = Directory('${temp.path}/Study')..createSync();
      final applier = _RecordingApplier();
      final updater = AppUpdater(
        applier: applier,
        isWindowsPlatform: false,
      );

      final result = await updater.recoverInterruptedUpdate(
        installDirectory: install,
      );

      expect(applier.recoveryTargets.single.path, install.absolute.path);
      expect(result.restoredFrom, UpdateRecoverySource.backup);
      expect(result.removedLeftovers, 2);
      expect(result.recovered, isTrue);
      expect(result.foundLeftovers, isTrue);

      await updater.recoverInterruptedUpdate();
      expect(
        applier.recoveryTargets.last.path,
        File(Platform.resolvedExecutable).parent.absolute.path,
      );
    });
  });
}

class _RecordingApplier implements UpdateApplier {
  final List<File> appliedArchives = [];
  final List<Directory> appliedTargets = [];
  final List<Directory> recoveryTargets = [];
  int deferredCalls = 0;
  int? lastProcessId;

  @override
  Future<UpdateApplyResult> apply(
    File archive,
    Directory installDirectory,
  ) async {
    appliedArchives.add(archive);
    appliedTargets.add(installDirectory);
    return UpdateApplyResult(
      installDirectory: installDirectory,
      appliedFiles: 32,
    );
  }

  @override
  Future<UpdateApplyResult> applyAfterExit(
    File archive,
    Directory installDirectory, {
    required int processId,
  }) async {
    deferredCalls++;
    lastProcessId = processId;
    appliedArchives.add(archive);
    appliedTargets.add(installDirectory);
    return UpdateApplyResult(
      installDirectory: installDirectory,
      appliedFiles: 32,
      deferred: true,
    );
  }

  @override
  Future<UpdateRecoveryResult> recoverInterruptedApply(
    Directory installDirectory,
  ) async {
    recoveryTargets.add(installDirectory);
    return UpdateRecoveryResult(
      installDirectory: installDirectory,
      restoredFrom: UpdateRecoverySource.backup,
      removedLeftovers: 2,
    );
  }
}

class _RecordingDownloader implements ReleaseDownloader {
  _RecordingDownloader(this.onDownload);

  final Future<File> Function(AppReleaseAsset asset, Directory directory)
      onDownload;

  @override
  Future<File> download(
    AppReleaseAsset asset, {
    required Directory directory,
    DownloadProgress? onProgress,
    bool Function()? isCancelled,
  }) =>
      onDownload(asset, directory);
}

class _RecordingOpener implements ExternalOpener {
  _RecordingOpener({required this.onUrl, required this.onFolder});

  final Future<bool> Function(Uri uri) onUrl;
  final Future<bool> Function(String path) onFolder;

  @override
  Future<bool> openUrl(Uri uri) => onUrl(uri);

  @override
  Future<bool> openFolder(String path) => onFolder(path);
}
