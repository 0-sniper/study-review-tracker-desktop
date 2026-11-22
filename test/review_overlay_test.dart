import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';
import 'package:study_review_tracker/theme/app_theme.dart';
import 'package:study_review_tracker/windows/review_overlay.dart';

void main() {
  Widget host(Widget child, {TextScaler textScaler = TextScaler.noScaling}) {
    return MaterialApp(
      theme: buildAppTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: textScaler),
        child: child!,
      ),
      home: Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(
          child: SizedBox(
            width: 380,
            height: 100,
            child: Padding(padding: const EdgeInsets.all(4), child: child),
          ),
        ),
      ),
    );
  }

  Widget card({
    Duration elapsed = const Duration(minutes: 10),
    bool paused = false,
    bool commandInFlight = false,
    VoidCallback? onTogglePause,
    VoidCallback? onStop,
  }) {
    return ReviewOverlayCard(
      lessonName: 'ریاضی',
      sessionTitle: '',
      elapsed: elapsed,
      paused: paused,
      hovered: true,
      commandInFlight: commandInFlight,
      onTogglePause: onTogglePause ?? () {},
      onStop: onStop ?? () {},
    );
  }

  testWidgets('shows the elapsed clock and both controls', (tester) async {
    await tester.pumpWidget(host(card()));

    expect(find.text(faStopwatch(const Duration(minutes: 10))), findsOneWidget);
    expect(find.byTooltip('توقف موقت'), findsOneWidget);
    expect(find.byTooltip('پایان و ذخیره'), findsOneWidget);
    expect(
      find.byType(LinearProgressIndicator),
      findsNothing,
      reason: 'there is no target left to meter',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('pause and stop callbacks still fire', (tester) async {
    var toggled = false;
    var stopped = false;
    await tester.pumpWidget(
      host(
        card(onTogglePause: () => toggled = true, onStop: () => stopped = true),
      ),
    );

    await tester.tap(find.byTooltip('توقف موقت'));
    expect(toggled, isTrue);

    await tester.tap(find.byTooltip('پایان و ذخیره'));
    expect(stopped, isTrue);
  });

  testWidgets('stays intact inside 380x100 at 200% text scale', (tester) async {
    await tester.pumpWidget(
      host(card(), textScaler: const TextScaler.linear(2)),
    );

    expect(find.text(faStopwatch(const Duration(minutes: 10))), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
