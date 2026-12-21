import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/features/review/services/adaptive_memory_service.dart';
import 'package:study_review_tracker/shared/theme/app_theme.dart';
import 'package:study_review_tracker/features/review/widgets/quality_rating_dialog.dart';

// The post-session rating dialog is the only place a grade enters the app,
// so its shape is the memory model's data contract: which qualities exist,
// that each option answers its own constant, and that skipping leaves the
// session unrated instead of inventing a grade.
void main() {
  int? answered;

  Future<void> pumpDialog(WidgetTester tester) async {
    answered = null;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(brightness: Brightness.light),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  answered = await showQualityRatingDialog(context);
                },
                child: const Text('باز کن'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('باز کن'));
    await tester.pumpAndSettle();
  }

  testWidgets('offers all four grades, hard between forgot and normal', (
    tester,
  ) async {
    await pumpDialog(tester);

    expect(find.text('فراموش کردم'), findsOneWidget);
    expect(find.text('سخت بود'), findsOneWidget);
    expect(find.text('معمولی'), findsOneWidget);
    expect(find.text('راحت بودم'), findsOneWidget);

    // The hard option must render between forgot and normal: the grades are
    // answer options on a difficulty ladder, and the order is part of how
    // the ladder reads.
    final forgotDy = tester.getTopLeft(find.text('فراموش کردم')).dy;
    final hardDy = tester.getTopLeft(find.text('سخت بود')).dy;
    final normalDy = tester.getTopLeft(find.text('معمولی')).dy;
    expect(hardDy, greaterThan(forgotDy));
    expect(normalDy, greaterThan(hardDy));
  });

  testWidgets('each option answers its own quality constant', (tester) async {
    for (final (label, quality) in [
      ('فراموش کردم', AdaptiveMemoryService.qualityForgot),
      ('سخت بود', AdaptiveMemoryService.qualityHard),
      ('معمولی', AdaptiveMemoryService.qualityNormal),
      ('راحت بودم', AdaptiveMemoryService.qualityEasy),
    ]) {
      await pumpDialog(tester);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(answered, quality, reason: '$label must answer $quality');
    }
  });

  testWidgets('the dismiss button leaves the session unrated', (tester) async {
    await pumpDialog(tester);

    await tester.tap(find.text('بدون بازخورد'));
    await tester.pumpAndSettle();

    expect(answered, isNull);
  });
}
