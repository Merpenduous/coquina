// Port of core/ai/AiCallable.kt: the one seam between Cloud Functions and the app's callers (the AI gateway, which is
// the second half of Phase 4, and FunctionsAccountDeletion): call a callable by name. Host tests pass a closure;
// the app uses [FirebaseAiCallable]. Implementations throw [AiCallException] (never a raw Firebase type).
import 'dart:async';
import 'dart:io';

import 'package:cloud_functions/cloud_functions.dart';

import '../auth/app_check_diagnostics.dart';
import '../diagnostics/throwable_info.dart';
import '../firebase/firebase_provider.dart';

/// Kotlin `fun interface AiCallable { suspend fun call(name, data, timeoutSeconds): Any? }`.
typedef AiCallable = Future<Object?> Function(String name, Map<String, Object?>? data, int timeoutSeconds);

/// Why a callable failed, reduced to what callers need to choose a friendly message. NOT_DEPLOYED = the callable does
/// not exist on the server yet (NOT_FOUND / UNIMPLEMENTED). TIMEOUT = the callable's own deadline passed.
enum AiCallError {
  unauthenticated('UNAUTHENTICATED'),
  permissionDenied('PERMISSION_DENIED'),
  resourceExhausted('RESOURCE_EXHAUSTED'),
  invalidArgument('INVALID_ARGUMENT'),
  unavailable('UNAVAILABLE'),
  notDeployed('NOT_DEPLOYED'),
  timeout('TIMEOUT'),
  other('OTHER'),

  /// 1.0.12 server: the answer came but failed the server's own check (`unavailable` + details.reason "refused").
  refused('REFUSED'),

  /// 1.0.12 server: the model itself did not answer (`unavailable` + details.reason "model").
  modelDown('MODEL_DOWN');

  const AiCallError(this.wire);

  /// The Kotlin enum name.
  final String wire;

  @override
  String toString() => wire;
}

/// Never carries a token or server text that could hold one; [error] is all callers read.
class AiCallException extends ThrowableInfo {
  AiCallException(this.error, [ThrowableInfo? cause])
      : super('digital.bluegrass.coquina.core.ai.AiCallException', error.wire, cause);

  final AiCallError error;
}

/// Real callable over FirebaseProvider.functions (us-central1; the emulator with USE_EMULATORS).
class FirebaseAiCallable {
  FirebaseAiCallable(this._firebase);

  final FirebaseProvider _firebase;

  Future<Object?> call(String name, Map<String, Object?>? data, int timeoutSeconds) async {
    if (!_firebase.isAvailable) throw AiCallException(AiCallError.unavailable);
    // 0.2.8: each outcome is noted (in memory) for Settings > Sign-in details > App Check.
    try {
      final HttpsCallable ref = _firebase.functions
          .httpsCallable(name, options: HttpsCallableOptions(timeout: Duration(seconds: timeoutSeconds)));
      final HttpsCallableResult<Object?> result = await ref.call<Object?>(data);
      AppCheckDiagnostics.recordAiOk(name);
      return result.data;
    } on FirebaseFunctionsException catch (e) {
      final AiCallError error = withDetails(mapCode(e.code), e.details);
      final ThrowableInfo info = ThrowableInfo('com.google.firebase.functions.FirebaseFunctionsException', e.message);
      AppCheckDiagnostics.recordAiError(name, '${error.wire} (${codeName(e.code)})', info);
      throw AiCallException(error, info);
    } on IOException catch (e) {
      final ThrowableInfo info = ThrowableInfo.of(e);
      AppCheckDiagnostics.recordAiError(name, AiCallError.unavailable.wire, info);
      throw AiCallException(AiCallError.unavailable, info);
    } on Object catch (e) {
      AppCheckDiagnostics.recordAiError(name, 'UNEXPECTED', e);
      rethrow;
    }
  }

  /// A 1.0.12 server says why an `unavailable` happened; older servers (and real network trouble) send no details.
  static AiCallError withDetails(AiCallError error, Object? details) {
    if (error != AiCallError.unavailable || details is! Map) return error;
    return switch (details['reason']) {
      'refused' => AiCallError.refused,
      'model' => AiCallError.modelDown,
      _ => error,
    };
  }

  /// Flutter's code ("permission-denied") as the Android SDK's enum name ("PERMISSION_DENIED").
  static String codeName(String code) => code.replaceAll('-', '_').toUpperCase();

  static AiCallError mapCode(String code) => switch (code) {
        'unauthenticated' => AiCallError.unauthenticated,
        'permission-denied' => AiCallError.permissionDenied,
        'resource-exhausted' => AiCallError.resourceExhausted,
        'invalid-argument' => AiCallError.invalidArgument,
        'not-found' || 'unimplemented' => AiCallError.notDeployed,
        'deadline-exceeded' => AiCallError.timeout,
        'unavailable' || 'cancelled' || 'internal' => AiCallError.unavailable,
        _ => AiCallError.other,
      };
}
