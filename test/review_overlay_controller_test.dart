import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:study_review_tracker/controllers/review_overlay_controller.dart';
import 'package:study_review_tracker/data/app_database.dart';
import 'package:study_review_tracker/data/lesson_repository.dart';
import 'package:study_review_tracker/data/review_repository.dart';
import 'package:study_review_tracker/view_models/active_review_view_model.dart';

/// Regression tests for the month-long `CHANNEL_UNREGISTERED` spam in
/// `app.log`: every incident is a fresh overlay channel UUID failing ~1s
/// apart, i.e. the main window pushes `review_state` right after `show()`
/// while the overlay engine has not registered its handler yet.
///
/// There is no ready-handshake: `WindowController.create()` returns as soon
/// as the native window exists, but the overlay's Dart engine registers its
/// method handler asynchronously during its own boot.
void main() {
  const mainChannel = MethodChannel('mixin.one/desktop_multi_window');
  const channelsChannel = MethodChannel(
    'mixin.one/desktop_multi_window/channels',
  );

  const mainWindowId = 'test-main-window';
  const overlayWindowId = 'test-overlay-window';
  const mainHandlerChannel = 'mixin.one/window_controller/$mainWindowId';

  late bool failInvokes;
  late List<Map<String, dynamic>> capturedInvokes;

  /// Starts a real session and waits out the push while the controller is
  /// still attached, then detaches. Without the containment fix the push
  /// error is then truly unhandled (no later tick can attach a catchError)
  /// and the framework fails the test; with it, the push is caught inside
  /// _pushState and the test passes.
  ///
  /// Detaching only AFTER the wait matters: _scheduleSync skips the push
  /// entirely once detached, which would mask the behavior under test.
  Future<void> driveSinglePush(
    ReviewOverlayController controller,
    ActiveReviewViewModel viewModel,
    LessonRepository lessons,
  ) async {
    final lesson = await lessons.create('شیمی', null, null);
    viewModel
      ..setLesson(lesson)
      ..start();
    await Future<void>.delayed(const Duration(milliseconds: 600));
    await controller.detach();
  }

  Future<void> finishSession(ActiveReviewViewModel viewModel) async {
    await viewModel.stop();
    viewModel.dispose();
  }

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    SharedPreferences.setMockInitialValues({});
    ReviewOverlayController.debugForceSupported = true;
  });

  tearDownAll(() {
    ReviewOverlayController.debugForceSupported = null;
  });

  setUp(() async {
    failInvokes = false;
    capturedInvokes = [];

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(mainChannel, (call) async {
          switch (call.method) {
            case 'getWindowDefinition':
              return {'windowId': mainWindowId, 'windowArgument': ''};
            case 'getAllWindows':
              return [
                {
                  'windowId': overlayWindowId,
                  'windowArgument': 'review-overlay',
                },
              ];
            case 'window_show':
            case 'window_hide':
              return null;
            default:
              return null;
          }
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channelsChannel, (call) async {
          switch (call.method) {
            case 'registerMethodHandler':
            case 'unregisterMethodHandler':
              return null;
            case 'invokeMethod':
              final args = Map<String, dynamic>.from(call.arguments as Map);
              if (failInvokes) {
                throw PlatformException(code: 'CHANNEL_UNREGISTERED');
              }
              capturedInvokes.add(args);
              return null;
            default:
              return null;
          }
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(mainChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channelsChannel, null);
  });

  Future<ActiveReviewViewModel> newViewModel() async {
    final db = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    final viewModel = ActiveReviewViewModel(
      reviewRepository: ReviewRepository(db.db),
    );
    addTearDown(db.close);
    return viewModel;
  }

  test('a push that lands before the overlay boots is a warning, not an '
      'uncaught error', () async {
    failInvokes = true;
    final viewModel = await newViewModel();
    final controller = ReviewOverlayController(
      viewModel: viewModel,
      onSessionSaved: () async {},
      onError: (_) {},
    )..readyTimeout = const Duration(milliseconds: 50);
    await controller.attach();

    final db = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    addTearDown(db.close);
    await driveSinglePush(controller, viewModel, LessonRepository(db.db));

    // The old code let WindowChannelException escape _pushState and surface
    // as "Uncaught platform error". Reaching here without the test
    // framework reporting an unhandled async error IS the assertion.
    expect(capturedInvokes, isEmpty);
    await finishSession(viewModel);
  });

  test('once the overlay signals ready, the state push is delivered', () async {
    failInvokes = false;
    final viewModel = await newViewModel();
    // A changed goal must travel with the state, not wait for a restart.
    expect(await viewModel.setSessionGoalMinutes(50), isNull);
    final controller = ReviewOverlayController(
      viewModel: viewModel,
      onSessionSaved: () async {},
      onError: (_) {},
    )..readyTimeout = const Duration(milliseconds: 50);
    await controller.attach();

    // Simulate the overlay engine finishing boot: it invokes overlay_ready
    // on the main window's channel through the real plugin dispatch.
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          channelsChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('methodCall', {
              'channel': mainHandlerChannel,
              'method': 'overlay_ready',
              'arguments': {'windowId': overlayWindowId},
            }),
          ),
          (_) {},
        );

    final db = await AppDatabase.openWith(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    addTearDown(db.close);
    await driveSinglePush(controller, viewModel, LessonRepository(db.db));

    final pushes = capturedInvokes.where(
      (invoke) => invoke['method'] == 'review_state',
    );
    expect(pushes, isNotEmpty);
    final args = Map<String, dynamic>.from(pushes.first['arguments'] as Map);
    expect(args['lessonName'], 'شیمی');
    expect(args['elapsedSeconds'], isA<int>());
    expect(args['goalSeconds'], 50 * 60);
    await finishSession(viewModel);
  });
}
