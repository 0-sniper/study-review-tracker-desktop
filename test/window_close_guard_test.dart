import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/platform/window_close_guard.dart';

void main() {
  test('closes immediately when no review is running', () async {
    var confirmations = 0;
    var discards = 0;
    var closes = 0;
    final guard = WindowCloseGuard(
      isReviewActive: () => false,
      confirmClose: () async {
        confirmations++;
        return true;
      },
      discardReview: () async => discards++,
      closeWindow: () async => closes++,
    );

    await guard.handleCloseRequested();

    expect(confirmations, 0);
    expect(discards, 0);
    expect(closes, 1);
  });

  test(
    'declining the warning leaves the window and review untouched',
    () async {
      var discards = 0;
      var closes = 0;
      final guard = WindowCloseGuard(
        isReviewActive: () => true,
        confirmClose: () async => false,
        discardReview: () async => discards++,
        closeWindow: () async => closes++,
      );

      await guard.handleCloseRequested();

      expect(discards, 0);
      expect(closes, 0);
    },
  );

  test('confirming discards the session before closing exactly once', () async {
    final events = <String>[];
    var confirmations = 0;
    final guard = WindowCloseGuard(
      isReviewActive: () => true,
      confirmClose: () async {
        confirmations++;
        return true;
      },
      discardReview: () async => events.add('discard'),
      closeWindow: () async => events.add('close'),
    );

    await guard.handleCloseRequested();

    expect(confirmations, 1);
    expect(events, ['discard', 'close']);
  });

  test('a second close request while asking does not stack dialogs', () async {
    final answer = Completer<bool>();
    var confirmations = 0;
    var discards = 0;
    var closes = 0;
    final guard = WindowCloseGuard(
      isReviewActive: () => true,
      confirmClose: () {
        confirmations++;
        return answer.future;
      },
      discardReview: () async => discards++,
      closeWindow: () async => closes++,
    );

    final first = guard.handleCloseRequested();
    final second = guard.handleCloseRequested();
    await Future<void>.delayed(Duration.zero);

    expect(confirmations, 1);
    expect(closes, 0);

    answer.complete(true);
    await Future.wait([first, second]);

    expect(confirmations, 1);
    expect(discards, 1);
    expect(closes, 1);
  });
}
