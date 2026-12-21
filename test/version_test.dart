import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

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

    final changelog = File('CHANGELOG.md').readAsStringSync();
    expect(
      changelog.contains('## [$pubspecVersion]'),
      isTrue,
      reason: 'CHANGELOG must open with ## [$pubspecVersion]',
    );
  });
}
