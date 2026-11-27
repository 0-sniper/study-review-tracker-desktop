import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/platform/open_with_timeout.dart';

/// A stand-in for the database handle: all these tests care about is whether it
/// gets closed.
class _Handle {
  bool closed = false;
}

void main() {
  test('a value inside the deadline is returned and not released', () async {
    final handle = _Handle();
    final released = <_Handle>[];

    final result = await openWithTimeout(
      open: () async => handle,
      timeout: const Duration(milliseconds: 200),
      release: (value) async => released.add(value),
      timeoutError: TimeoutException('late'),
    );

    expect(result, same(handle));
    expect(released, isEmpty);

    // Let any stray timer fire: a leaked deadline timer would now release a
    // handle that was already returned.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(released, isEmpty);
  });

  test('a value after the deadline reports the timeout and is released',
      () async {
    final handle = _Handle();
    final released = <_Handle>[];

    await expectLater(
      openWithTimeout(
        open: () async {
          await Future<void>.delayed(const Duration(milliseconds: 60));
          return handle;
        },
        timeout: const Duration(milliseconds: 20),
        release: (value) async {
          released.add(value);
          value.closed = true;
        },
        timeoutError: TimeoutException('too slow'),
      ),
      throwsA(isA<TimeoutException>()),
    );

    // Let the late open land: the file handle must be freed, not dropped.
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(released, [handle]);
    expect(handle.closed, isTrue);
  });

  test('a failing open reports its own error, not the deadline', () async {
    await expectLater(
      openWithTimeout(
        open: () async => throw StateError('cannot open'),
        timeout: const Duration(seconds: 5),
        release: (_) async {},
        timeoutError: TimeoutException('too slow'),
      ),
      throwsA(isA<StateError>()),
    );
  });
}
