import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/theme/app_theme.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

/// The home shell's desktop-only dependencies, in one reusable place.
///
/// `HomeScreen` attaches the review overlay, which talks to the
/// `desktop_multi_window` plugin. Without an answer the missing implementation
/// fails every home render, so the harness answers both channels and removes
/// the handlers on teardown. Call it from `setUp`.
void installDesktopWindowMocks() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    const MethodChannel('mixin.one/desktop_multi_window'),
    (call) async => call.method == 'getWindowDefinition'
        ? <String, Object?>{'windowId': '0', 'windowArgument': ''}
        : null,
  );
  messenger.setMockMethodCallHandler(
    const MethodChannel('mixin.one/desktop_multi_window/channels'),
    (call) async => null,
  );
  addTearDown(() {
    messenger.setMockMethodCallHandler(
      const MethodChannel('mixin.one/desktop_multi_window'),
      null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('mixin.one/desktop_multi_window/channels'),
      null,
    );
  });
}

/// The shell inside the app chrome (theme, Persian locale) it is designed in.
Widget appShell(Widget child) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      locale: const Locale('fa', 'IR'),
      supportedLocales: const [Locale('fa', 'IR')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Scaffold(body: child),
    );

/// Pumps the shell the way it needs: its data loads through sqflite, which
/// needs real async inside the fake-async test zone.
Future<void> pumpHomeShell(WidgetTester tester, Widget shell) async {
  await tester.runAsync(() async {
    await tester.pumpWidget(shell);
    await Future<void>.delayed(const Duration(milliseconds: 800));
  });
  await tester.pump();
}
