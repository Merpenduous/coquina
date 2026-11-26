// Port of core/diagnostics/CrashLog.kt: "Last crash" in Sign-in details (0.2.11). What went wrong the last time the
// app stopped, kept on this phone only (`no_backup/last_crash.json`, the Kotlin app's own file) and shown only to the
// person, who may Copy it. Class names, code positions and a cut-down message: never recipe text, emails or tokens.
//
// Dart differences: the handler is FlutterError.onError + PlatformDispatcher.onError (Kotlin: the thread's
// UncaughtExceptionHandler), chained to whatever was installed before. A Dart error has no cause chain, and its class
// is its runtime type; "the runtime's own errors" and "Android's code" gain their Dart twins (TypeError, RangeError...
// and frames in dart: / package:flutter/). Android's own exit record (ApplicationExitInfo, API 30+) comes over the
// diagnostics channel (android/.../DiagnosticsChannel.kt).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../domain/kotlin_compat.dart';
import '../auth/sign_in_diagnostics.dart';
import 'java_time.dart';
import 'throwable_info.dart';

/// Kotlin `CrashLog.Cause`.
@immutable
final class CrashCause {
  const CrashCause(this.className, {this.message = '', this.stack = const <String>[]});

  final String className;
  final String message;
  final List<String> stack;

  CrashCause copyWith({List<String>? stack}) => CrashCause(className, message: message, stack: stack ?? this.stack);

  Map<String, Object?> toJson() => <String, Object?>{'className': className, 'message': message, 'stack': stack};

  static CrashCause fromJson(Map<String, Object?> j) => CrashCause(
        j['className']! as String,
        message: (j['message'] as String?) ?? '',
        stack: <String>[for (final Object? s in (j['stack'] as List<Object?>?) ?? const <Object?>[]) s! as String],
      );
}

/// Kotlin `CrashLog.Record`.
@immutable
final class CrashRecord {
  const CrashRecord(this.at, this.version, this.error, {this.causes = const <CrashCause>[]});

  final int at;
  final String version;
  final CrashCause error;
  final List<CrashCause> causes;

  CrashRecord copyWith({CrashCause? error, List<CrashCause>? causes}) =>
      CrashRecord(at, version, error ?? this.error, causes: causes ?? this.causes);

  Map<String, Object?> toJson() => <String, Object?>{
        'at': at,
        'version': version,
        'error': error.toJson(),
        'causes': <Map<String, Object?>>[for (final CrashCause c in causes) c.toJson()],
      };

  static CrashRecord fromJson(Map<String, Object?> j) => CrashRecord(
        j['at']! as int,
        j['version']! as String,
        CrashCause.fromJson(j['error']! as Map<String, Object?>),
        causes: <CrashCause>[
          for (final Object? c in (j['causes'] as List<Object?>?) ?? const <Object?>[])
            CrashCause.fromJson(c! as Map<String, Object?>),
        ],
      );
}

/// Why Android says the app last stopped badly (API 30+). Kotlin `CrashLog.Exit`.
@immutable
final class CrashExit {
  const CrashExit(this.at, this.reason, {this.description = '', this.rssMb = 0, this.mainThread = const <String>[]});

  final int at;
  final String reason;
  final String description;
  final int rssMb;
  final List<String> mainThread;
}

/// One ApplicationExitInfo as the native side hands it over (newest first).
@immutable
final class RawExitInfo {
  const RawExitInfo({required this.reason, required this.timestamp, this.description, this.rssKb = 0, this.trace});

  final int reason;
  final int timestamp;
  final String? description;
  final int rssKb;

  /// The ANR trace text (only for REASON_ANR), at most [CrashLog.maxTraceBytes].
  final String? trace;
}

/// What Android has: the API level and its last exits (Kotlin `getHistoricalProcessExitReasons(pkg, 0, 10)`).
typedef ExitReader = Future<(int sdkInt, List<RawExitInfo> exits)?> Function();

abstract final class CrashLog {
  static const String title = 'Last crash';
  static const String fileName = 'last_crash.json';
  static const int maxFile = 12000;
  static const int maxMessage = 200;
  static const int _maxFrames = 30;
  static const int _maxFrame = 160;
  static const int _maxCauses = 4;
  static const int _causeFrames = 8;
  static const int maxTraceBytes = 512 * 1024;
  static const int _maxTraceFrames = 30;

  /// These classes put the data they choked on into their message ("JSON input: ...", SQL values).
  static const List<String> _carriesData = <String>[
    'Serialization', 'Json', 'SQL', 'NumberFormat', 'DateTimeParse', 'MalformedURL', 'URISyntax', 'UnknownHost',
    'Firestore', 'ActivityNotFound', //
    'FormatException', 'Sqlite', // Dart twins: FormatException echoes its input, SqliteException its SQL.
  ];

  /// The runtime's own errors: their messages hold class names and numbers.
  static final Set<String> _plain = <String>{
    for (final String n in <String>[
      'NullPointerException', 'ClassCastException', 'IndexOutOfBoundsException', 'ArrayIndexOutOfBoundsException',
      'StringIndexOutOfBoundsException', 'ArithmeticException', 'NegativeArraySizeException', 'OutOfMemoryError',
      'StackOverflowError', 'NoSuchMethodError', 'NoSuchFieldError', 'NoClassDefFoundError', 'AbstractMethodError',
      'UnsatisfiedLinkError', 'VerifyError',
    ])
      'java.lang.$n',
    // Dart's runtime errors (runtime type names).
    'TypeError', '_TypeError', 'RangeError', 'IndexError', 'NoSuchMethodError', '_NoSuchMethodError',
    'StackOverflowError', 'OutOfMemoryError', 'ConcurrentModificationError', 'IntegerDivisionByZeroException',
    'UnsupportedError', '_CastError',
  };

  static const List<String> _androidCode = <String>['android.', 'androidx.', 'com.android.', 'dart:', 'package:flutter/'];

  /// The class (Java frame "pkg.Class.method(File.kt:1)") or location (Dart frame "fn (package:x/y.dart:1:2)") that
  /// threw.
  static String? _throwerOf(String frame) {
    final int open = frame.indexOf(' (');
    if (open >= 0 && frame.endsWith(')')) return frame.substring(open + 2, frame.length - 1);
    final int paren = frame.indexOf('(');
    final String head = paren < 0 ? frame : frame.substring(0, paren);
    final int dot = head.lastIndexOf('.');
    return dot < 0 ? head : head.substring(0, dot);
  }

  /// Only the runtime's and Android's own messages are kept (one written by this app or a library may spell out
  /// recipe text). A message repeating its cause's is dropped too.
  static bool _mayKeepMessage(ThrowableInfo e) {
    final String? message = e.message;
    if (message == null) return false;
    final Set<ThrowableInfo> seen = Set<ThrowableInfo>.identity()..add(e);
    ThrowableInfo? c = e.cause;
    while (c != null && seen.add(c)) {
      final String? inner = c.message;
      if (inner != null && inner.trim().isNotEmpty && message.contains(inner)) return false;
      c = c.cause;
    }
    if (_plain.contains(e.className)) return true;
    if (e.stack.isEmpty) return false;
    final String? thrower = _throwerOf(e.stack.first);
    if (thrower == null) return false;
    return _androidCode.any(thrower.startsWith);
  }

  static final RegExp _quoted = RegExp('"[^"]*"?|“[^”]*”?|\'[^\']*\'|`[^`]*`?');
  static final RegExp _links = RegExp(r'[a-zA-Z][a-zA-Z0-9+.-]*://\S+');

  /// The first line without anything quoted or linked, emails and token-like runs; capped.
  static String safeMessage(String className, String? message) {
    if (message == null || message.trim().isEmpty) return '';
    final String lower = className.toLowerCase();
    if (_carriesData.any((String c) => lower.contains(c.toLowerCase()))) return '';
    String line = message.split(RegExp('\r\n|\n|\r')).first;
    final int json = line.indexOf('JSON input');
    if (json >= 0) line = line.substring(0, json);
    line = line.replaceAll(_links, '[link]').replaceAll(_quoted, '[...]');
    final String cleaned = SignInDiagnostics.clean(line);
    return cleaned.length > maxMessage ? cleaned.substring(0, maxMessage) : cleaned;
  }

  static String _cap(String s) => s.length > _maxFrame ? s.substring(0, _maxFrame) : s;

  static CrashCause _describe(ThrowableInfo e, int frames) => CrashCause(
        _cap(e.className),
        message: _mayKeepMessage(e) ? safeMessage(e.className, e.message) : '',
        // Frames only: a stack trace's own text repeats the raw messages.
        stack: <String>[for (final String f in e.stack.take(frames)) _cap(f)],
      );

  /// [error] with its [stackTrace] (a [ThrowableInfo] carries its own).
  static CrashRecord recordOf(Object error, String version, int at, [StackTrace? stackTrace]) {
    final ThrowableInfo e = ThrowableInfo.of(error, stackTrace);
    final Set<ThrowableInfo> seen = Set<ThrowableInfo>.identity()..add(e);
    final List<CrashCause> causes = <CrashCause>[];
    ThrowableInfo? c = e.cause;
    while (c != null && seen.add(c) && causes.length < _maxCauses) {
      causes.add(_describe(c, _causeFrames));
      c = c.cause;
    }
    return CrashRecord(at, version, _describe(e, _maxFrames), causes: causes);
  }

  static bool _installed = false;

  /// Once per process: records every uncaught Flutter and platform error, then hands over to what was there before.
  static void install(File file, String version) {
    if (_installed) return;
    _installed = true;
    final CrashHandler handler = CrashHandler(CrashLogStore(file), version);
    final FlutterExceptionHandler? previousFlutter = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails d) {
      handler.record(d.exception, d.stack);
      previousFlutter?.call(d);
    };
    final ui.ErrorCallback? previousPlatform = ui.PlatformDispatcher.instance.onError;
    ui.PlatformDispatcher.instance.onError = (Object e, StackTrace s) {
      handler.record(e, s);
      return previousPlatform?.call(e, s) ?? false;
    };
  }

  /// True after [install] (tests).
  static bool get installed => _installed;

  // ---- what Android recorded (ANRs never reach the handler above) ----

  static const MethodChannel _channel = SignInDiagnostics.channel;

  /// The native side's answer, or null (no channel, iOS, an error).
  static Future<(int, List<RawExitInfo>)?> readExitsFromPlatform() async {
    try {
      final Map<Object?, Object?>? m = await _channel.invokeMapMethod<Object?, Object?>('lastExits');
      if (m == null) return null;
      return (
        m['sdkInt']! as int,
        <RawExitInfo>[
          for (final Object? x in (m['exits'] as List<Object?>?) ?? const <Object?>[])
            if (x is Map<Object?, Object?>)
              RawExitInfo(
                reason: x['reason']! as int,
                timestamp: x['timestamp']! as int,
                description: x['description'] as String?,
                rssKb: (x['rss'] as int?) ?? 0,
                trace: x['trace'] as String?,
              ),
        ],
      );
    } on Object {
      return null;
    }
  }

  static Future<CrashExit?> lastBadExit({ExitReader? read}) async {
    try {
      final (int, List<RawExitInfo>)? got = await (read ?? readExitsFromPlatform)();
      if (got == null || got.$1 < 30) return null;
      for (final RawExitInfo info in got.$2.take(10)) {
        final String? name = reasonName(info.reason);
        if (name == null) continue;
        final List<String> main = info.reason == reasonAnr && info.trace != null ? mainThreadOf(info.trace!) : const <String>[];
        return CrashExit(info.timestamp, name,
            description: safeMessage('', info.description), rssMb: info.rssKb ~/ 1024, mainThread: main);
      }
      return null;
    } on Object {
      return null;
    }
  }

  /// ApplicationExitInfo.REASON_* (API 30).
  static const int reasonLowMemory = 3;
  static const int reasonCrash = 4;
  static const int reasonCrashNative = 5;
  static const int reasonAnr = 6;
  static const int reasonInitializationFailure = 7;
  static const int reasonExcessiveResourceUsage = 9;
  static const int reasonUserRequested = 10;

  static String? reasonName(int reason) => switch (reason) {
        reasonAnr => 'not responding (ANR)',
        reasonCrash => 'crash',
        reasonCrashNative => 'native crash',
        reasonLowMemory => 'low memory',
        reasonExcessiveResourceUsage => 'used too much memory or battery',
        reasonInitializationFailure => 'could not start',
        _ => null, // closed by the person, an update, the system tidying up: nothing went wrong
      };

  /// The main thread's code positions from an ANR trace; nothing else in it is read.
  static List<String> mainThreadOf(String trace) {
    final List<String> out = <String>[];
    bool inMain = false;
    int left = maxTraceBytes;
    for (final String line in const LineSplitter().convert(trace)) {
      left -= line.length + 1;
      if (left < 0 || out.length >= _maxTraceFrames) break;
      final String t = line.trim();
      if (t.startsWith('"main"')) {
        inMain = true;
      } else if (inMain && t.isEmpty) {
        break;
      } else if (inMain && (t.startsWith('at ') || t.startsWith('native: '))) {
        out.add(_cap(t));
      }
    }
    return out;
  }

  // ---- the text in Sign-in details ----

  static String section(CrashRecord? record, CrashExit? exit) {
    final StringBuffer b = StringBuffer();
    void line(String s) => b.write('$s\n');
    line(title);
    if (record == null) {
      line('No crash recorded on this phone.');
    } else {
      line('${javaInstantToString(record.at)} in ${record.version}');
      line(_line(record.error));
      for (final String f in record.error.stack) {
        line('   at $f');
      }
      for (final CrashCause c in record.causes) {
        line('caused by: ${_line(c)}');
        for (final String f in c.stack) {
          line('   at $f');
        }
      }
    }
    if (exit == null) {
      b.write("The phone's record: nothing bad.");
    } else {
      b.write("The phone's record: ${exit.reason} at ${javaInstantToString(exit.at)}");
      if (exit.rssMb > 0) b.write(', ${exit.rssMb} MB in use');
      if (exit.description.trim().isNotEmpty) b.write('\n   ${exit.description}');
      for (final String f in exit.mainThread) {
        b.write('\n   $f');
      }
    }
    return b.toString();
  }

  static String _line(CrashCause c) => c.message.trim().isEmpty ? c.className : '${c.className}: ${c.message}';

  /// Reads both and writes the section.
  static Future<String> report(File file, {ExitReader? read}) async =>
      section(CrashLogStore(file).load(), await lastBadExit(read: read));
}

/// Kotlin `CrashLog.Store`.
class CrashLogStore {
  CrashLogStore(this._file);

  final File _file;

  void save(CrashRecord record) {
    CrashRecord r = record;
    String text = kotlinJsonEncode(r.toJson());
    while (text.length > CrashLog.maxFile && (r.causes.isNotEmpty || r.error.stack.length > 1)) {
      r = r.causes.isNotEmpty
          ? r.copyWith(causes: r.causes.sublist(0, r.causes.length - 1))
          : r.copyWith(error: r.error.copyWith(stack: r.error.stack.sublist(0, r.error.stack.length ~/ 2)));
      text = kotlinJsonEncode(r.toJson());
    }
    _file.parent.createSync(recursive: true);
    _file.writeAsStringSync(text);
  }

  CrashRecord? load() {
    try {
      if (!_file.existsSync() || _file.lengthSync() > CrashLog.maxFile * 4) return null;
      return CrashRecord.fromJson(jsonDecode(_file.readAsStringSync()) as Map<String, Object?>);
    } on Object {
      return null;
    }
  }

  void clear() {
    try {
      _file.deleteSync();
    } on Object {
      // Kotlin runCatching.
    }
  }
}

/// Kotlin `CrashLog.Handler`: writes the record, then always hands over to [previous].
class CrashHandler {
  CrashHandler(this._store, this._version, {this._previous, int Function()? now})
      : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final CrashLogStore _store;
  final String _version;
  final void Function(Object error, StackTrace? stack)? _previous;
  final int Function() _now;

  /// Kotlin `uncaughtException`.
  void uncaughtException(Object error, [StackTrace? stack]) {
    try {
      record(error, stack);
    } finally {
      _previous?.call(error, stack);
    }
  }

  /// Saves; never makes a crash worse (a full disk, out of memory).
  void record(Object error, StackTrace? stack) {
    try {
      _store.save(CrashLog.recordOf(error, _version, _now(), stack));
    } on Object {
      // swallowed on purpose
    }
  }
}
