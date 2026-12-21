import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';
import 'package:study_review_tracker/core/formatting/jalali.dart';
import 'package:study_review_tracker/shared/theme/app_theme.dart';
import 'package:study_review_tracker/shared/widgets/common/jalali_date_picker.dart';

/// The date picker's grid used to expose only the day number («۲۹») to the
/// accessibility tree: no month, no year, no state. A screen-reader user
/// could not tell which month they were picking in or which day was chosen.
void main() {
  final initial = const Jalali(1405, 5, 29).toDateTime(); // 2026-08-20
  final first = const Jalali(1405, 5, 10).toDateTime();
  final last = const Jalali(1405, 5, 31).toDateTime();

  Future<DateTime?> Function() openPicker(WidgetTester tester) {
    DateTime? picked;
    var opened = false;
    return () async {
      if (opened) return picked;
      opened = true;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  picked = await showJalaliDatePicker(
                    context,
                    initialDate: initial,
                    firstDate: first,
                    lastDate: last,
                    title: 'انتخاب تاریخ',
                  );
                },
                child: const Text('باز کردن'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('باز کردن'));
      await tester.pumpAndSettle();
      return picked;
    };
  }

  testWidgets('a day cell speaks its full date, not only its number', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await openPicker(tester)();

    final label = faDateLong(initial);
    final finder = find.bySemanticsLabel(label);
    expect(finder, findsOneWidget);
    final node = tester.getSemantics(finder);
    expect(node.flagsCollection.isButton, isTrue);
    expect(node.flagsCollection.isSelected, Tristate.isTrue);
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

    // The label is announced once, not once for the wrapper and again for
    // the visible number inside it.
    expect(find.bySemanticsLabel(faNum(29)), findsNothing);

    semantics.dispose();
  });

  testWidgets('a day outside the allowed range is marked disabled and inert', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final result = openPicker(tester);
    await result();

    final disabledDay = const Jalali(1405, 5, 5).toDateTime();
    final disabled = find.bySemanticsLabel(faDateLong(disabledDay));
    expect(disabled, findsOneWidget);
    final node = tester.getSemantics(disabled);
    expect(node.flagsCollection.isButton, isTrue);
    expect(node.flagsCollection.isEnabled, Tristate.isFalse);
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isFalse);

    await tester.tap(disabled, warnIfMissed: false);
    await tester.pump();
    await tester.tap(find.text('تأیید'));
    await tester.pumpAndSettle();
    expect(await result(), initial);

    semantics.dispose();
  });

  testWidgets('tapping a labelled day selects it and confirm returns it', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final result = openPicker(tester);
    await result();

    final target = const Jalali(1405, 5, 20).toDateTime();
    await tester.tap(find.bySemanticsLabel(faDateLong(target)));
    await tester.pump();
    expect(
      tester
          .getSemantics(find.bySemanticsLabel(faDateLong(target)))
          .flagsCollection
          .isSelected,
      Tristate.isTrue,
    );

    await tester.tap(find.text('تأیید'));
    await tester.pumpAndSettle();
    expect(await result(), target);

    semantics.dispose();
  });
}
