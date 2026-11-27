// Port of core/auth/FirebaseAuthService.kt: Google sign-in = Credential Manager (Google id token) -> Google credential
// -> Firebase Auth. The logic is here; the plugins sit behind three small seams so it is tested on the host:
//   [AuthBackend]          Firebase Auth (firebase_auth_backend.dart over package:firebase_auth)
//   [CredentialRequester]  Credential Manager (credential_manager_android.dart over google_sign_in_android)
//   [AuthPrefsStore]       shared_prefs/coquina_auth.xml, the Kotlin app's own file (LegacyAuthPrefs)
//
// Phase 7 (iPhone): Sign in with Apple is a fourth seam, [AppleSignInBackend] (firebase_auth's native Apple flow),
// passed on iOS only; Apple requires it wherever Google sign-in is offered on iOS. On iOS the CredentialRequester is
// credential_requester_ios.dart (package:google_sign_in's authenticate()).
//
// Optional by design: with no web client id or no Firebase it stays signed out, googleSignInAvailable is false and
// sign-in returns AuthResultNotConfigured. Nothing here ever throws to the UI, and no token is ever logged.
import 'dart:async';
import 'dart:io';

import '../../data/legacy_auth_prefs.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/kotlin_compat.dart';
import 'auth_messages.dart';
import 'credential_types.dart';
import 'google_credential_flow.dart';
import 'sign_in_diagnostics.dart';

/// Firebase Auth as the service needs it. Failures are thrown as [AuthBackendException] (or anything else = generic).
abstract interface class AuthBackend {
  /// The persisted session's user, read once at start.
  Future<AuthUser?> currentUser();

  /// Every later change (Kotlin AuthStateListener).
  Stream<AuthUser?> userChanges();

  Future<AuthUser?> signInWithGoogleIdToken(String idToken);

  Future<void> signOut();
}

/// Phase 7 (iPhone): Sign in with Apple straight into Firebase Auth (firebase_auth's native Apple flow: the system
/// sheet, the nonce and the Apple credential, with the person's name on first sign-in). Failures are thrown as
/// [AppleSignInException] (sheet), [AuthBackendException] (Firebase) or anything else (generic).
abstract interface class AppleSignInBackend {
  Future<AuthUser?> signInWithApple();
}

/// Todd's change (1.0.23): "Reviewer sign-in" straight into Firebase Auth with an email and password
/// (signInWithEmailAndPassword only: no sign-up, no reset). Failures are thrown as [EmailSignInException] (or anything
/// else = generic). Its own seam, like Apple's, so existing [AuthBackend] implementations are untouched.
abstract interface class EmailSignInBackend {
  Future<AuthUser?> signInWithEmailAndPassword(String email, String password);
}

/// Credential Manager: one request, and "forget the remembered account".
abstract interface class CredentialRequester {
  Future<PlatformCredential> getCredential(CredentialOption option);

  Future<void> clearCredentialState();
}

/// `coquina_auth` preferences.
abstract interface class AuthPrefsStore {
  LegacyAuthPrefs read();

  void write(LegacyAuthPrefs prefs);
}

/// The Kotlin app's XML file, read and written in place.
final class FileAuthPrefsStore implements AuthPrefsStore {
  FileAuthPrefsStore(this.file);

  final File file;

  @override
  LegacyAuthPrefs read() => LegacyAuthPrefs.read(file);

  @override
  void write(LegacyAuthPrefs prefs) => LegacyAuthPrefs.write(file, prefs);
}

final class InMemoryAuthPrefsStore implements AuthPrefsStore {
  LegacyAuthPrefs value = const LegacyAuthPrefs();

  @override
  LegacyAuthPrefs read() => value;

  @override
  void write(LegacyAuthPrefs prefs) => value = prefs;
}

/// The app on screen (Kotlin ActivityUiHost): the plugins find the current activity themselves.
final class FlutterUiHost implements UiHost {
  const FlutterUiHost();

  static const FlutterUiHost instance = FlutterUiHost();
}

class FirebaseAuthService with AuthService {
  FirebaseAuthService({
    this._backend,
    this._webClientId = '',
    this._credentials,
    this._diagnostics,
    this._apple,
    this._email,
    this._googleNeedsWebClientId = true,
    AuthPrefsStore? prefs,
    int Function()? wallClock,
    Future<bool> Function()? isOnline,
  })  : _prefs = prefs ?? InMemoryAuthPrefsStore(),
        _wallClock = wallClock ?? (() => DateTime.now().millisecondsSinceEpoch),
        _isOnline = isOnline ?? (() async => true) {
    _ready = _init();
  }

  final AuthBackend? _backend;
  final String _webClientId;
  final CredentialRequester? _credentials;
  final SignInDiagnosticsStore? _diagnostics;
  final AppleSignInBackend? _apple;

  /// Todd's change (1.0.23): Reviewer sign-in (email + password); null = not set up.
  final EmailSignInBackend? _email;

  /// Phase 7: false on iOS, where GIDSignIn signs in with the iOS OAuth client from GoogleService-Info.plist and
  /// Firebase accepts that id token, so no web (server) client id has to be compiled in.
  final bool _googleNeedsWebClientId;
  final AuthPrefsStore _prefs;
  final int Function() _wallClock;
  final Future<bool> Function() _isOnline;
  late final Future<void> _ready;
  StreamSubscription<AuthUser?>? _sub;

  final MutableStateFlow<AuthUser?> _user = MutableStateFlow<AuthUser?>(null);
  final MutableStateFlow<String?> _problem = MutableStateFlow<String?>(null);

  @override
  late final StateFlow<AuthUser?> signedInUser = _user.asStateFlow();

  @override
  late final StateFlow<String?> lastSignInProblem = _problem.asStateFlow();

  /// Completes once the persisted session and the last problem have been read (tests).
  Future<void> get ready => _ready;

  @override
  bool get googleSignInAvailable => (_webClientId.kotlinIsNotBlank || !_googleNeedsWebClientId) && _backend != null;

  /// Phase 7: iOS builds with Firebase (the Apple backend is only passed on iOS; see cloud_services.dart).
  @override
  bool get appleSignInAvailable => _apple != null && _backend != null;

  Future<void> _init() async {
    try {
      _problem.value ??= _prefs.read().lastSignInProblem;
    } on Object {
      // Kotlin runCatching.
    }
    final AuthBackend? b = _backend;
    if (b == null) return;
    try {
      _user.value = await b.currentUser();
      _sub = b.userChanges().listen((AuthUser? u) => _user.value = u, onError: (Object _) {});
    } on Object {
      // Kotlin: "Auth state unavailable".
    }
  }

  Future<void> dispose() async => _sub?.cancel();

  @override
  Future<AuthResult> signInWithGoogle(UiHost host) async {
    // Every attempt (success too) is written for the "Sign-in details" sheet. Observes only.
    final SignInRecorder recorder = SignInRecorder(_diagnostics, _wallClock());
    String outcome = 'Interrupted';
    try {
      final AuthResult r = await _signInWithGoogle(host, recorder);
      outcome = SignInDiagnostics.outcomeOf(r);
      return r;
    } finally {
      recorder.finish(outcome);
    }
  }

  Future<AuthResult> _signInWithGoogle(UiHost host, SignInRecorder recorder) async {
    if (!googleSignInAvailable) return const AuthResultNotConfigured();
    final CredentialRequester? cm = _credentials;
    if (host is! FlutterUiHost || cm == null) return const AuthResultError(AuthMessages.noActivity);
    if (!await _isOnline()) return const AuthResultError(AuthMessages.offline);

    final GoogleCredentialFlow flow = GoogleCredentialFlow(
      webClientId: _webClientId,
      getCredential: cm.getCredential,
      onProblem: _recordProblem,
      onStep: recorder.step,
    );
    final CredentialOutcome outcome = await flow.run(signedInBefore: _prefs.read().signedInBefore);
    final PlatformCredential credential;
    switch (outcome) {
      case CredentialOutcomeGot():
        credential = outcome.credential;
      case CredentialOutcomeFailed():
        return outcome.result;
    }
    final String? idToken = credential.idToken;
    if (credential.type != PlatformCredential.googleIdTokenType || idToken == null) {
      _recordProblem('Unexpected credential (${GoogleCredentialFlow.sanitize(credential.type)})');
      return const AuthResultError(AuthMessages.wrongType);
    }
    return _firebaseSignIn(idToken, recorder);
  }

  /// Keeps the last failure (memory + prefs, so it survives a restart) for the muted line under the button.
  void _recordProblem(String? text) {
    _problem.value = text;
    try {
      final LegacyAuthPrefs p = _prefs.read();
      _prefs.write(LegacyAuthPrefs(signedInBefore: p.signedInBefore, lastSignInProblem: text));
    } on Object {
      // Kotlin runCatching.
    }
  }

  @override
  Future<AuthResult> signInWithGoogleIdToken(String idToken) => _firebaseSignIn(idToken, null);

  /// Phase 7: the one step of an Apple sign-in (sheet + Firebase in one native call), as Sign-in details shows it.
  static const String appleStep = 'apple signInWithProvider';

  /// Phase 7 (iPhone): same pattern as [signInWithGoogle]: every attempt is recorded for Sign-in details, a closed
  /// sheet says nothing, a failure leaves a short code in [lastSignInProblem] and a plain-English message.
  @override
  Future<AuthResult> signInWithApple(UiHost host) async {
    final SignInRecorder recorder = SignInRecorder(_diagnostics, _wallClock());
    String outcome = 'Interrupted';
    try {
      final AuthResult r = await _signInWithApple(host, recorder);
      outcome = SignInDiagnostics.outcomeOf(r);
      return r;
    } finally {
      recorder.finish(outcome);
    }
  }

  Future<AuthResult> _signInWithApple(UiHost host, SignInRecorder recorder) async {
    final AppleSignInBackend? apple = _apple;
    if (!appleSignInAvailable || apple == null) {
      return const AuthResultNotConfigured(message: AuthService.appleNotConfiguredMessage);
    }
    if (host is! FlutterUiHost) return const AuthResultError(AuthMessages.noActivity);
    if (!await _isOnline()) return const AuthResultError(AuthMessages.offline);
    final Stopwatch started = Stopwatch()..start();
    try {
      final AuthUser? signedIn = await apple.signInWithApple();
      recorder.step(SignInDiagnostics.ok(appleStep, started.elapsedMilliseconds));
      if (signedIn == null) return const AuthResultError(AuthMessages.generic);
      // `signedInBefore` is left alone: it only steers Google's quiet "authorised account" request.
      _user.value = signedIn;
      _recordProblem(null);
      return AuthResultSuccess(signedIn);
    } on Object catch (e) {
      try {
        recorder.step(SignInDiagnostics.failed(appleStep, e, started.elapsedMilliseconds));
      } on Object {
        // Kotlin runCatching.
      }
      final AuthResult result = AuthMessages.forAppleException(e);
      // A closed sheet is not a problem worth a line under the button (Google's slow cancel says nothing either).
      if (result is! AuthResultCancelled) _recordProblem('Apple: ${GoogleCredentialFlow.shortCode(e)}');
      return result;
    }
  }

  /// Todd's change (1.0.23): Reviewer sign-in. Not written to Sign-in details or [lastSignInProblem] (those are about
  /// Google), and nothing here logs the email, the password or Firebase's own message. After a success the normal
  /// auth stream carries on (sync starts, Settings shows the account), exactly as after Google.
  @override
  Future<AuthResult> signInWithEmailAndPassword(String email, String password) async {
    final EmailSignInBackend? b = _email;
    if (b == null || _backend == null) return const AuthResultNotConfigured(message: EmailSignInMessages.notSetUp);
    final String address = email.trim();
    if (address.isEmpty || !address.contains('@')) return const AuthResultError(EmailSignInMessages.badEmail);
    if (password.isEmpty) return const AuthResultError(EmailSignInMessages.noMatch);
    try {
      if (!await _isOnline()) return const AuthResultError(EmailSignInMessages.offline);
      final AuthUser? signedIn = await b.signInWithEmailAndPassword(address, password);
      if (signedIn == null) return const AuthResultError(EmailSignInMessages.generic);
      _user.value = signedIn;
      return AuthResultSuccess(signedIn);
    } on Object catch (e) {
      return AuthMessages.forEmailException(e);
    }
  }

  /// Kotlin FIREBASE_STEP.
  static const String firebaseStep = 'firebase signInWithCredential';

  Future<AuthResult> _firebaseSignIn(String idToken, SignInRecorder? recorder) async {
    final AuthBackend? fb = _backend;
    if (fb == null) return const AuthResultNotConfigured();
    final Stopwatch started = Stopwatch()..start();
    try {
      final AuthUser? signedIn = await fb.signInWithGoogleIdToken(idToken);
      recorder?.step(SignInDiagnostics.ok(firebaseStep, started.elapsedMilliseconds));
      if (signedIn == null) return const AuthResultError(AuthMessages.generic);
      try {
        final LegacyAuthPrefs p = _prefs.read();
        _prefs.write(LegacyAuthPrefs(signedInBefore: true, lastSignInProblem: p.lastSignInProblem));
      } on Object {
        // Kotlin's apply() never throws to the caller.
      }
      _user.value = signedIn;
      _recordProblem(null);
      return AuthResultSuccess(signedIn);
    } on Object catch (e) {
      if (recorder != null) {
        try {
          recorder.step(SignInDiagnostics.failed(firebaseStep, e, started.elapsedMilliseconds));
        } on Object {
          // Kotlin runCatching.
        }
      }
      _recordProblem('Firebase: ${GoogleCredentialFlow.shortCode(e)}');
      return AuthMessages.forFirebaseException(e);
    }
  }

  static const Duration _clearTimeout = Duration(milliseconds: 3000);

  @override
  Future<void> signOut() async {
    try {
      await _backend?.signOut();
    } on Object {
      // Kotlin runCatching.
    }
    _user.value = null;
    // Clears Credential Manager's remembered account so the next sign-in shows the picker again. Bounded.
    try {
      await _credentials?.clearCredentialState().timeout(_clearTimeout);
    } on Object {
      // Kotlin logs "clearCredentialState: ..." (a timeout included).
    }
  }
}
