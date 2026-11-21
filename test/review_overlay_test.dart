import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';
import 'package:study_review_tracker/theme/app_theme.dart';
import 'package:study_review_tracker/windows/review_overlay.dart';

void main() {
  Widget host(
    Widget child, {
    TextScaler textScaler = TextScaler.noScaling,
    // ReviewOverlayBody owns the window's 4px inset, so a shell under test
    // must not add a second one. Two insets leave 84px instead of the real
    // 92px and report a RenderFlex overflow the shipped window never has.
    bool inset = true,
  }) {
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
            child: inset
                ? Padding(padding: const EdgeInsets.all(4), child: child)
                : child,
          ),
        ),
      ),
    );
  }

  Widget card({
    Duration elapsed = const Duration(minutes: 10),
    Duration goal = const Duration(minutes: 25),
    bool paused = false,
    bool commandInFlight = false,
    VoidCallback? onTogglePause,
    VoidCallback? onStop,
  }) {
    return ReviewOverlayCard(
      lessonName: 'ریاضی',
      sessionTitle: '',
      elapsed: elapsed,
      goal: goal,
      paused: paused,
      hovered: true,
      commandInFlight: commandInFlight,
      onTogglePause: onTogglePause ?? () {},
      onStop: onStop ?? () {},
    );
  }

  testWidgets('shows percent, remaining time and a matching meter', (
    tester,
  ) async {
    await tester.pumpWidget(host(card()));

    expect(find.text(faStopwatch(const Duration(minutes: 10))), findsOneWidget);
    expect(
      find.text(
        rtl(
          '${faPercent(40)} $kMiddleDot '
          '${faDurationPlain(15 * 60)} مانده',
        ),
      ),
      findsOneWidget,
    );
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, closeTo(0.4, 0.0001));
    expect(find.byTooltip('توقف موقت'), findsOneWidget);
    expect(find.byTooltip('پایان و ذخیره'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows the reached state and keeps both controls', (
    tester,
  ) async {
    await tester.pumpWidget(host(card(elapsed: const Duration(minutes: 25))));

    expect(
      find.text(rtl('${faPercent(100)} $kMiddleDot هدف کامل شد')),
      findsOneWidget,
    );
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, 1);
    // Reaching the goal is not a stop: the overlay must still offer pause and
    // an explicit save so the session is never ended by the goal itself.
    expect(find.byTooltip('توقف موقت'), findsOneWidget);
    expect(find.byTooltip('پایان و ذخیره'), findsOneWidget);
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

  testWidgets('the window shell draws no backdrop filter over the desktop', (
    tester,
  ) async {
    // Pumped straight into the 380x100 window: the body itself provides the
    // window's 4px inset.
    await tester.pumpWidget(
      host(ReviewOverlayBody(child: card()), inset: false),
    );

    // A blur inside this second, always-on-top engine samples the desktop
    // through the engine's shader path, which crashed the release build with
    // an access violation in flutter_windows.dll. The card carries an opaque
    // enough surface instead; see ReviewOverlayBody.
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(ReviewOverlayCard), findsOneWidget);
    expect(tester.takeException(), isNull);
    // The card must fit the 92px the real window leaves after its own inset.
    expect(
      tester.getSize(find.byType(ReviewOverlayCard)).height,
      lessThanOrEqualTo(92),
    );
  });

  testWidgets('stays intact inside 380x100 at 200% text scale', (tester) async {
    await tester.pumpWidget(
      host(card(), textScaler: const TextScaler.linear(2)),
    );

    expect(find.text(faStopwatch(const Duration(minutes: 10))), findsOneWidget);
    expect(
      find.text(
        rtl(
          '${faPercent(40)} $kMiddleDot '
          '${faDurationPlain(15 * 60)} مانده',
        ),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
