// Port of core/auth/SignInDiagnostics.kt: "Sign-in details" (0.2.6), the facts needed from a phone where Google sign-in
// fails, shown in Settings by long-pressing the version line. Everything stays on the phone: the last attempt is
// `no_backup/sign_in_diagnostics.json` (the same file the Kotlin app wrote, read in place after the takeover), and the
// report leaves the phone only if the person taps Copy.
//
// Every message goes through GoogleCredentialFlow.sanitize (emails -> [email], token-like runs -> [...]), capped at
// [SignInDiagnostics.maxMessage]. The JSON is what kotlinx wrote (encodeDefaults = true: every key, explicit nulls).
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../../domain/cloud_contracts.dart';
import '../../domain/kotlin_compat.dart';
import '../diagnostics/java_time.dart';
import '../diagnostics/throwable_info.dart';
import 'credential_types.dart';
import 'google_credential_flow.dart';

/// Kotlin `SignInDiagnostics.Cause`.
final class SignInCause {
  const SignInCause(this.className, this.message);

  final String className;
  final String message;

  Map<String, Object?> toJson() => <String, Object?>{'className': className, 'message': message};

  static SignInCause fromJson(Map<String, Object?> j) => SignInCause(j['className']! as String, j['message']! as String);

  @override
  bool operator ==(Object other) => other is SignInCause && other.className == className && other.message == message;

  @override
  int get hashCode => Object.hash(className, message);

  @override
  String toString() => 'Cause(className=$className, message=$message)';
}

/// Kotlin `SignInDiagnostics.Step`: "authorized", "signInWithGoogle", "googleIdFallback" or
/// "firebase signInWithCredential".
final class SignInStep {
  const SignInStep({
    required this.step,
    required this.ok,
    required this.elapsedMs,
    this.exceptionClass,
    this.type,
    this.message,
    this.causes = const <SignInCause>[],
  });

  final String step;
  final bool ok;
  final int elapsedMs;
  final String? exceptionClass;

  /// GetCredentialException.type, when the failure was one.
  final String? type;
  final String? message;
  final List<SignInCause> causes;

  Map<String, Object?> toJson() => <String, Object?>{
        'step': step,
        'ok': ok,
        'elapsedMs': elapsedMs,
        'exceptionClass': exceptionClass,
        'type': type,
        'message': message,
        'causes': <Map<String, Object?>>[for (final SignInCause c in causes) c.toJson()],
      };

  static SignInStep fromJson(Map<String, Object?> j) => SignInStep(
        step: j['step']! as String,
        ok: j['ok']! as bool,
        elapsedMs: j['elapsedMs']! as int,
        exceptionClass: j['exceptionClass'] as String?,
        type: j['type'] as String?,
        message: j['message'] as String?,
        causes: <SignInCause>[
          for (final Object? c in (j['causes'] as List<Object?>?) ?? const <Object?>[])
            SignInCause.fromJson(c! as Map<String, Object?>),
        ],
      );

  @override
  String toString() => 'Step(step=$step, ok=$ok, elapsedMs=$elapsedMs, exceptionClass=$exceptionClass, type=$type, '
      'message=$message, causes=$causes)';
}

/// Kotlin `SignInDiagnostics.Attempt`.
final class SignInAttempt {
  const SignInAttempt({required this.startedAt, this.steps = const <SignInStep>[], this.outcome = ''});

  /// Wall-clock start of the attempt, epoch millis.
  final int startedAt;
  final List<SignInStep> steps;

  /// "OK", "Cancelled", "Error: ...", "Not configured: ...", or "Interrupted".
  final String outcome;

  SignInAttempt copyWith({List<SignInStep>? steps, String? outcome}) =>
      SignInAttempt(startedAt: startedAt, steps: steps ?? this.steps, outcome: outcome ?? this.outcome);

  Map<String, Object?> toJson() => <String, Object?>{
        'startedAt': startedAt,
        'steps': <Map<String, Object?>>[for (final SignInStep s in steps) s.toJson()],
        'outcome': outcome,
      };

  static SignInAttempt fromJson(Map<String, Object?> j) => SignInAttempt(
        startedAt: j['startedAt']! as int,
        steps: <SignInStep>[
          for (final Object? s in (j['steps'] as List<Object?>?) ?? const <Object?>[])
            SignInStep.fromJson(s! as Map<String, Object?>),
        ],
        outcome: (j['outcome'] as String?) ?? '',
      );
}

/// Kotlin `SignInDiagnostics.PhoneFacts`.
final class PhoneFacts {
  const PhoneFacts({
    required this.packageName,
    required this.versionName,
    required this.versionCode,
    required this.installer,
    required this.signingSha1,
    required this.playServicesVersion,
    required this.android,
    required this.device,
  });

  final String packageName;
  final String versionName;
  final int versionCode;

  /// Who installed the app: com.android.vending = Google Play; null = sideloaded / adb.
  final String? installer;

  /// SHA-1 of each certificate the running app is signed with.
  final List<String> signingSha1;
  final String? playServicesVersion;
  final String android;
  final String device;

  PhoneFacts copyWith({Object? installer = unset}) => PhoneFacts(
        packageName: packageName,
        versionName: versionName,
        versionCode: versionCode,
        installer: copyArg<String?>(installer, this.installer),
        signingSha1: signingSha1,
        playServicesVersion: playServicesVersion,
        android: android,
        device: device,
      );
}

/// Where the last attempt is kept (no-backup file, this phone only).
class SignInDiagnosticsStore {
  SignInDiagnosticsStore(this._file);

  final File _file;

  void save(SignInAttempt attempt) {
    try {
      _file.parent.createSync(recursive: true);
      _file.writeAsStringSync(kotlinJsonEncode(attempt.toJson()));
    } on Object {
      // Kotlin runCatching.
    }
  }

  SignInAttempt? load() {
    try {
      if (!_file.existsSync()) return null;
      return SignInAttempt.fromJson(jsonDecode(_file.readAsStringSync()) as Map<String, Object?>);
    } on Object {
      return null;
    }
  }
}

/// Collects one attempt's steps; [finish] writes it to the store. Recording never throws into sign-in.
class SignInRecorder {
  SignInRecorder(this._store, int startedAt) : _attempt = SignInAttempt(startedAt: startedAt);

  final SignInDiagnosticsStore? _store;
  SignInAttempt _attempt;

  void step(SignInStep step) {
    _attempt = _attempt.copyWith(steps: <SignInStep>[..._attempt.steps, step]);
  }

  SignInAttempt finish(String outcome) {
    _attempt = _attempt.copyWith(outcome: outcome);
    try {
      _store?.save(_attempt);
    } on Object {
      // Kotlin runCatching.
    }
    return _attempt;
  }
}

abstract final class SignInDiagnostics {
  static const int maxMessage = 400;
  static const int _maxCauses = 8;
  static const String fileName = 'sign_in_diagnostics.json';

  static SignInStep ok(String step, int elapsedMs) => SignInStep(step: step, ok: true, elapsedMs: elapsedMs < 0 ? 0 : elapsedMs);

  static SignInStep failed(String step, Object error, int elapsedMs) {
    final ThrowableInfo e = ThrowableInfo.of(error);
    final String? type = error is CredentialException ? clean(error.type) : null;
    final String message = clean(e.message);
    return SignInStep(
      step: step,
      ok: false,
      elapsedMs: elapsedMs < 0 ? 0 : elapsedMs,
      exceptionClass: e.className,
      type: type == null || type.trim().isEmpty ? null : type,
      message: message.trim().isEmpty ? null : message,
      causes: causeChain(e),
    );
  }

  /// Each cause below [error] (not [error] itself), class + sanitised message; stops at [_maxCauses].
  static List<SignInCause> causeChain(Object error) {
    final List<SignInCause> out = <SignInCause>[];
    final Set<ThrowableInfo> seen = Set<ThrowableInfo>.identity();
    ThrowableInfo? c = ThrowableInfo.of(error);
    seen.add(c);
    c = c.cause;
    while (c != null && !seen.contains(c) && out.length < _maxCauses) {
      seen.add(c);
      out.add(SignInCause(c.className, clean(c.message)));
      c = c.cause;
    }
    return out;
  }

  static final RegExp _clientId = RegExp(r'[0-9]+-[A-Za-z0-9_]+\.apps\.googleusercontent\.com');

  /// GoogleCredentialFlow.sanitize allowing [maxMessage] characters; an OAuth client id inside a message is first
  /// swapped for its [maskClientId] form.
  static String clean(String? raw) => GoogleCredentialFlow.sanitize(
        raw?.replaceAllMapped(_clientId, (Match m) => '[client ${maskClientId(m.group(0))}]'),
        max: maxMessage,
      );

  static String outcomeOf(AuthResult result) => switch (result) {
        AuthResultSuccess() => 'OK',
        AuthResultCancelled() => 'Cancelled',
        AuthResultNotConfigured(:final String message) => 'Not configured: ${clean(message)}',
        AuthResultError(:final String message) => 'Error: ${clean(message)}',
      };

  /// The OAuth web (server) client id, never in full: the project number before the first dash, "…", the last six
  /// characters before ".apps", and the first 8 hex of the SHA-256 of that same part before ".apps".
  static String maskClientId(String? id) {
    final String v = (id ?? '').kotlinTrim();
    if (v.isEmpty) return '(not set in this build)';
    final int apps = v.indexOf('.apps');
    final String head = apps < 0 ? v : v.substring(0, apps);
    final String prefix = head.contains('-') ? head.substring(0, head.indexOf('-')) : '';
    final String tail = head.length <= 6 ? head : head.substring(head.length - 6);
    return '$prefix…$tail (sha256 ${sha256Prefix(head)})';
  }

  static String sha256Prefix(String value) => sha256.convert(utf8.encode(value)).toString().substring(0, 8);

  /// A certificate's SHA-1 as Google shows it: "AA:BB:...".
  static String certSha1(List<int> encodedCert) => sha1
      .convert(encodedCert)
      .bytes
      .map((int b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
      .join(':');

  /// The native side (android/.../DiagnosticsChannel.kt) answers `phoneFacts` with the same facts Kotlin read from
  /// PackageManager and Build.
  static const MethodChannel channel = MethodChannel('digital.bluegrass.coquina/diagnostics');

  /// Kotlin `readPhoneFacts`. Never throws: without the native side (tests) the facts are unknown. iOS: CoquinaNative.swift (Phase 7).
  static Future<PhoneFacts> readPhoneFacts({String fallbackPackage = 'digital.bluegrass.coquina'}) async {
    Map<Object?, Object?>? m;
    try {
      m = await channel.invokeMapMethod<Object?, Object?>('phoneFacts');
    } on Object {
      m = null;
    }
    String? s(String k) => m?[k] as String?;
    return PhoneFacts(
      packageName: s('packageName') ?? fallbackPackage,
      versionName: s('versionName') ?? '',
      versionCode: (m?['versionCode'] as int?) ?? 0,
      installer: s('installer'),
      signingSha1: <String>[for (final Object? x in (m?['signingSha1'] as List<Object?>?) ?? const <Object?>[]) x! as String],
      playServicesVersion: s('playServicesVersion'),
      android: s('android') ?? '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      device: s('device') ?? 'unknown',
    );
  }

  /// The text the sheet shows and Copy puts on the clipboard.
  static String report(SignInAttempt? attempt, PhoneFacts facts, String? webClientId) {
    final StringBuffer b = StringBuffer();
    void line([String s = '']) => b.write('$s\n');
    line('Coquina sign-in details');
    line();
    if (attempt == null) {
      line('Last sign-in attempt: none recorded on this phone yet.');
    } else {
      line('Last sign-in attempt: ${javaInstantToString(attempt.startedAt)}');
      line('Result: ${attempt.outcome.trim().isEmpty ? '(unknown)' : attempt.outcome}');
      if (attempt.steps.isEmpty) line('(No Google step was reached.)');
      for (int i = 0; i < attempt.steps.length; i++) {
        final SignInStep s = attempt.steps[i];
        line('${i + 1}. ${s.step}: ${s.ok ? 'OK' : 'FAILED'} after ${s.elapsedMs} ms');
        if (s.exceptionClass != null) line('   exception: ${s.exceptionClass}');
        if (s.type != null) line('   type: ${s.type}');
        if (s.message != null) line('   message: ${s.message}');
        for (final SignInCause c in s.causes) {
          line('   caused by: ${c.className}${c.message.trim().isEmpty ? '' : ': ${c.message}'}');
        }
      }
    }
    line();
    line('App: ${facts.packageName} ${facts.versionName} (${facts.versionCode})');
    line('Installed by: ${facts.installer ?? 'unknown (sideloaded or adb)'}');
    // Phase 7: an iPhone has no APK signature and no Play services (CoquinaNative.swift answers "iOS <version>").
    final bool ios = facts.android.startsWith('iOS ');
    if (facts.signingSha1.isEmpty && !ios) line('Signing certificate SHA-1: unknown');
    for (final String sha in facts.signingSha1) {
      line('Signing certificate SHA-1: $sha');
    }
    line('Server client id: ${maskClientId(webClientId)}');
    if (!ios) line('Google Play services: ${facts.playServicesVersion ?? 'not installed'}');
    b.write('${facts.android}, ${facts.device}');
    return b.toString();
  }
}
