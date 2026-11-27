/// Version parsing and comparison behind the "is my copy current" line in the
/// about dialog.
///
/// The app is offline-first: nothing here reads a clock, a file, a plugin or the
/// network. The caller hands in the installed version and the newest release it
/// knows about, and gets one of [VersionStatus] back, so the whole decision is a
/// pure function that a test can pin.
///
/// Release tags in this project look like `v1.5.31-51-a4e7d7a`: a semantic
/// version, a build number and the short commit. A plain string comparison
/// orders `v1.5.9` after `v1.5.31`, so the parts are parsed instead.
library;

enum VersionStatus {
  /// The installed build is the release that is known to be newest.
  upToDate,

  /// A newer release is known; the user is running an older build.
  outdated,

  /// The installed build is ahead of the newest known release (a local or
  /// unreleased build).
  newer,

  /// No comparison was possible, because no release is known or a version could
  /// not be read.
  unknown,
}

/// One parsed version, in the shape this project publishes.
class AppVersion {
  const AppVersion({
    required this.numbers,
    this.build,
    this.preRelease,
    this.sha,
  });

  /// The dotted numeric parts, for example `[1, 5, 31]`.
  final List<int> numbers;

  /// The build number after `+`, or the numeric tag suffix (`-51`).
  final int? build;

  /// A semantic prerelease suffix such as `beta.2`, without the leading dash.
  final String? preRelease;

  /// The commit a release tag names, when the tag carries one.
  final String? sha;

  static final RegExp _shaPattern = RegExp(r'^[0-9a-f]{7,40}$');

  /// Returns null when [raw] is not a version this project can read, so the
  /// caller can report "unknown" instead of guessing.
  static AppVersion? tryParse(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    if (text.startsWith('v') || text.startsWith('V')) {
      text = text.substring(1);
    }

    int? build;
    final plus = text.indexOf('+');
    if (plus >= 0) {
      final tail = text.substring(plus + 1).trim();
      text = text.substring(0, plus);
      build = int.tryParse(tail);
      if (build == null) return null;
    }

    final segments = text.split('-');
    final numbers = <int>[];
    for (final part in segments.first.split('.')) {
      final value = int.tryParse(part.trim());
      if (value == null) return null;
      numbers.add(value);
    }
    if (numbers.isEmpty || numbers.first < 0) return null;

    String? sha;
    final preRelease = <String>[];
    for (final segment in segments.skip(1)) {
      if (segment.isEmpty) continue;
      // A tag suffix is a build number first, then a commit. Anything else is a
      // prerelease word, and from that point every segment belongs to it.
      if (preRelease.isEmpty &&
          sha == null &&
          _shaPattern.hasMatch(segment) &&
          int.tryParse(segment) == null) {
        sha = segment;
        continue;
      }
      final asNumber = int.tryParse(segment);
      if (preRelease.isEmpty && build == null && asNumber != null) {
        build = asNumber;
        continue;
      }
      preRelease.add(segment);
    }

    return AppVersion(
      numbers: numbers,
      build: build,
      preRelease: preRelease.isEmpty ? null : preRelease.join('-'),
      sha: sha,
    );
  }
}

/// Pure comparison of the installed version against the newest known release.
class VersionComparison {
  const VersionComparison._();

  static VersionStatus compare(String installed, String? latestKnown) {
    final installedVersion = AppVersion.tryParse(installed);
    final latestVersion =
        latestKnown == null ? null : AppVersion.tryParse(latestKnown);
    if (installedVersion == null || latestVersion == null) {
      return VersionStatus.unknown;
    }

    final core = _compareNumbers(
      installedVersion.numbers,
      latestVersion.numbers,
    );
    if (core != 0) return _statusFor(core);

    final preRelease = _comparePreRelease(installedVersion, latestVersion);
    if (preRelease != 0) return _statusFor(preRelease);

    // Build numbers are only a tie-break when both sides state one: the
    // installed build is known from `AppConfig.releaseVersion`, which has no
    // build number, and a missing build must not read as "older".
    final installedBuild = installedVersion.build;
    final latestBuild = latestVersion.build;
    if (installedBuild != null &&
        latestBuild != null &&
        installedBuild != latestBuild) {
      return _statusFor(installedBuild.compareTo(latestBuild));
    }

    return VersionStatus.upToDate;
  }

  static VersionStatus _statusFor(int comparison) {
    return comparison < 0 ? VersionStatus.outdated : VersionStatus.newer;
  }

  static int _compareNumbers(List<int> a, List<int> b) {
    final length = a.length > b.length ? a.length : b.length;
    for (var i = 0; i < length; i++) {
      final left = i < a.length ? a[i] : 0;
      final right = i < b.length ? b[i] : 0;
      if (left != right) return left.compareTo(right);
    }
    return 0;
  }

  /// A release (no prerelease suffix) outranks any prerelease of the same
  /// numbers; between two prereleases, identifiers are compared one at a time.
  static int _comparePreRelease(AppVersion a, AppVersion b) {
    final left = a.preRelease;
    final right = b.preRelease;
    if (left == null && right == null) return 0;
    if (left == null) return 1;
    if (right == null) return -1;

    final leftParts = left.split('.');
    final rightParts = right.split('.');
    final length = leftParts.length > rightParts.length
        ? leftParts.length
        : rightParts.length;
    for (var i = 0; i < length; i++) {
      if (i >= leftParts.length) return -1;
      if (i >= rightParts.length) return 1;
      final leftNumber = int.tryParse(leftParts[i]);
      final rightNumber = int.tryParse(rightParts[i]);
      if (leftNumber != null && rightNumber != null) {
        if (leftNumber != rightNumber) return leftNumber.compareTo(rightNumber);
        continue;
      }
      // A numeric identifier is lower than an alphanumeric one.
      if (leftNumber != null) return -1;
      if (rightNumber != null) return 1;
      final order = leftParts[i].compareTo(rightParts[i]);
      if (order != 0) return order;
    }
    return 0;
  }
}

/// The sentence the about dialog shows for [status]. One sentence, no decorative
/// separators: `accessibility_conformance_test` fails the build on those.
String versionStatusSentence(
  VersionStatus status, {
  String? latestKnown,
}) {
  final release = (latestKnown ?? '').trim();
  final releaseNote = release.isEmpty ? '' : ' ($release)';
  return switch (status) {
    VersionStatus.upToDate => 'این نسخه با آخرین انتشار$releaseNote یکسان است.',
    VersionStatus.outdated =>
      'این نسخه از آخرین انتشار$releaseNote قدیمی‌تر است.',
    VersionStatus.newer =>
      'این نسخه از آخرین انتشار شناخته‌شده$releaseNote جدیدتر است.',
    VersionStatus.unknown =>
      'آخرین انتشار شناخته‌شده در دسترس نیست، بنابراین مقایسه انجام نشد.',
  };
}
