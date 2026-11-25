// Port of importer/file/Safety.kt: the import's control flow (stop, refuse, keep what was read), the shared byte and
// time budget, and the copy of a picked file into private storage.
//
// Keep [ImportControl]'s subclasses in this library: the class is sealed, as in Kotlin.
import 'dart:io';
import 'dart:typed_data';

import 'import_model.dart';
import 'java_io.dart';

/// Kotlin `ImportControl`: stops the whole import; never swallowed by the per-recipe guards. These are answers, not
/// bugs (Kotlin builds them without a stack trace).
sealed class ImportControl implements Exception {
  const ImportControl([this.message]);

  final String? message;

  @override
  String toString() => message == null ? '$runtimeType' : '$runtimeType: $message';
}

/// Kotlin `ImportCancelled`.
final class ImportCancelled extends ImportControl {
  const ImportCancelled();
}

/// Kotlin `ImportRefused`.
final class ImportRefused extends ImportControl {
  const ImportRefused(this.reason, [this.detail]) : super(detail);

  final RefusalReason reason;
  final String? detail;

  /// Kotlin `ImportRefused.oneFileOnly`: about one file of a zip, not the zip.
  bool get oneFileOnly =>
      reason == RefusalReason.damaged ||
      reason == RefusalReason.unsafeXml ||
      const <String>{'page size', 'row size', 'columns', 'text size'}.contains(detail);
}

/// Kotlin `StopReading`: keep what was read so far; [why] is shown.
final class StopReading extends ImportControl {
  const StopReading(this.why) : super(why);

  final String why;
}

/// Kotlin `ItemRejected`: one entry or recipe is over a limit or unreadable: skip it, name it, go on. The message is
/// shown. An IOException, as in Kotlin.
final class ItemRejected extends JavaIOException {
  const ItemRejected(String super.message);
}

/// Kotlin's `catch (e: RuntimeException)` (and `Exception` where Kotlin catches it): anything but the import's own
/// answers, IOExceptions (caught separately) and running out of memory. Kotlin's IllegalArgumentException,
/// IndexOutOfBounds, ClassCastException and NullPointerException are Dart Errors, so `on Exception` would miss them.
bool isRuntimeFailure(Object e) => e is! ImportControl && e is! IOException && e is! OutOfMemoryError;

/// Kotlin `Budget`: shared by every level of nesting of one import.
final class Budget {
  Budget(this._limits, this._cancelled) : _end = _clock.elapsedMicroseconds + _limits.maxSeconds * 1000000;

  final ImportLimits _limits;
  final bool Function() _cancelled;
  int _bytes = 0;
  int _entries = 0;
  final int _end;

  static final Stopwatch _clock = Stopwatch()..start();

  void check() {
    if (_cancelled()) throw const ImportCancelled();
    if (_clock.elapsedMicroseconds - _end > 0) {
      throw const StopReading('This file takes too long to read, so we stopped. Anything later is missing.');
    }
  }

  void spend(int n) {
    _bytes += n;
    if (_bytes > _limits.maxInflatedBytes) throw const ImportRefused(RefusalReason.limit, 'unpacked size');
  }

  void entry() {
    if (++_entries > _limits.maxEntries) throw const ImportRefused(RefusalReason.limit, 'number of files');
  }
}

/// Kotlin `BudgetStream`: counts real bytes as they are read; header sizes are never believed. [packed] = compressed
/// bytes behind them.
final class BudgetStream extends FilterInputStream {
  BudgetStream(super.input, this._budget, this._limits, this._max, [this._packed]);

  final Budget _budget;
  final ImportLimits _limits;
  final int _max;
  final int Function()? _packed;
  int _total = 0;

  void _count(int n) {
    if (n <= 0) return;
    _total += n;
    _budget.spend(n);
    if (_total > _max) throw const ItemRejected('It is too big.');
    final int Function()? packed = _packed;
    if (packed != null && _total > _limits.ratioFloorBytes) {
      final int p = packed();
      if (_total ~/ (p < 1 ? 1 : p) > _limits.maxRatio) {
        throw const ImportRefused(RefusalReason.limit, 'compression ratio');
      }
    }
  }

  @override
  int readByte() {
    final int b = input.readByte();
    if (b >= 0) _count(1);
    return b;
  }

  @override
  int read(Uint8List b, int off, int len) {
    _budget.check();
    final int n = input.read(b, off, len);
    _count(n);
    return n;
  }

  @override
  int skip(int n) {
    final Uint8List buf = Uint8List(n < 1 ? 1 : (n > 8192 ? 8192 : n));
    int left = n;
    while (left > 0) {
      final int r = read(buf, 0, left < buf.length ? left : buf.length);
      if (r < 0) break;
      left -= r;
    }
    return n - left;
  }
}

/// Kotlin `CountingStream`.
final class CountingStream extends FilterInputStream {
  CountingStream(super.input);

  int _count = 0;

  int get count => _count;

  @override
  int readByte() {
    final int b = input.readByte();
    if (b >= 0) _count++;
    return b;
  }

  @override
  int read(Uint8List b, int off, int len) {
    final int n = input.read(b, off, len);
    if (n > 0) _count += n;
    return n;
  }
}

/// Kotlin `ImportCopy.Result`.
enum ImportCopyResult {
  ok('OK'),
  tooBig('TOO_BIG'),
  cancelled('CANCELLED'),
  failed('FAILED');

  const ImportCopyResult(this.wire);

  final String wire;

  @override
  String toString() => wire;
}

/// Kotlin `ImportCopy`: copies a picked or shared stream into a private file, counting as it goes (a provider's size is
/// only a hint).
abstract final class ImportCopy {
  /// Blocking. Leaves no partial file behind. Does not close [input].
  static ImportCopyResult copy(
    InputStream input,
    File to, {
    int maxBytes = 250 << 20,
    bool Function()? cancelled,
  }) {
    ImportCopyResult result;
    try {
      to.parent.createSync(recursive: true);
      final RandomAccessFile out = to.openSync(mode: FileMode.write);
      try {
        final Uint8List buf = Uint8List(64 * 1024);
        int total = 0;
        ImportCopyResult? r;
        while (r == null) {
          if (cancelled != null && cancelled()) {
            r = ImportCopyResult.cancelled;
            break;
          }
          final int n = input.read(buf, 0, buf.length);
          if (n < 0) {
            r = ImportCopyResult.ok;
            break;
          }
          total += n;
          if (total > maxBytes) {
            r = ImportCopyResult.tooBig;
          } else {
            out.writeFromSync(buf, 0, n);
          }
        }
        result = r;
      } finally {
        out.closeSync();
      }
    } on OutOfMemoryError {
      rethrow;
    } on Object {
      // A content provider may throw anything.
      result = ImportCopyResult.failed;
    }
    if (result != ImportCopyResult.ok) {
      try {
        if (to.existsSync()) to.deleteSync();
      } on Object {
        // File.delete() returns false
      }
    }
    return result;
  }
}
