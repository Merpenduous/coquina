// Credential Manager on Android, request for request as the Kotlin app made them. google_sign_in 7's public API
// (authenticate / attemptLightweightAuthentication) chains and folds the requests differently (a NoCredential becomes
// null, the lightweight call falls through to a second sheet by itself), which would change GoogleCredentialFlow's
// fast-cancel fallback. Its Android host API takes exactly Kotlin's options, so this calls that directly:
//   useButtonFlow true                          = GetSignInWithGoogleOption
//   useButtonFlow false + filter/autoSelect     = GetGoogleIdOption
// The failure type comes back as an enum plus the exception message; it is turned into the matching androidx class
// (CredentialException) so the flow's messages and diagnostics are Kotlin's.
//
// TODO(phase 7, iOS): GoogleSignIn on iOS has no Credential Manager; use package:google_sign_in's authenticate() there.
// ignore: implementation_imports
import 'package:google_sign_in_android/src/messages.g.dart' as pigeon;

import 'credential_types.dart';
import 'firebase_auth_service.dart';

class AndroidCredentialRequester implements CredentialRequester {
  AndroidCredentialRequester({pigeon.GoogleSignInApi? api}) : _api = api ?? pigeon.GoogleSignInApi();

  final pigeon.GoogleSignInApi _api;

  @override
  Future<PlatformCredential> getCredential(CredentialOption option) async {
    final bool button = option is SignInWithGoogleOption;
    final GoogleIdOption? id = option is GoogleIdOption ? option : null;
    final pigeon.GetCredentialResult r = await _api.getCredential(pigeon.GetCredentialRequestParams(
      useButtonFlow: button,
      googleIdOptionParams: pigeon.GetCredentialRequestGoogleIdOptionParams(
        filterToAuthorized: id?.filterByAuthorizedAccounts ?? false,
        autoSelectEnabled: id?.autoSelectEnabled ?? false,
      ),
      serverClientId: option.serverClientId,
    ));
    switch (r) {
      case pigeon.GetCredentialSuccess():
        return PlatformCredential(PlatformCredential.googleIdTokenType, idToken: r.credential.idToken);
      case pigeon.GetCredentialFailure():
        final String? m = r.message;
        switch (r.type) {
          case pigeon.GetCredentialFailureType.unexpectedCredentialType:
            // The Kotlin service answers "Please pick a Google account" for a non-Google credential.
            return PlatformCredential(m ?? 'unexpected credential');
          case pigeon.GetCredentialFailureType.canceled:
            throw CredentialException(CredentialFailureKind.cancelled, m);
          case pigeon.GetCredentialFailureType.noCredential:
            throw CredentialException(CredentialFailureKind.noCredential, m);
          case pigeon.GetCredentialFailureType.interrupted:
            throw CredentialException(CredentialFailureKind.interrupted, m);
          case pigeon.GetCredentialFailureType.providerConfigurationIssue:
            throw CredentialException(CredentialFailureKind.providerConfiguration, m);
          case pigeon.GetCredentialFailureType.unsupported:
            throw CredentialException(CredentialFailureKind.unsupported, m);
          case pigeon.GetCredentialFailureType.unknown:
          case pigeon.GetCredentialFailureType.noActivity:
          case pigeon.GetCredentialFailureType.missingServerClientId:
            throw CredentialException(CredentialFailureKind.unknown, m ?? r.type.name);
        }
    }
  }

  @override
  Future<void> clearCredentialState() => _api.clearCredentialState();
}
