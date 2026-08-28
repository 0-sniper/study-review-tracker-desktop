import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/widgets/desktop_glass_navigation_pill.dart';
import 'package:study_review_tracker/widgets/liquid_glass_nav_bar.dart';

void main() {
  testWidgets(
    'keeps Persian labels in place while selection changes and puts theme left',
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
                        GlassNavTab(
                          icon: Icons.timer_outlined,
                          label: 'مرور',
                        ),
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
                      themeIcon: Icons.dark_mode_outlined,
                      themeTooltip: 'پوستهٔ تیره — برای تغییر کلیک کنید',
                      onThemeTap: () {},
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
      final themeIconPosition = tester.getTopLeft(
        find.byIcon(Icons.dark_mode_outlined),
      );
      final statsIconPosition = tester.getTopLeft(
        find.byIcon(Icons.bar_chart_outlined),
      );
      expect(themeIconPosition.dx, lessThan(statsIconPosition.dx));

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
}
