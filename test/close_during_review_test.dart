import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/platform/window_close_guard.dart';
import 'package:study_review_tracker/shared/theme/app_theme.dart';

import 'support/test_fonts.dart';

/// The window-close warning a person actually answers. The shell that shows it
/// is covered next to the other shell test (`home_header_targets_test.dart`).
void main() {
  setUpAll(() async {
    await loadAppFonts();
    await loadMaterialIcons();
  });

  Widget host({
    required void Function(bool closed) onResult,
    required String lessonName,
  }) =>
      MaterialApp(
        theme: buildAppTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async => onResult(
                  await confirmCloseDuringActiveReview(
                    context,
                    lessonName: lessonName,
                    elapsed: const Duration(minutes: 12),
                  ),
                ),
                child: const Text('بستن'),
              ),
            ),
          ),
        ),
      );

  testWidgets('the close warning names the session and what happens to it', (
    tester,
  ) async {
    bool? closed;
    await tester.pumpWidget(
      host(onResult: (result) => closed = result, lessonName: 'زیست‌شناسی'),
    );
    await tester.tap(find.text('بستن'));
    await tester.pumpAndSettle();

    expect(find.text('مرور در جریان است'), findsOneWidget);
    final message = tester
        .widget<Text>(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.textContaining('زیست‌شناسی'),
          ),
        )
        .data!;
    expect(message, contains('۱۲ دقیقه'));
    expect(message, contains('سشن ناتمام'));

    expect(find.text('ادامهٔ مرور'), findsOneWidget);
    await tester.tap(find.text('ادامهٔ مرور'));
    await tester.pumpAndSettle();
    expect(closed, isFalse, reason: 'cancelling must keep the window open');
  });

  testWidgets('confirming the warning closes the app', (tester) async {
    bool? closed;
    await tester.pumpWidget(
      host(onResult: (result) => closed = result, lessonName: 'ریاضی'),
    );
    await tester.tap(find.text('بستن'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('بستن برنامه'));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
  });

  testWidgets(
    'close warning (desktop_100)',
    (tester) async {
      tester.view.physicalSize = const Size(760, 520);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        host(onResult: (_) {}, lessonName: 'زیست‌شناسی'),
      );
      await tester.tap(find.text('بستن'));
      await tester.pumpAndSettle();

      await expectLater(
        find.byType(AlertDialog),
        matchesGoldenFile('goldens/close_during_review_desktop_100.png'),
      );
    },
    skip: Platform.environment['RUN_GOLDENS'] != '1',
  );
}
