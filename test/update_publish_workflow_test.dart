import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The in-app updater reads the newest release from GitHub. GitHub refuses the
/// releases API and release assets of a private repository to an anonymous
/// caller, and the app ships no token, so updates need a public repository.
/// These tests pin the build workflow contract that makes that possible
/// without publishing the source: with Actions variable `RELEASE_REPOSITORY`
/// the build points the app at that public repository and publishes the
/// archive there, and without it the old same-repository path stays.
void main() {
  final workflow =
      File('.github/workflows/build-windows.yml').readAsStringSync();

  test('the build bakes in the configured public release repository', () {
    expect(workflow, contains('vars.RELEASE_REPOSITORY'));
    expect(
      workflow,
      contains(r'--dart-define=UPDATE_REPOSITORY=$($env:RELEASE_REPOSITORY)'),
    );
    expect(
      workflow,
      contains(r'--dart-define=UPDATE_REPOSITORY=$RELEASE_REPOSITORY'),
    );
    expect(workflow, contains(r'if ($env:RELEASE_REPOSITORY)'));
    expect(workflow, contains(r'if [ -n "$RELEASE_REPOSITORY" ]'));
  });

  test('releases publish to the public repository with its own token', () {
    expect(workflow, contains('secrets.RELEASE_TOKEN'));
    expect(
      workflow,
      contains(
        r'gh release create $env:TAG StudyReviewTracker-Windows-x64.zip '
        r'--repo $env:TARGET_REPOSITORY',
      ),
    );
    expect(
      workflow,
      contains(
        r'gh release upload $env:TAG StudyReviewTracker-Windows-x64.zip '
        r'--repo $env:TARGET_REPOSITORY --clobber',
      ),
    );
    expect(
      workflow,
      contains(
        r'gh release upload $env:TAG StudyReviewTracker-Android-arm64-v8a.apk '
        r'StudyReviewTracker-Android-armeabi-v7a.apk '
        r'--repo $env:TARGET_REPOSITORY --clobber',
      ),
    );
    expect(
      workflow,
      contains(
        r"vars.RELEASE_REPOSITORY != '' && vars.RELEASE_REPOSITORY != github.repository",
      ),
    );
  });

  test('without the variable the release stays in this repository', () {
    expect(
      workflow,
      contains(
        r"vars.RELEASE_REPOSITORY == '' || vars.RELEASE_REPOSITORY == github.repository",
      ),
    );
    expect(workflow, contains('uses: softprops/action-gh-release@v2'));
    expect(
      workflow,
      contains(r'if ($env:RELEASE_REPOSITORY) {'),
    );
  });
}
