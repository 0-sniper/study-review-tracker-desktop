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
}
