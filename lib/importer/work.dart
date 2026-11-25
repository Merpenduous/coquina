// Port of importer/Work.kt: the per-document work budget and `attempt`.
import 'file/safety.dart';

/// Kotlin `kotlinx.coroutines.CancellationException`: the caller cancelled. [attempt] and the importers let it through
/// (cooperative cancellation is not a failure to report).
final class CancellationException implements Exception {
  const CancellationException([this.message]);

  final String? message;

  @override
  String toString() => message == null ? 'CancellationException' : 'CancellationException: $message';
}

/// Kotlin `TooMuchWork`: one page would take more work than any recipe needs. Caught where an extractor is tried:
/// that extractor found nothing.
final class TooMuchWork implements Exception {
  const TooMuchWork();

  @override
  String toString() => 'TooMuchWork';
}

/// Kotlin `Work`: shared by everything that reads one page or document, so no shape of file (ids that point in
/// circles, text nested in itself) can keep a thread busy for long or past a cancel. [check] throws to cancel.
final class Work {
  Work({int left = 60000000, void Function()? check}) : _check = check ?? _noCheck {
    _left = left;
  }

  late int _left;
  final void Function() _check;
  int _ticks = 0;

  static void _noCheck() {}

  /// [cost] is about one character or one element looked at.
  void spend([int cost = 1]) {
    _left -= cost;
    if (_left < 0) throw const TooMuchWork();
    if (++_ticks & 0xFF == 0) _check();
  }

  void checkNow() => _check();
}

/// Kotlin `attempt`: what [block] finds, or null when it fails. Cancelling and whole-file refusals go through.
///
/// Kotlin catches `Exception` (its IllegalArgumentException, IndexOutOfBounds and NumberFormatException are Dart
/// Errors) and StackOverflowError, so everything but those two and out-of-memory is caught here.
T? attempt<T>(T? Function() block) {
  try {
    return block();
  } on ImportControl {
    rethrow;
  } on CancellationException {
    rethrow;
  } on OutOfMemoryError {
    rethrow;
  } on Object {
    return null;
  }
}
