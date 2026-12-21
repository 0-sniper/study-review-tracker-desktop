import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/platform/app_menu.dart';

/// The macOS app menu bar's entries and their handoff back to Dart. Flutter
/// only renders `PlatformMenuBar` on macOS; this pins the serialized menu and
/// the callbacks the native side invokes.
void main() {
  test('the app menu exposes show, hide and exit with their callbacks', () {
    final calls = <String>[];
    final menus = buildAppMenus(
      onShowWindow: () => calls.add('show'),
      onHideWindow: () => calls.add('hide'),
      onExit: () => calls.add('exit'),
    );

    expect(menus, hasLength(1));
    expect(menus.single.label, 'پنجره');
    expect(
      menus.single.menus.map((item) => item.label),
      ['نمایش پنجره', 'پنهان کردن پنجره', 'خروج از برنامه'],
    );

    for (final item in menus.single.menus) {
      item.onSelected!();
    }
    expect(calls, ['show', 'hide', 'exit']);
  });

  testWidgets(
      'PlatformMenuBar sends the Persian menu and runs the selected action',
      (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final sent = <MethodCall>[];
    messenger.setMockMethodCallHandler(SystemChannels.menu, (call) async {
      sent.add(call);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.menu, null);
    });

    var shown = 0;
    var hidden = 0;
    var exited = 0;
    await tester.pumpWidget(
      buildAppMenuBar(
        onShowWindow: () => shown++,
        onHideWindow: () => hidden++,
        onExit: () => exited++,
        child: const MaterialApp(home: Scaffold(body: Text('بدنه'))),
      ),
    );
    await tester.pump();

    final setCall = sent.lastWhere((call) => call.method == 'Menu.setMenus');
    final topLevel =
        ((setCall.arguments as Map<Object?, Object?>)['0'] as List<Object?>)
            .cast<Map<Object?, Object?>>();
    final windowMenu = topLevel.single;
    expect(windowMenu['label'], 'پنجره');
    final children =
        (windowMenu['children'] as List<Object?>).cast<Map<Object?, Object?>>();
    final labels = children.map((child) => child['label']).toList();
    expect(labels, ['نمایش پنجره', 'پنهان کردن پنجره', 'خروج از برنامه']);
    expect(find.text('بدنه'), findsOneWidget);

    final codec = SystemChannels.menu.codec;
    Future<void> select(String label) async {
      final id = children.firstWhere((child) => child['label'] == label)['id'];
      await messenger.handlePlatformMessage(
        SystemChannels.menu.name,
        codec.encodeMethodCall(MethodCall('Menu.selectedCallback', id)),
        (_) {},
      );
      await tester.pump();
    }

    await select('نمایش پنجره');
    await select('پنهان کردن پنجره');
    await select('خروج از برنامه');
    expect((shown, hidden, exited), (1, 1, 1));
    expect(tester.takeException(), isNull);
  });
}
