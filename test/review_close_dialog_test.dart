import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/widgets/review_close_dialog.dart';

void main() {
  Future<void> openDialog(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () async {
                    lastAnswer = await confirmReviewWindowClose(context);
                  },
                  child: const Text('باز کردن هشدار'),
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('باز کردن هشدار'));
    await tester.pumpAndSettle();
  }

  testWidgets('returning to the review answers false', (tester) async {
    lastAnswer = null;
    await openDialog(tester);

    expect(find.text('جلسهٔ مرور در حال اجراست'), findsOneWidget);
    expect(find.textContaining('ذخیره نمی‌شود'), findsOneWidget);
    expect(find.text('بستن بدون ثبت'), findsOneWidget);

    await tester.tap(find.text('بازگشت به مرور'));
    await tester.pumpAndSettle();

    expect(lastAnswer, isFalse);
    expect(find.text('جلسهٔ مرور در حال اجراست'), findsNothing);
  });

  testWidgets('discarding the session answers true', (tester) async {
    lastAnswer = null;
    await openDialog(tester);

    await tester.tap(find.text('بستن بدون ثبت'));
    await tester.pumpAndSettle();

    expect(lastAnswer, isTrue);
  });
}

/// Shared between the two tests because [openDialog] has no return channel.
bool? lastAnswer;
