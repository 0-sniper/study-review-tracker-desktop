import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/platform/window_service.dart';

/// The README's spec item: warn before closing the window during an active
/// review. With nothing registered the window must still close on the first
/// click - a guard that hangs the app is worse than no guard.
void main() {
  final service = WindowService.instance;

  tearDown(() => service.confirmClose = null);

  test('a close request with no guard closes the window', () async {
    service.confirmClose = null;
    expect(await service.handleCloseRequest(), isTrue);
  });

  test('a guard that declines keeps the window open', () async {
    var asked = 0;
    service.confirmClose = () async {
      asked++;
      return false;
    };
    expect(await service.handleCloseRequest(), isFalse);
    expect(asked, 1);
  });

  test('a guard that allows lets the window close', () async {
    service.confirmClose = () async => true;
    expect(await service.handleCloseRequest(), isTrue);
  });

  // The native side is thin by design, so these fakes stand in for
  // window_manager: what the window does after the guard answers is the
  // part a person feels, and it can be proved without a desktop build.
  group('the close path', () {
    late List<String> calls;

    setUp(() {
      calls = <String>[];
      service.setPreventClose = (value) async => calls.add('prevent:$value');
      service.closeWindow = () async => calls.add('close');
    });

    tearDown(() {
      service.closeWindow = null;
      service.setPreventClose = null;
    });

    test('a declined close never touches the window', () async {
      service.confirmClose = () async => false;

      await service.onWindowClose();

      expect(calls, isEmpty);
    });

    test('an approved close releases the guard and closes once', () async {
      service.confirmClose = () async => true;

      await service.onWindowClose();

      expect(calls, ['prevent:false', 'close']);
    });

    test('a close that fails puts the guard back', () async {
      // A swallowed failure used to leave prevent-close off for the rest of
      // the session, so the next X would close without asking.
      service.closeWindow = () async => throw StateError('no window');
      service.confirmClose = () async => true;

      await service.onWindowClose();

      expect(calls, ['prevent:false', 'prevent:true']);
    });
  });
}
