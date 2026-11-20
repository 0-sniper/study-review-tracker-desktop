import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';
import 'package:study_review_tracker/theme/app_theme.dart';
import 'package:study_review_tracker/widgets/session_goal_dialog.dart';

void main() {
  int? result;

  Future<void> pumpLauncher(
    WidgetTester tester, {
    required int initialMinutes,
  }) async {
    result = null;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  result = await showSessionGoalDialog(
                    context,
                    initialMinutes: initialMinutes,
                  );
                },
                child: const Text('باز کردن'),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> openDialog(WidgetTester tester) async {
    await tester.tap(find.text('باز کردن'));
    await tester.pumpAndSettle();
    expect(find.text('هدف این جلسه'), findsOneWidget);
  }

  testWidgets('selecting a preset returns its minutes', (tester) async {
    await pumpLauncher(tester, initialMinutes: 25);
    await openDialog(tester);

    // The current goal is already selected, and the three presets are shown.
    expect(find.text(faMinutes(25 * 60)), findsOneWidget);
    expect(find.text(faMinutes(15 * 60)), findsOneWidget);
    expect(find.text(faMinutes(50 * 60)), findsOneWidget);

    await tester.tap(find.text(faMinutes(50 * 60)));
    await tester.pump();
    await tester.tap(find.text('ثبت هدف'));
    await tester.pumpAndSettle();

    expect(result, 50);
  });

  testWidgets('a custom value accepts Persian digits', (tester) async {
    await pumpLauncher(tester, initialMinutes: 25);
    await openDialog(tester);

    await tester.tap(find.text('دلخواه'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('session_goal_custom_field')),
      '۳۷',
    );
    await tester.tap(find.text('ثبت هدف'));
    await tester.pumpAndSettle();

    expect(result, 37);
  });

  testWidgets('a custom value outside the range is refused', (tester) async {
    await pumpLauncher(tester, initialMinutes: 25);
    await openDialog(tester);

    await tester.tap(find.text('دلخواه'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('session_goal_custom_field')),
      '۰',
    );
    await tester.tap(find.text('ثبت هدف'));
    await tester.pump();

    expect(result, isNull);
    expect(find.textContaining('بین'), findsOneWidget);
  });

  testWidgets('a stored custom goal reopens in the custom branch', (
    tester,
  ) async {
    await pumpLauncher(tester, initialMinutes: 37);
    await openDialog(tester);

    // 37 is not a preset, so the field is shown and prefilled; confirming it
    // must return the same value instead of snapping to a preset.
    expect(
      find.byKey(const ValueKey('session_goal_custom_field')),
      findsOneWidget,
    );
    await tester.tap(find.text('ثبت هدف'));
    await tester.pumpAndSettle();

    expect(result, 37);
  });
}
