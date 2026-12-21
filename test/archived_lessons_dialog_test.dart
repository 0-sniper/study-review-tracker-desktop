import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/features/lessons/widgets/archived_lessons_dialog.dart';

/// The archive's only way back: the list, the empty state, and the exact
/// lesson each control hands to the view model.
void main() {
  const first = Lesson(
    lessonId: 1,
    name: 'ریاضی',
    createdAt: '2026-01-01T00:00:00Z',
    isArchived: true,
  );
  const second = Lesson(
    lessonId: 2,
    name: 'فیزیک',
    createdAt: '2026-01-01T00:00:00Z',
    isArchived: true,
  );

  Widget host(Widget child) => MaterialApp(
        home: Scaffold(body: Center(child: child)),
      );

  testWidgets('lists archived lessons and restores the chosen one',
      (tester) async {
    final restored = <int>[];
    await tester.pumpWidget(
      host(
        ArchivedLessonsDialog(
          lessons: const [first, second],
          onRestore: restored.add,
          onClose: () {},
        ),
      ),
    );
    await tester.pump();

    expect(find.text('ریاضی'), findsOneWidget);
    expect(find.text('فیزیک'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'بازگردانی').first);
    await tester.pump();

    expect(restored, [1]);
  });

  testWidgets('says the archive is empty instead of drawing a blank list',
      (tester) async {
    await tester.pumpWidget(
      host(
        ArchivedLessonsDialog(
          lessons: const [],
          onRestore: (_) {},
          onClose: () {},
        ),
      ),
    );
    await tester.pump();

    expect(find.text('درسی در بایگانی نیست.'), findsOneWidget);
    expect(find.text('بازگردانی'), findsNothing);
  });

  testWidgets('each restore control is read once with its lesson name',
      (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      host(
        ArchivedLessonsDialog(
          lessons: const [first],
          onRestore: (_) {},
          onClose: () {},
        ),
      ),
    );
    await tester.pump();

    // The label lives on the Semantics wrapper, which excludes the button's
    // own text, so a screen reader hears one sentence naming the lesson.
    final semantics = tester.widget<Semantics>(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label == 'بازگردانی درس ریاضی',
      ),
    );
    expect(semantics.properties.button, isTrue);
    expect(semantics.properties.onTap, isNotNull);
    handle.dispose();
  });
}
