// Port of core/auth/AppCheckDiagnostics.kt (0.2.8): the "App Check" part of the Sign-in details sheet. Which provider
// this build installed, whether it can get an App Check token right now (no forced refresh), and the last AI call's
// error code. The token itself NEVER leaves the probe: a probe returns only the expiry time.
import 'dart:async';

import '../diagnostics/java_time.dart';
import '../diagnostics/throwable_info.dart';
import 'sign_in_diagnostics.dart';

/// Gets an App Check token (no forced refresh) and returns ONLY its expiry, epoch millis.
typedef TokenProbe = Future<int> Function();

/// What the sheet needs: [provider] ("Play Integrity", "Debug", or why there is none) and a [probe], null when no App
/// Check is installed; [skippedReason] then says why.
final class AppCheckSource {
  const AppCheckSource(this.provider, this.probe, [this.skippedReason = 'no App Check provider in this build']);

  final String provider;
  final TokenProbe? probe;
  final String skippedReason;
}

sealed class TokenCheck {
  const TokenCheck();
}

final class TokenCheckOk extends TokenCheck {
  const TokenCheckOk(this.expiresAtMillis);

  final int expiresAtMillis;

  @override
  bool operator ==(Object other) => other is TokenCheckOk && other.expiresAtMillis == expiresAtMillis;

  @override
  int get hashCode => expiresAtMillis.hashCode;

  @override
  String toString() => 'Ok(expiresAtMillis=$expiresAtMillis)';
}

final class TokenCheckFailed extends TokenCheck {
  const TokenCheckFailed(this.exceptionClass, this.message, [this.causes = const <SignInCause>[]]);

  final String exceptionClass;
  final String message;
  final List<SignInCause> causes;

  @override
  String toString() => 'Failed(exceptionClass=$exceptionClass, message=$message, causes=$causes)';
}

final class TokenCheckSkipped extends TokenCheck {
  const TokenCheckSkipped(this.reason);

  final String reason;

  @override
  bool operator ==(Object other) => other is TokenCheckSkipped && other.reason == reason;

  @override
  int get hashCode => reason.hashCode;

  @override
  String toString() => 'Skipped(reason=$reason)';
}

/// One callable call: [code] is the app's AiCallError name, [detail] the Firebase code / exception (sanitised).
final class AiCall {
  const AiCall(this.at, this.name, {required this.ok, this.code, this.detail});

  final int at;
  final String name;
  final bool ok;
  final String? code;
  final String? detail;
}

abstract final class AppCheckDiagnostics {
  /// How long the sheet waits for a token before it says so. Play Integrity can be slow on a cold start.
  static const int timeoutMs = 20000;
  static const String checking = 'App Check: checking…';

  static Future<TokenCheck> check(AppCheckSource source) async {
    final TokenProbe? probe = source.probe;
    if (probe == null) return TokenCheckSkipped(source.skippedReason);
    try {
      return TokenCheckOk(await probe().timeout(const Duration(milliseconds: timeoutMs)));
    } on TimeoutException {
      return TokenCheckFailed('timeout', 'No answer after ${timeoutMs ~/ 1000} s');
    } on Object catch (e) {
      return failed(e);
    }
  }

  /// The error as the sheet shows it. (Kotlin also unwraps a coroutine stack-trace-recovery copy; Dart has none.)
  static TokenCheckFailed failed(Object error) {
    final ThrowableInfo e = ThrowableInfo.of(error);
    return TokenCheckFailed(e.className, SignInDiagnostics.clean(e.message), SignInDiagnostics.causeChain(e));
  }

  // ---- The last AI call (in memory, this process only) ----

  static AiCall? _lastAiCall;
  static AiCall? _lastAiError;

  static AiCall? get lastAiCall => _lastAiCall;

  static AiCall? get lastAiError => _lastAiError;

  static void recordAiOk(String name, {int? at}) {
    _lastAiCall = AiCall(at ?? DateTime.now().millisecondsSinceEpoch, name, ok: true);
  }

  /// [error] contributes its class, sanitised message and cause classes to [AiCall.detail]; never a token.
  static void recordAiError(String name, String code, Object? error, {int? at}) {
    String? detail;
    if (error != null) {
      final ThrowableInfo e = ThrowableInfo.of(error);
      final StringBuffer b = StringBuffer(e.simpleName);
      final String m = SignInDiagnostics.clean(e.message);
      if (m.trim().isNotEmpty) b.write(': $m');
      for (final SignInCause c in SignInDiagnostics.causeChain(e)) {
        b.write(' <- ${c.className.substring(c.className.lastIndexOf('.') + 1)}');
        if (c.message.trim().isNotEmpty) b.write(': ${c.message}');
      }
      final String s = b.toString();
      detail = s.length > SignInDiagnostics.maxMessage ? s.substring(0, SignInDiagnostics.maxMessage) : s;
    }
    final AiCall call = AiCall(at ?? DateTime.now().millisecondsSinceEpoch, name, ok: false, code: code, detail: detail);
    _lastAiCall = call;
    _lastAiError = call;
  }

  /// Tests only.
  static void clearAiCalls() {
    _lastAiCall = null;
    _lastAiError = null;
  }

  static const Object _current = Object();

  /// The section the sheet appends to the sign-in report ([token] null = still checking). [lastCall] / [lastError]
  /// default to the recorded ones (Kotlin default arguments); pass null explicitly for "none".
  static String section(String provider, TokenCheck? token, int now,
      {Object? lastCall = _current, Object? lastError = _current}) {
    final AiCall? call = identical(lastCall, _current) ? _lastAiCall : lastCall as AiCall?;
    final AiCall? error = identical(lastError, _current) ? _lastAiError : lastError as AiCall?;
    final StringBuffer b = StringBuffer();
    void line(String s) => b.write('$s\n');
    line('App Check');
    line('Provider: $provider');
    switch (token) {
      case null:
        line('Token: checking…');
      case TokenCheckOk(:final int expiresAtMillis):
        final int mins = (expiresAtMillis - now) ~/ 60000;
        line('Token: OK, expires ${javaInstantToString(expiresAtMillis)} (in $mins min)');
      case TokenCheckFailed():
        line('Token: FAILED');
        line('   exception: ${token.exceptionClass}');
        if (token.message.trim().isNotEmpty) line('   message: ${token.message}');
        for (final SignInCause c in token.causes) {
          line('   caused by: ${c.className}${c.message.trim().isEmpty ? '' : ': ${c.message}'}');
        }
      case TokenCheckSkipped(:final String reason):
        line('Token: not checked ($reason)');
    }
    if (call == null) {
      b.write('Last AI call: none since the app started');
    } else if (call.ok) {
      b.write('Last AI call: ${call.name} OK at ${javaInstantToString(call.at)}');
    } else {
      b.write('Last AI call: ${call.name} FAILED at ${javaInstantToString(call.at)}');
    }
    if (error != null) {
      b.write('\n');
      b.write('Last AI error: ${error.code} (${error.name}, ${javaInstantToString(error.at)})');
      if (error.detail != null) b.write('\n   detail: ${error.detail}');
    }
    return b.toString();
  }
}
