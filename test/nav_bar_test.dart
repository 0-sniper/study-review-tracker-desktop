import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/features/home/widgets/liquid_glass_nav_bar.dart';
import 'package:study_review_tracker/features/home/widgets/nav_pill.dart';

/// The narrow-layout nav bar: Persian labels, tab selection, and the lesson
/// action all fire their callbacks.
void main() {
  testWidgets('tabs select and the lesson action fires', (tester) async {
    // Semantics are off by default in widget tests; without this handle the
    // semantics tree stays empty. Disposed explicitly at the end (rather
    // than addTearDown) so the runner's handle check sees it released.
    final semantics = tester.ensureSemantics();

    var selected = 0;
    var actionFired = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Center(
              child: LiquidGlassNavBar(
                tabs: const [
                  GlassNavTab(icon: Icons.timer_outlined, label: 'مرور'),
                  GlassNavTab(icon: Icons.history_outlined, label: 'تاریخچه'),
                ],
                selectedIndex: selected,
                onTabSelected: (index) => selected = index,
                actionIcon: Icons.add_rounded,
                actionTooltip: 'درس جدید',
                onAction: () => actionFired = true,
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('مرور'), findsOneWidget);
    expect(find.text('تاریخچه'), findsOneWidget);
    // The action label speaks the app's language.
    expect(find.text('درس جدید'), findsOneWidget);

    await tester.tap(find.text('تاریخچه'));
    await tester.pump();
    expect(selected, 1);

    await tester.tap(find.text('درس جدید'));
    await tester.pump();
    expect(actionFired, isTrue);

    // Both tabs and the action expose labelled semantics for screen readers
    // (merged with the visible text, hence contains rather than equals).
    expect(tester.getSemantics(find.text('مرور')).label, contains('مرور'));
    expect(
      tester.getSemantics(find.text('تاریخچه')).flagsCollection.isButton,
      isTrue,
    );
    // One announcement per control: each merged node carries the label
    // once. An exact-match bySemanticsLabel fails on a doubled label
    // ('تاریخچه\nتاریخچه'), so this pins the single announcement rather
    // than just its presence.
    expect(find.bySemanticsLabel('مرور'), findsOneWidget);
    expect(find.bySemanticsLabel('تاریخچه'), findsOneWidget);
    expect(find.bySemanticsLabel('درس جدید'), findsOneWidget);

    // The tap action lives under the Semantics wrapper (InkWell inside for
    // the tabs, above it for the action), so it has to survive the
    // de-duplication: the nodes stay buttons and stay tappable.
    expect(
      tester
          .getSemantics(find.bySemanticsLabel('مرور'))
          .flagsCollection
          .isButton,
      isTrue,
    );
    await tester.tap(find.bySemanticsLabel('مرور'));
    await tester.pump();
    expect(selected, 0);

    actionFired = false;
    expect(
      tester
          .getSemantics(find.bySemanticsLabel('درس جدید'))
          .flagsCollection
          .isButton,
      isTrue,
    );
    await tester.tap(find.bySemanticsLabel('درس جدید'));
    await tester.pump();
    expect(actionFired, isTrue);

    expect(tester.takeException(), isNull);
    semantics.dispose();
  });
}
