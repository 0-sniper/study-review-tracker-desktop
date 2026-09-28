import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/widgets/liquid_glass_nav_bar.dart';

/// The narrow-layout nav bar: Persian labels, tab selection, and the lesson
/// action all fire their callbacks.
void main() {
  testWidgets('tabs select and the lesson action fires', (tester) async {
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
    expect(tester.takeException(), isNull);
  });
}
