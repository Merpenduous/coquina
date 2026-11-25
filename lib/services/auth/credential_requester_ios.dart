// Phase 7 (iPhone): Google sign-in on iOS. There is no Credential Manager, so package:google_sign_in's public API
// (GIDSignIn underneath) answers GoogleCredentialFlow's requests:
//   GoogleIdOption(filterByAuthorizedAccounts: true)  = attemptLightweightAuthentication() (the remembered account,
//                                                       no sheet); none -> NoCredential, so the flow goes on
//   SignInWithGoogleOption / plain GoogleIdOption      = authenticate() (Google's sheet)
// GoogleSignInException codes become the androidx classes the flow and AuthMessages already know.
//
// Needs, at build time (codemagic.yaml does both; neither is in git): ios/Runner/GoogleService-Info.plist (CLIENT_ID,
// read by google_sign_in_ios) and its REVERSED_CLIENT_ID as a CFBundleURLTypes scheme in Info.plist. Without the URL
// scheme GIDSignIn raises an Objective-C exception on the first sign-in, which is why the build fails without it.
import 'package:google_sign_in/google_sign_in.dart';

import 'credential_types.dart';
import 'firebase_auth_service.dart';

/// The calls this file makes, so the mapping is tested on the host without the plugin.
abstract interface class GoogleSignInApi {
  Future<void> initialize({String? serverClientId});

  /// Null = no remembered account.
  Future<String?> lightweightIdToken();

  /// The id token of the account picked in Google's sheet.
  Future<String?> authenticateIdToken();

  Future<void> signOut();
}

/// package:google_sign_in 7 (GoogleSignIn.instance).
class PluginGoogleSignInApi implements GoogleSignInApi {
  const PluginGoogleSignInApi();

  @override
  Future<void> initialize({String? serverClientId}) => GoogleSignIn.instance.initialize(serverClientId: serverClientId);

  @override
  Future<String?> lightweightIdToken() async {
    final Future<GoogleSignInAccount?>? attempt =
        GoogleSignIn.instance.attemptLightweightAuthentication(reportAllExceptions: true);
    final GoogleSignInAccount? account = attempt == null ? null : await attempt;
    return account?.authentication.idToken;
  }

  @override
  Future<String?> authenticateIdToken() async => (await GoogleSignIn.instance.authenticate()).authentication.idToken;

  @override
  Future<void> signOut() => GoogleSignIn.instance.signOut();
}

class IosCredentialRequester implements CredentialRequester {
  IosCredentialRequester({this._api = const PluginGoogleSignInApi()});

  final GoogleSignInApi _api;
  Future<void>? _initialized;
  String? _initializedFor;

  Future<void> _init(String serverClientId) {
    // GoogleSignIn may be initialised once per process; the web client id never changes within a build.
    if (_initialized != null && _initializedFor == serverClientId) return _initialized!;
    _initializedFor = serverClientId;
    return _initialized = _api.initialize(serverClientId: serverClientId.isEmpty ? null : serverClientId);
  }

  @override
  Future<PlatformCredential> getCredential(CredentialOption option) async {
    try {
      await _init(option.serverClientId);
      final bool quiet = option is GoogleIdOption && option.filterByAuthorizedAccounts;
      final String? idToken = quiet ? await _api.lightweightIdToken() : await _api.authenticateIdToken();
      if (idToken == null) {
        if (quiet) throw CredentialException(CredentialFailureKind.noCredential, 'No remembered Google account');
        throw CredentialException(CredentialFailureKind.unknown, 'Google returned no id token');
      }
      return PlatformCredential(PlatformCredential.googleIdTokenType, idToken: idToken);
    } on GoogleSignInException catch (e) {
      throw exceptionFor(e);
    }
  }

  /// GoogleSignInExceptionCode -> the androidx class GoogleCredentialFlow / AuthMessages switch on.
  static CredentialException exceptionFor(GoogleSignInException e) {
    final String? m = e.description;
    return switch (e.code) {
      GoogleSignInExceptionCode.canceled => CredentialException(CredentialFailureKind.cancelled, m),
      GoogleSignInExceptionCode.interrupted => CredentialException(CredentialFailureKind.interrupted, m),
      GoogleSignInExceptionCode.clientConfigurationError ||
      GoogleSignInExceptionCode.providerConfigurationError =>
        CredentialException(CredentialFailureKind.providerConfiguration, m),
      GoogleSignInExceptionCode.uiUnavailable => CredentialException(CredentialFailureKind.unsupported, m),
      GoogleSignInExceptionCode.userMismatch ||
      GoogleSignInExceptionCode.unknownError =>
        CredentialException(CredentialFailureKind.unknown, m ?? e.code.name),
    };
  }

  @override
  Future<void> clearCredentialState() => _api.signOut();
}
