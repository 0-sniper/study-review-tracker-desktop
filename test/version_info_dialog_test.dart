import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/config/app_config.dart';
import 'package:study_review_tracker/core/version/app_version.dart';
import 'package:study_review_tracker/shared/theme/app_theme.dart';
import 'package:study_review_tracker/features/settings/widgets/version_info_dialog.dart';

/// The about dialog is the one place a user can see whether the copy they
/// installed is the newest release; the comparison itself is pinned in
/// `app_version_test.dart`, and this test proves the dialog actually shows it.
void main() {
  testWidgets('the about dialog names the release status', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showVersionInfoDialog(context),
                child: const Text('باز کن'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('باز کن'));
    await tester.pumpAndSettle();

    final sentence = versionStatusSentence(
      VersionComparison.compare(
        AppConfig.releaseVersion,
        AppConfig.latestKnownRelease,
      ),
      latestKnown: AppConfig.latestKnownRelease,
    );
    expect(find.text(sentence), findsOneWidget);
    expect(sentence, contains(AppConfig.latestKnownRelease));
  });
}
