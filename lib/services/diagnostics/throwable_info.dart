// What the Kotlin diagnostics read from a java.lang.Throwable (class name, message, cause chain, stack frames), as a
// plain Dart value. Platform failures that reach Dart as codes (Credential Manager failure types, Firebase error
// codes) are turned into one of these by the plugin adapters, so the sign-in details, App Check section and crash log
// say the same things the Kotlin app said. A Dart error that is not one of these is described by [ThrowableInfo.of].
import 'package:meta/meta.dart';

@immutable
class ThrowableInfo implements Exception {
  const ThrowableInfo(this.className, [this.message, this.cause, this.stack = const <String>[]]);

  /// A Dart error as the diagnostics see it: its runtime type, its message where it has one (Exception/Error
  /// `toString()` minus the type prefix is not reliable, so only [ThrowableInfo] and a few core types carry one), and the
  /// first frames of [stackTrace].
  factory ThrowableInfo.of(Object error, [StackTrace? stackTrace]) {
    if (error is ThrowableInfo) return error;
    final String? message = switch (error) {
      final StateError e => e.message,
      final ArgumentError e => e.message?.toString(),
      final FormatException e => e.message,
      final UnsupportedError e => e.message,
      final String s => s,
      _ => null,
    };
    return ThrowableInfo(error.runtimeType.toString(), message, null, framesOf(stackTrace));
  }

  /// Java `getClass().getName()`: the qualified name (`java.lang.IllegalStateException`), or a Dart type name.
  final String className;

  /// Java `getMessage()`.
  final String? message;

  /// Java `getCause()`.
  final ThrowableInfo? cause;

  /// Java `StackTraceElement.toString()` lines, innermost first.
  final List<String> stack;

  /// Java `getClass().getSimpleName()`.
  String get simpleName {
    final String afterDot = className.substring(className.lastIndexOf('.') + 1);
    return afterDot.substring(afterDot.lastIndexOf(r'$') + 1);
  }

  /// Dart stack frames (`#0  main (file:///...:3:5)`) as `main (file:///...:3:5)`.
  static List<String> framesOf(StackTrace? trace) {
    if (trace == null) return const <String>[];
    return <String>[
      for (final String line in trace.toString().split('\n'))
        if (line.trim().isNotEmpty) line.replaceFirst(RegExp(r'^#\d+\s+'), '').trim(),
    ];
  }

  @override
  String toString() => message == null ? className : '$className: $message';
}
