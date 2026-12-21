import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/config/app_config.dart';
import 'package:study_review_tracker/core/platform/tray_service.dart';
import 'package:study_review_tracker/core/platform/window_service.dart';
import 'package:tray_manager/tray_manager.dart';

class _BlockingTrayAdapter implements TrayAdapter {
  final Completer<void> installStarted = Completer<void>();
  final Completer<void> allowInstall = Completer<void>();
  int installCalls = 0;
  int uninstallCalls = 0;

  @override
  Future<void> install(
    Future<void> Function(TrayCommand command) callback,
  ) async {
    installCalls++;
    if (!installStarted.isCompleted) installStarted.complete();
    await allowInstall.future;
  }

  @override
  Future<void> uninstall() async {
    uninstallCalls++;
  }
}

class _FakeTrayAdapter implements TrayAdapter {
  int installCalls = 0;
  int uninstallCalls = 0;
  bool failInstall = false;
  bool failUninstall = false;
  Future<void> Function(TrayCommand command)? onCommand;

  @override
  Future<void> install(
    Future<void> Function(TrayCommand command) callback,
  ) async {
    installCalls++;
    if (failInstall) throw StateError('native tray unavailable');
    onCommand = callback;
  }

  @override
  Future<void> uninstall() async {
    uninstallCalls++;
    if (failUninstall) throw StateError('native tray stuck');
  }

  Future<void> invoke(TrayCommand command) async {
    await onCommand!(command);
  }
}

/// The tray's command policy and its handoff to the window service. The
/// native adapter stays behind the seam so these run without a desktop build.
void main() {
  final window = WindowService.instance;
  late _FakeTrayAdapter adapter;
  late TrayService tray;
  late List<String> calls;

  setUp(() {
    adapter = _FakeTrayAdapter();
    tray = TrayService(adapter: adapter, supported: true);
    calls = <String>[];
    window.showWindow = () async => calls.add('show');
    window.focusWindow = () async => calls.add('focus');
    window.hideWindow = () async => calls.add('hide');
    window.closeWindow = () async => calls.add('close');
    window.setPreventClose = (value) async => calls.add('prevent:$value');
  });

  tearDown(() {
    window.confirmClose = null;
    window.showWindow = null;
    window.focusWindow = null;
    window.hideWindow = null;
    window.closeWindow = null;
    window.setPreventClose = null;
  });

  test('start installs once and dispose uninstalls once', () async {
    await tray.start();
    await tray.start();

    expect(adapter.installCalls, 1);
    expect(tray.isInstalled, isTrue);

    await tray.dispose();
    await tray.dispose();

    expect(adapter.uninstallCalls, 1);
    expect(tray.isInstalled, isFalse);
  });

  test('dispose during a slow install removes the icon when install ends',
      () async {
    final blocking = _BlockingTrayAdapter();
    final service = TrayService(adapter: blocking, supported: true);

    final starting = service.start();
    await blocking.installStarted.future;
    expect(service.isInstalled, isFalse);

    final disposing = service.dispose();
    blocking.allowInstall.complete();
    await starting;
    await disposing;

    expect(blocking.installCalls, 1);
    expect(blocking.uninstallCalls, 1);
    expect(service.isInstalled, isFalse);

    // A later explicit start still installs again, as after a normal dispose.
    await service.start();
    expect(blocking.installCalls, 2);
    expect(service.isInstalled, isTrue);
  });

  test('an unsupported platform leaves the tray untouched', () async {
    final unsupported = TrayService(adapter: adapter, supported: false);

    await unsupported.start();

    expect(adapter.installCalls, 0);
    expect(unsupported.isInstalled, isFalse);
  });

  test('an install failure is logged, not thrown, and can be retried',
      () async {
    adapter.failInstall = true;

    await tray.start();

    expect(tray.isInstalled, isFalse);
    expect(adapter.installCalls, 1);
    await tray.dispose();
    expect(adapter.uninstallCalls, 0);

    adapter.failInstall = false;
    await tray.start();
    expect(tray.isInstalled, isTrue);
    expect(adapter.installCalls, 2);
  });

  test('tray commands show, hide and exit through WindowService', () async {
    await tray.start();

    await adapter.invoke(TrayCommand.showWindow);
    expect(calls, ['show', 'focus']);

    calls.clear();
    await adapter.invoke(TrayCommand.hideWindow);
    expect(calls, ['hide']);

    calls.clear();
    window.confirmClose = () async => true;
    await adapter.invoke(TrayCommand.exitApp);
    expect(calls, ['show', 'focus', 'prevent:false', 'close']);
  });

  test('exit from the tray respects a declined close guard', () async {
    await tray.start();
    var asked = 0;
    window.confirmClose = () async {
      asked++;
      return false;
    };

    await adapter.invoke(TrayCommand.exitApp);

    expect(asked, 1);
    expect(calls, ['show', 'focus']);
  });

  test('exit from the tray restores the guard when closing fails', () async {
    await tray.start();
    window.confirmClose = () async => true;
    window.closeWindow = () async {
      calls.add('close');
      throw StateError('no window');
    };

    await adapter.invoke(TrayCommand.exitApp);

    expect(calls, ['show', 'focus', 'prevent:false', 'close', 'prevent:true']);
  });

  test('uninstall failures are logged, not thrown', () async {
    adapter.failUninstall = true;
    await tray.start();

    await tray.dispose();

    expect(tray.isInstalled, isFalse);
    expect(adapter.uninstallCalls, 1);
  });

  group('TrayManagerTrayAdapter', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('tray_manager');
    late List<MethodCall> methodCalls;
    late TrayManagerTrayAdapter nativeAdapter;
    late TrayService service;
    var failMenu = false;

    setUp(() {
      methodCalls = <MethodCall>[];
      failMenu = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        methodCalls.add(call);
        if (failMenu && call.method == 'setContextMenu') {
          throw PlatformException(code: 'failed');
        }
        return null;
      });
      nativeAdapter = TrayManagerTrayAdapter();
      service = TrayService(adapter: nativeAdapter, supported: true);
    });

    tearDown(() async {
      await service.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('installs the icon, tooltip and Persian context menu', () async {
      await service.start();

      expect(methodCalls.map((call) => call.method), [
        'setIcon',
        'setToolTip',
        'setContextMenu',
      ]);
      // Windows only loads an .ico for a tray icon; Linux and macOS use the
      // PNG. The test runs on both hosts, so it follows the same branch as
      // the adapter instead of pinning one host's file name.
      final expectedIcon = Platform.isWindows
          ? TrayManagerTrayAdapter.icoIconAsset
          : TrayManagerTrayAdapter.pngIconAsset;
      expect(methodCalls[0].arguments['iconPath'], endsWith(expectedIcon));
      expect(methodCalls[1].arguments['toolTip'], AppConfig.appName);
      final menu = methodCalls[2].arguments['menu'] as Map<Object?, Object?>;
      final items =
          (menu['items'] as List<Object?>).cast<Map<Object?, Object?>>();
      expect(items.map((item) => item['label']), [
        'باز کردن پنجره',
        'پنهان کردن پنجره',
        '',
        'خروج از برنامه',
      ]);
      expect(items[2]['type'], 'separator');
      expect(service.isInstalled, isTrue);
    });

    test('tray clicks and menu items reach the window service', () async {
      await service.start();

      nativeAdapter.onTrayIconMouseDown();
      await Future<void>.delayed(Duration.zero);
      expect(calls, ['show', 'focus']);

      calls.clear();
      nativeAdapter.onTrayMenuItemClick(
        MenuItem(
          key: TrayManagerTrayAdapter.hideMenuKey,
          label: 'پنهان کردن پنجره',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(calls, ['hide']);

      calls.clear();
      window.confirmClose = () async => true;
      nativeAdapter.onTrayMenuItemClick(
        MenuItem(
          key: TrayManagerTrayAdapter.exitMenuKey,
          label: 'خروج از برنامه',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(calls, ['show', 'focus', 'prevent:false', 'close']);
    });

    test('dispose destroys the native icon and ignores later clicks', () async {
      await service.start();
      methodCalls.clear();

      await service.dispose();

      expect(methodCalls.map((call) => call.method), ['destroy']);
      nativeAdapter.onTrayIconMouseDown();
      await Future<void>.delayed(Duration.zero);
      expect(calls, isEmpty);
    });

    test('a failed menu install cleans up and can be retried', () async {
      failMenu = true;

      await service.start();

      expect(service.isInstalled, isFalse);
      expect(methodCalls.map((call) => call.method), [
        'setIcon',
        'setToolTip',
        'setContextMenu',
        'destroy',
      ]);
      failMenu = false;
      await service.start();
      expect(service.isInstalled, isTrue);
    });
  });
}
