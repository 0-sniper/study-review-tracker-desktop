/// Gives an open a deadline without abandoning what it eventually produces.
///
/// `Future.timeout` only stops *waiting*: the original future keeps running and
/// whatever it produces is dropped on the floor. For a database open that is a
/// file handle nobody closes. On Windows the leaked handle keeps the file
/// locked, so the retry the timeout message asks for ("close the app and start
/// it again") fails against the very copy the user still has.
///
/// [openWithTimeout] therefore remembers that it gave up and releases a handle
/// that arrives afterwards, while still reporting the timeout to the caller at
/// the deadline.
library;

import 'dart:async';

/// Runs [open] and completes with its value, or with [timeoutError] after
/// [timeout]. A value that arrives after the deadline is handed to [release]
/// instead of being returned.
///
/// [release] errors are the caller's to swallow (a handle that will not close
/// has nothing left to release, and the timeout is the error that matters).
Future<T> openWithTimeout<T>({
  required Future<T> Function() open,
  required Duration timeout,
  required Future<void> Function(T handle) release,
  required Object timeoutError,
}) {
  final completer = Completer<T>();
  var abandoned = false;

  final timer = Timer(timeout, () {
    if (completer.isCompleted) return;
    abandoned = true;
    completer.completeError(timeoutError);
  });

  open().then(
    (handle) {
      if (abandoned) {
        unawaited(release(handle));
        return;
      }
      timer.cancel();
      if (!completer.isCompleted) completer.complete(handle);
    },
    onError: (Object error, StackTrace stackTrace) {
      timer.cancel();
      if (!completer.isCompleted) completer.completeError(error, stackTrace);
    },
  );

  return completer.future;
}
