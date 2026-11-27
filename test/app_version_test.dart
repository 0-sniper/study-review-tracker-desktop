import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/version/app_version.dart';

/// The comparison behind the about dialog's "is my copy current" line. Every
/// branch of [VersionStatus] is pinned, plus the tag shapes this project's
/// release workflow publishes (`v1.5.31-51-a4e7d7a`).
void main() {
  group('parsing', () {
    test('a release tag carries its build number and commit', () {
      final version = AppVersion.tryParse('v1.5.31-51-a4e7d7a');
      expect(version, isNotNull);
      expect(version!.numbers, [1, 5, 31]);
      expect(version.build, 51);
      expect(version.sha, 'a4e7d7a');
      expect(version.preRelease, isNull);
    });

    test('a plus build and a bare semver are both read', () {
      expect(AppVersion.tryParse('1.5.31+51')?.build, 51);
      expect(AppVersion.tryParse('1.5.31')?.numbers, [1, 5, 31]);
      expect(AppVersion.tryParse('  V2.0  ')?.numbers, [2, 0]);
    });

    test('a prerelease suffix is kept as words, not as a build', () {
      final version = AppVersion.tryParse('v2.0.0-rc.1');
      expect(version!.preRelease, 'rc.1');
      expect(version.build, isNull);
      expect(version.sha, isNull);
    });

    test('text that is not a version is refused instead of guessed', () {
      expect(AppVersion.tryParse(''), isNull);
      expect(AppVersion.tryParse('latest'), isNull);
      expect(AppVersion.tryParse('1.5.x'), isNull);
      expect(AppVersion.tryParse('1.5.31+dev'), isNull);
    });
  });

  group('comparison', () {
    test('an older installed build is outdated', () {
      expect(
        VersionComparison.compare('1.5.30', 'v1.5.31-51-a4e7d7a'),
        VersionStatus.outdated,
      );
      // The string comparison that was not used here would call 1.5.9 newer.
      expect(
        VersionComparison.compare('1.5.9', '1.5.31'),
        VersionStatus.outdated,
      );
    });

    test('the same release, with or without its tag parts, is up to date', () {
      expect(
        VersionComparison.compare('1.5.31', 'v1.5.31-51-a4e7d7a'),
        VersionStatus.upToDate,
      );
      expect(
        VersionComparison.compare('1.5.31', '1.5.31'),
        VersionStatus.upToDate,
      );
      // A missing trailing part counts as zero.
      expect(
        VersionComparison.compare('1.5', '1.5.0'),
        VersionStatus.upToDate,
      );
    });

    test('a build number only breaks a tie when both sides state one', () {
      expect(
        VersionComparison.compare('1.5.31+50', 'v1.5.31-51-a4e7d7a'),
        VersionStatus.outdated,
      );
      expect(
        VersionComparison.compare('1.5.31+52', 'v1.5.31-51-a4e7d7a'),
        VersionStatus.newer,
      );
      expect(
        VersionComparison.compare('1.5.31+51', 'v1.5.31-51-a4e7d7a'),
        VersionStatus.upToDate,
      );
    });

    test('a local build ahead of the newest release is newer', () {
      expect(
        VersionComparison.compare('1.6.0', 'v1.5.31-51-a4e7d7a'),
        VersionStatus.newer,
      );
      expect(
        VersionComparison.compare('2.0.0', '1.9.9'),
        VersionStatus.newer,
      );
    });

    test('a prerelease sits below the release it precedes', () {
      expect(
        VersionComparison.compare('1.5.31', '1.5.31-rc.1'),
        VersionStatus.newer,
      );
      expect(
        VersionComparison.compare('1.5.31-beta.2', '1.5.31'),
        VersionStatus.outdated,
      );
      expect(
        VersionComparison.compare('1.5.31-beta.10', '1.5.31-beta.2'),
        VersionStatus.newer,
      );
    });

    test(
        'no known release, or unreadable input, is unknown rather than an error',
        () {
      expect(
        VersionComparison.compare('1.5.31', null),
        VersionStatus.unknown,
      );
      expect(
        VersionComparison.compare('1.5.31', '  '),
        VersionStatus.unknown,
      );
      expect(
        VersionComparison.compare('not-a-version', '1.5.31'),
        VersionStatus.unknown,
      );
    });
  });

  group('the sentence the dialog shows', () {
    test('every branch reads as a whole sentence with the release named', () {
      expect(
        versionStatusSentence(
          VersionStatus.upToDate,
          latestKnown: 'v1.5.31-51-a4e7d7a',
        ),
        contains('v1.5.31-51-a4e7d7a'),
      );
      expect(
        versionStatusSentence(
          VersionStatus.outdated,
          latestKnown: 'v1.5.32-52-abc1234',
        ),
        contains('قدیمی‌تر'),
      );
      expect(
        versionStatusSentence(VersionStatus.newer, latestKnown: '1.5.31'),
        contains('جدیدتر'),
      );
      expect(
        versionStatusSentence(VersionStatus.unknown),
        contains('مقایسه انجام نشد'),
      );
    });

    test('no sentence reintroduces a decorative separator', () {
      for (final status in VersionStatus.values) {
        final sentence = versionStatusSentence(status, latestKnown: '1.5.31');
        expect(sentence, isNot(contains('·')));
        expect(sentence, isNot(contains('•')));
        expect(sentence, isNot(contains(' | ')));
      }
    });
  });
}
