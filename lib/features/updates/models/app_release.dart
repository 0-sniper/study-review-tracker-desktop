/// One published release from the update source, parsed from the GitHub
/// releases API so the updater and its tests never touch raw JSON maps.
///
/// Only the fields the update dialog needs are kept: the tag (for the version
/// comparison), a title, release notes, the release page and its assets. Every
/// URL is checked against the hosts GitHub uses for releases and assets, so a
/// malformed or tampered response cannot make the app open or download from an
/// arbitrary address.
library;

/// One downloadable file attached to a release.
class AppReleaseAsset {
  const AppReleaseAsset({
    required this.name,
    required this.downloadUrl,
    this.size,
    this.sha256,
  });

  /// File name from the release, for example
  /// `StudyReviewTracker-Windows-x64.zip`.
  final String name;
  final Uri downloadUrl;

  /// Declared size in bytes, when GitHub reports it.
  final int? size;

  /// Lower-case SHA-256 hex digest from the asset's `digest` field
  /// (`sha256:<hex>`), or null when GitHub does not publish one. When present
  /// the downloader verifies the file against it before keeping it.
  final String? sha256;
}

/// One release: what it is called, what changed and what can be downloaded.
class AppRelease {
  const AppRelease({
    required this.tagName,
    required this.title,
    required this.notes,
    required this.pageUri,
    this.assets = const <AppReleaseAsset>[],
  });

  /// The exact Windows bundle name the build workflow uploads.
  static const String windowsZipName = 'StudyReviewTracker-Windows-x64.zip';

  /// Release notes longer than this are cut with an ellipsis so one huge body
  /// cannot grow the dialog without a bound.
  static const int maxNotesCharacters = 4000;

  final String tagName;
  final String title;
  final String notes;
  final Uri pageUri;
  final List<AppReleaseAsset> assets;

  /// The Windows portable bundle in this release: the exact asset the workflow
  /// uploads first, otherwise any `.zip` whose name names Windows.
  AppReleaseAsset? get windowsZip {
    for (final asset in assets) {
      if (asset.name == windowsZipName) return asset;
    }
    for (final asset in assets) {
      final name = asset.name.toLowerCase();
      if (name.endsWith('.zip') && name.contains('windows')) return asset;
    }
    return null;
  }

  /// Returns null when [json] is not a usable release: no tag, no parseable
  /// version or no GitHub release page. The service turns that into
  /// "unavailable" instead of guessing at an update.
  static AppRelease? fromGitHubJson(Map<String, dynamic> json) {
    final rawTag = json['tag_name'];
    final rawPage = json['html_url'];
    if (rawTag is! String || rawTag.trim().isEmpty) return null;
    if (rawPage is! String) return null;
    final page = Uri.tryParse(rawPage.trim());
    if (page == null || !isAllowedReleasePageUri(page)) return null;

    final tag = rawTag.trim();
    final rawTitle = json['name'];
    final title = rawTitle is String && rawTitle.trim().isNotEmpty
        ? rawTitle.trim()
        : tag;
    final rawBody = json['body'];
    final notes = rawBody is String ? _boundedNotes(rawBody) : '';

    final assets = <AppReleaseAsset>[];
    final rawAssets = json['assets'];
    if (rawAssets is List) {
      for (final rawAsset in rawAssets) {
        if (rawAsset is! Map) continue;
        final asset = _parseAsset(rawAsset);
        if (asset != null) assets.add(asset);
      }
    }

    return AppRelease(
      tagName: tag,
      title: title,
      notes: notes,
      pageUri: page,
      assets: List<AppReleaseAsset>.unmodifiable(assets),
    );
  }

  static AppReleaseAsset? _parseAsset(Map<Object?, Object?> raw) {
    final name = raw['name'];
    final url = raw['browser_download_url'];
    if (name is! String || name.trim().isEmpty) return null;
    if (url is! String) return null;
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !isAllowedAssetUri(uri)) return null;

    final rawSize = raw['size'];
    final int? size;
    if (rawSize is int && rawSize > 0) {
      size = rawSize;
    } else if (rawSize is num && rawSize > 0) {
      size = rawSize.toInt();
    } else {
      size = null;
    }

    return AppReleaseAsset(
      name: name.trim(),
      downloadUrl: uri,
      size: size,
      sha256: parseSha256Digest(raw['digest']),
    );
  }

  static String _boundedNotes(String body) {
    final trimmed = body.trim();
    if (trimmed.length <= maxNotesCharacters) return trimmed;
    return '${trimmed.substring(0, maxNotesCharacters).trimRight()}…';
  }
}

/// Whether [uri] is a release page on GitHub over HTTPS. The updater opens
/// this in the user's browser, so any other scheme or host is refused.
bool isAllowedReleasePageUri(Uri uri) {
  final host = uri.host.toLowerCase();
  return uri.scheme == 'https' &&
      (host == 'github.com' || host == 'www.github.com');
}

/// Whether [uri] is a GitHub release asset over HTTPS.
///
/// Plain-HTTP loopback addresses are accepted only so a local test server can
/// stand in for GitHub; a real release asset is never served from there.
bool isAllowedAssetUri(Uri uri) {
  final host = uri.host.toLowerCase();
  if (uri.scheme == 'https') {
    return host == 'github.com' ||
        host == 'objects.githubusercontent.com' ||
        host.endsWith('.githubusercontent.com');
  }
  if (uri.scheme == 'http') {
    return host == '127.0.0.1' || host == 'localhost';
  }
  return false;
}

/// Reads the `sha256:<hex>` digest GitHub puts on an asset. A missing or
/// malformed value returns null, which means "no digest to verify".
String? parseSha256Digest(Object? raw) {
  if (raw is! String) return null;
  final match = RegExp(r'^sha256:([0-9a-fA-F]{64})$').firstMatch(raw.trim());
  return match?.group(1)?.toLowerCase();
}
