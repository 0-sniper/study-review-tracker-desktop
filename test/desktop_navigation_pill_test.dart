import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/features/home/widgets/desktop_glass_navigation_pill.dart';
import 'package:study_review_tracker/features/home/widgets/nav_pill.dart';

void main() {
  testWidgets(
    'keeps Persian labels in place while selection changes without layout jumps',
    (tester) async {
      var selectedIndex = 0;
      await tester.binding.setSurfaceSize(const Size(540, 90));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            return MaterialApp(
              theme: ThemeData(useMaterial3: true),
              home: Directionality(
                textDirection: TextDirection.rtl,
                child: Scaffold(
                  body: Center(
                    child: DesktopGlassNavigationPill(
                      tabs: const [
                        GlassNavTab(icon: Icons.timer_outlined, label: 'مرور'),
                        GlassNavTab(
                          icon: Icons.history_outlined,
                          label: 'تاریخچه',
                        ),
                        GlassNavTab(
                          icon: Icons.bar_chart_outlined,
                          label: 'آمار',
                        ),
                      ],
                      selectedIndex: selectedIndex,
                      onTabSelected: (index) {
                        setState(() => selectedIndex = index);
                      },
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      );

      expect(find.text('مرور'), findsOneWidget);
      expect(find.text('تاریخچه'), findsOneWidget);
      expect(find.text('آمار'), findsOneWidget);
      expect(find.byIcon(Icons.notifications_none_rounded), findsNothing);

      final reviewRectBefore = tester.getRect(find.text('مرور'));
      final historyRectBefore = tester.getRect(find.text('تاریخچه'));
      expect(find.byIcon(Icons.dark_mode_outlined), findsNothing);

      await tester.tap(find.text('تاریخچه'));
      await tester.pump(const Duration(milliseconds: 70));
      expect(selectedIndex, 1);
      await tester.pumpAndSettle();

      final reviewRectAfter = tester.getRect(find.text('مرور'));
      final historyRectAfter = tester.getRect(find.text('تاریخچه'));
      expect(reviewRectAfter.left, reviewRectBefore.left);
      expect(reviewRectAfter.width, reviewRectBefore.width);
      expect(historyRectAfter.left, historyRectBefore.left);
      expect(historyRectAfter.width, historyRectBefore.width);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'each tab announces one label, keeps its button, and still fires',
    (tester) async {
      final semantics = tester.ensureSemantics();
      var selectedIndex = 0;
      await tester.binding.setSurfaceSize(const Size(540, 90));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: Center(
                child: DesktopGlassNavigationPill(
                  tabs: const [
                    GlassNavTab(icon: Icons.timer_outlined, label: 'مرور'),
                    GlassNavTab(
                      icon: Icons.history_outlined,
                      label: 'تاریخچه',
                    ),
                    GlassNavTab(
                      icon: Icons.bar_chart_outlined,
                      label: 'آمار',
                    ),
                  ],
                  selectedIndex: selectedIndex,
                  onTabSelected: (index) => selectedIndex = index,
                ),
              ),
            ),
          ),
        ),
      );

      // One announcement per control: an exact-match bySemanticsLabel fails
      // on a doubled label ('آمار\nآمار') and on a tooltip that repeats the
      // same string, so this pins the single announcement.
      for (final label in ['مرور', 'تاریخچه', 'آمار']) {
        expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
      }

      final stats = tester.getSemantics(find.bySemanticsLabel('آمار'));
      expect(stats.flagsCollection.isButton, isTrue);
      expect(stats.getSemanticsData().tooltip, isEmpty);

      await tester.tap(find.bySemanticsLabel('آمار'));
      await tester.pump();
      expect(selectedIndex, 2);

      semantics.dispose();
      expect(tester.takeException(), isNull);
    },
  );
}
