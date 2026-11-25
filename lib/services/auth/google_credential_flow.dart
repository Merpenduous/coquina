// Port of core/auth/GoogleCredentialFlow.kt: the Credential Manager half of Google sign-in, kept apart from Firebase so
// it can be tested with a scripted getCredential and a fake clock.
//
// Order:
//  1. Return visits (signedInBefore): quietly ask for an already-authorised account (auto-select).
//  2. The explicit "Sign in with Google" flow (SignInWithGoogleOption), which shows Google's chooser.
//  3. If step 2 is cancelled faster than a person could (fastCancelMs), it was not a person: Google reports config,
//     signing-fingerprint and re-auth problems (e.g. "16: Account reauth failed") as a cancellation. Fall back once to
//     the plain account chooser (GoogleIdOption, nothing pre-filtered, no auto-select). If that fails too, the result
//     is an AuthResultError that names what Google said.
// A slow cancellation (the person really backed out of the sheet) stays silent: AuthResultCancelled.
import '../../domain/cloud_contracts.dart';
import '../diagnostics/throwable_info.dart';
import 'auth_messages.dart';
import 'credential_types.dart';
import 'sign_in_diagnostics.dart';

/// Kotlin `GoogleCredentialFlow.Outcome`.
sealed class CredentialOutcome {
  const CredentialOutcome();
}

final class CredentialOutcomeGot extends CredentialOutcome {
  const CredentialOutcomeGot(this.credential);

  final PlatformCredential credential;

  @override
  bool operator ==(Object other) => other is CredentialOutcomeGot && other.credential == credential;

  @override
  int get hashCode => credential.hashCode;

  @override
  String toString() => 'Got(credential=$credential)';
}

final class CredentialOutcomeFailed extends CredentialOutcome {
  const CredentialOutcomeFailed(this.result);

  final AuthResult result;

  @override
  bool operator ==(Object other) => other is CredentialOutcomeFailed && other.result == result;

  @override
  int get hashCode => result.hashCode;

  @override
  String toString() => 'Failed(result=$result)';
}

sealed class _Attempt {
  const _Attempt();
}

final class _Ok extends _Attempt {
  const _Ok(this.credential);

  final PlatformCredential credential;
}

final class _Threw extends _Attempt {
  const _Threw(this.error, this.elapsedMs);

  final Object error;
  final int elapsedMs;

  bool get cancelled => error is CredentialException && (error as CredentialException).cancelled;

  bool get fastCancel => cancelled && elapsedMs < GoogleCredentialFlow.fastCancelMs;

  bool get slowCancel => cancelled && elapsedMs >= GoogleCredentialFlow.fastCancelMs;
}

class GoogleCredentialFlow {
  GoogleCredentialFlow({
    required this.webClientId,
    required this._getCredential,
    int Function()? now,
    void Function(String problem)? onProblem,
    void Function(SignInStep step)? onStep,
  })  : _now = now ?? _elapsedRealtime,
        _onProblem = onProblem ?? ((String _) {}),
        _onStep = onStep ?? ((SignInStep _) {});

  final String webClientId;
  final Future<PlatformCredential> Function(CredentialOption option) _getCredential;
  final int Function() _now;
  final void Function(String problem) _onProblem;
  final void Function(SignInStep step) _onStep;

  static final Stopwatch _clock = Stopwatch()..start();

  /// Kotlin `SystemClock.elapsedRealtime()`: a monotonic millisecond clock.
  static int _elapsedRealtime() => _clock.elapsedMilliseconds;

  /// Under this, a "cancellation" of the Google sheet cannot have been a person backing out.
  static const int fastCancelMs = 2000;

  Future<CredentialOutcome> run({required bool signedInBefore}) async {
    if (signedInBefore) {
      final _Attempt quiet = await _attempt('authorized', _authorizedOption());
      switch (quiet) {
        case _Ok():
          return CredentialOutcomeGot(quiet.credential);
        case _Threw():
          // The person dismissed the auto sign-in prompt: respect it, say nothing.
          if (quiet.slowCancel) return const CredentialOutcomeFailed(AuthResultCancelled());
        // NoCredential (nothing authorised) or anything else: carry on to the explicit flow.
      }
    }

    final _Attempt first = await _attempt('signInWithGoogle', SignInWithGoogleOption(webClientId));
    final _Threw explicit;
    switch (first) {
      case _Ok():
        return CredentialOutcomeGot(first.credential);
      case _Threw():
        explicit = first;
    }
    if (explicit.slowCancel) return const CredentialOutcomeFailed(AuthResultCancelled());
    if (!explicit.fastCancel) {
      final Object error = explicit.error;
      final AuthResult result =
          error is CredentialException ? AuthMessages.forCredentialException(error) : const AuthResultError(AuthMessages.generic);
      _onProblem(shortCode(error));
      return CredentialOutcomeFailed(result);
    }

    // Cancelled before a person could have done anything: not a cancel. Try the plain chooser once.
    final _Attempt fallback = await _attempt('googleIdFallback', _fallbackOption());
    switch (fallback) {
      case _Ok():
        return CredentialOutcomeGot(fallback.credential);
      case _Threw():
        if (fallback.slowCancel) return const CredentialOutcomeFailed(AuthResultCancelled());
        final String a = shortCode(explicit.error);
        final String b = shortCode(fallback.error);
        final String code = a == b ? a : '$a, then $b';
        _onProblem(code);
        return CredentialOutcomeFailed(AuthResultError(AuthMessages.didNotFinish(code)));
    }
  }

  Future<_Attempt> _attempt(String step, CredentialOption option) async {
    final int started = _now();
    try {
      final PlatformCredential credential = await _getCredential(option);
      _record(() => SignInDiagnostics.ok(step, _now() - started));
      return _Ok(credential);
    } on Object catch (e) {
      final int elapsed = (_now() - started) < 0 ? 0 : _now() - started;
      _record(() => SignInDiagnostics.failed(step, e, elapsed));
      return _Threw(e, elapsed);
    }
  }

  /// Diagnostics must never change what sign-in does, so a failure in recording is swallowed.
  void _record(SignInStep Function() make) {
    try {
      _onStep(make());
    } on Object {
      // Kotlin runCatching.
    }
  }

  GoogleIdOption _authorizedOption() =>
      GoogleIdOption(webClientId, filterByAuthorizedAccounts: true, autoSelectEnabled: true);

  GoogleIdOption _fallbackOption() =>
      GoogleIdOption(webClientId, filterByAuthorizedAccounts: false, autoSelectEnabled: false);

  static final RegExp _email = RegExp(r'[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}');

  // Long unbroken runs (tokens, ids, base64) never belong in a message a person screenshots.
  static final RegExp _longRun = RegExp(r'[A-Za-z0-9_\-+/=]{24,}');

  // Java's \s: [ \t\n\x0B\f\r].
  static final RegExp _spaces = RegExp('[ \\t\\n\\x0B\\f\\r]+');
  static const int maxDetail = 90;

  /// Exception text made safe to show: no emails, no token-like runs, one line, capped.
  static String sanitize(String? raw, {int max = maxDetail}) {
    if (raw == null || raw.trim().isEmpty) return '';
    final String s = _javaTrim(raw.replaceAll(_email, '[email]').replaceAll(_longRun, '[...]').replaceAll(_spaces, ' '));
    if (s.length > max) return '${_trimEnd(s.substring(0, max - 3))}...';
    return s;
  }

  /// Kotlin `String.trim()` / `trimEnd()` use Char.isWhitespace, Dart Unicode White_Space: the sets differ only in
  /// rare format characters (U+180E, U+FEFF...), which could only change where a capped detail line ends.
  static String _javaTrim(String s) => s.trim();

  static String _trimEnd(String s) => s.trimRight();

  /// e.g. "GetCredentialCancellationException (16: Account reauth failed.)".
  static String shortCode(Object e) {
    final ThrowableInfo info = ThrowableInfo.of(e);
    final String name = info.simpleName.trim().isEmpty ? 'Exception' : info.simpleName;
    final String type = e is CredentialException ? e.type.substring(e.type.lastIndexOf('.') + 1) : '';
    final String fromMessage = sanitize(info.message);
    final String detail = fromMessage.trim().isEmpty ? sanitize(type) : fromMessage;
    return detail.trim().isEmpty ? name : '$name ($detail)';
  }
}
