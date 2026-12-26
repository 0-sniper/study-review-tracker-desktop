import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/config/app_config.dart';
import 'package:study_review_tracker/core/version/app_version.dart';

/// Guards the three places the release version lives: pubspec, the
/// in-app display string, and the changelog header. They drifted before
/// (pubspec said 1.5.31+51 while the changelog still opened on 1.5.14+34),
/// so a mismatch fails here instead of shipping a wrong "about" screen.
void main() {
  test('pubspec, app_config, and changelog agree on the release', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final pubspecMatch =
        RegExp(r'^version:\s*([^\s#]+)', multiLine: true).firstMatch(pubspec);
    expect(pubspecMatch, isNotNull, reason: 'pubspec must declare version:');
    final pubspecVersion = pubspecMatch!.group(1)!;
    final release = pubspecVersion.split('+').first;

    final appConfig =
        File('lib/core/config/app_config.dart').readAsStringSync();
    expect(
      appConfig.contains("releaseVersion = '$release'"),
      isTrue,
      reason: 'app_config releaseVersion must be $release',
    );

    final build =
        pubspecVersion.contains('+') ? pubspecVersion.split('+').last : '';
    expect(build, isNotEmpty, reason: 'pubspec version must carry +build');
    expect(
      appConfig.contains('buildNumber = $build'),
      isTrue,
      reason: 'app_config buildNumber must be $build',
    );
    expect(
      AppConfig.installedVersion,
      pubspecVersion,
      reason:
          'the updater compares AppConfig.installedVersion with release tags',
    );

    final changelog = File('CHANGELOG.md').readAsStringSync();
    expect(
      changelog.contains('## [$pubspecVersion]'),
      isTrue,
      reason: 'CHANGELOG must open with ## [$pubspecVersion]',
    );
  });

  test('the known release matches the installed build and reads up to date',
      () {
    expect(
      AppConfig.latestKnownRelease,
      'v${AppConfig.releaseVersion}-${AppConfig.buildNumber}',
      reason: 'the about dialog compares this string with releaseVersion',
    );
    expect(
      VersionComparison.compare(
        AppConfig.installedVersion,
        AppConfig.latestKnownRelease,
      ),
      VersionStatus.upToDate,
    );
    expect(
      VersionComparison.compare(
        '1.5.31+51',
        'v${AppConfig.releaseVersion}-${AppConfig.buildNumber}-abcdef0',
      ),
      VersionStatus.outdated,
      reason: 'the installed 1.5.31 must see any newer published build',
    );
    final sentence = versionStatusSentence(
      VersionStatus.upToDate,
      latestKnown: AppConfig.latestKnownRelease,
    );
    expect(sentence, contains(AppConfig.latestKnownRelease));
    expect(sentence, contains('یکسان'));
  });
}
