import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Backspace removes one character from an RTL title field',
      (tester) async {
    final controller = TextEditingController(text: 'جلسه تست');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TextField(
            controller: controller,
            textDirection: TextDirection.rtl,
            textAlign: TextAlign.right,
          ),
        ),
      ),
    );

    await tester.tap(find.byType(TextField));
    controller.selection = TextSelection.collapsed(
      offset: controller.text.length,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();

    expect(controller.text, 'جلسه تس');
  });
}

