import 'dart:async';

/// Timeout wrapper for storage / platform-channel calls (L17).
///
/// A hung platform channel must not spin a loader forever: on
/// timeout, return [onTimeout] (a cached/default value) instead of
/// waiting. Other errors still throw. Use a generous 10s default —
/// slow storage must not become a false failure.
Future<T> withTimeout<T>(
  Future<T> future, {
  Duration timeout = const Duration(seconds: 10),
  required T Function() onTimeout,
}) async {
  try {
    return await future.timeout(timeout);
  } on TimeoutException {
    return onTimeout();
  }
}
