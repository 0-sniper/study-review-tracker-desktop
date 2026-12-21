/// In-app update check against the project's GitHub releases.
///
/// The check is the only code path that contacts the network, and only when
/// the user opens the update dialog. It reads the newest published release,
/// compares its tag with the installed version through [VersionComparison]
/// and reports one of three outcomes. Every network and parsing failure becomes
/// "unavailable", never an exception on the UI path.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../../core/config/app_config.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/version/app_version.dart';
import '../models/app_release.dart';

/// What a check found.
enum UpdateAvailability {
  /// A newer release exists.
  updateAvailable,

  /// The installed build is the same as, or newer than, the newest release.
  upToDate,

  /// The check could not be completed (offline, HTTP error, bad response).
  unavailable,
}

/// Result of one update check, with the release when one was read.
class UpdateCheckResult {
  const UpdateCheckResult({
    required this.availability,
    required this.installedVersion,
    this.release,
  });

  final UpdateAvailability availability;
  final String installedVersion;
  final AppRelease? release;
}

/// Where the newest release JSON comes from. Behind an interface so the
/// service and dialog can be tested without a network.
abstract interface class ReleaseFeed {
  /// Returns the decoded GitHub release object, or null on any failure.
  Future<Map<String, dynamic>?> latestRelease();
}

/// Real feed: `GET /repos/<owner>/<repo>/releases/latest` on GitHub's API.
///
/// It sends no user data - only a User-Agent that names the app and version -
/// and never throws: a timeout, offline error, non-200 status (including 404
/// for a private repository) or unreadable JSON is logged and reported as null.
class GitHubReleaseFeed implements ReleaseFeed {
  GitHubReleaseFeed({
    Uri? endpoint,
    this.timeout = const Duration(seconds: 10),
  }) : endpoint = endpoint ?? AppConfig.latestReleaseUri;

  final Uri endpoint;
  final Duration timeout;

  @override
  Future<Map<String, dynamic>?> latestRelease() async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.getUrl(endpoint).timeout(timeout);
      request.headers
          .set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'StudyReviewTracker/${AppConfig.installedVersion}',
      );
      final response = await request.close().timeout(timeout);
      final body =
          await response.transform(utf8.decoder).join().timeout(timeout);
      if (response.statusCode != HttpStatus.ok) {
        AppLogger.instance.warning(
          'Update check got HTTP ${response.statusCode} from ${endpoint.host}',
        );
        return null;
      }
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
      AppLogger.instance.warning('Update check got an unexpected JSON shape');
      return null;
    } on TimeoutException {
      AppLogger.instance.warning('Update check timed out');
      return null;
    } catch (error) {
      AppLogger.instance.warning('Update check failed', error: error);
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

/// Compares the installed version against the newest release from [feed].
class UpdateService {
  UpdateService({
    ReleaseFeed? feed,
    this.installedVersion = AppConfig.installedVersion,
  }) : _feed = feed ?? GitHubReleaseFeed();

  final ReleaseFeed _feed;
  final String installedVersion;

  /// Reads the newest release and compares it with [installedVersion].
  ///
  /// A release whose tag cannot be read, or an installed version that cannot be
  /// compared, is "unavailable" - the dialog offers a retry and the releases
  /// page rather than claiming the app is current.
  Future<UpdateCheckResult> check() async {
    Map<String, dynamic>? json;
    try {
      json = await _feed.latestRelease();
    } catch (error) {
      AppLogger.instance.warning('Update feed failed', error: error);
      return _unavailable();
    }
    if (json == null) return _unavailable();
    final release = AppRelease.fromGitHubJson(json);
    if (release == null) return _unavailable();

    final status = VersionComparison.compare(installedVersion, release.tagName);
    switch (status) {
      case VersionStatus.outdated:
        return UpdateCheckResult(
          availability: UpdateAvailability.updateAvailable,
          installedVersion: installedVersion,
          release: release,
        );
      case VersionStatus.upToDate:
      case VersionStatus.newer:
        return UpdateCheckResult(
          availability: UpdateAvailability.upToDate,
          installedVersion: installedVersion,
          release: release,
        );
      case VersionStatus.unknown:
        return _unavailable();
    }
  }

  UpdateCheckResult _unavailable() => UpdateCheckResult(
        availability: UpdateAvailability.unavailable,
        installedVersion: installedVersion,
      );
}
