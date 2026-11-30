// App 1.0.45: the krogerToken callable (firebase/functions/lib/kroger.js) on the real Firebase.
import 'dart:async';
import 'dart:io';

import 'package:cloud_functions/cloud_functions.dart';

import '../firebase/firebase_provider.dart';
import 'kroger_api.dart';

class FunctionsKrogerServer implements KrogerServer {
  FunctionsKrogerServer(this._firebase);

  final FirebaseProvider _firebase;
  static const int timeoutS = 30;
  static const String offline = "Couldn't reach Coquina. Check the connection and try again.";

  @override
  Future<Map<String, Object?>> call(String action, [Map<String, Object?> data = const <String, Object?>{}]) async {
    try {
      final HttpsCallable ref = _firebase.functions
          .httpsCallable('krogerToken', options: HttpsCallableOptions(timeout: const Duration(seconds: timeoutS)));
      final HttpsCallableResult<Object?> r = await ref
          .call<Object?>(<String, Object?>{...data, 'action': action}).timeout(const Duration(seconds: timeoutS + 5));
      final Object? d = r.data;
      return d is Map ? <String, Object?>{for (final MapEntry<Object?, Object?> e in d.entries) '${e.key}': e.value} : const <String, Object?>{};
    } on FirebaseFunctionsException catch (e) {
      // not-found: the function isn't deployed yet; permission-denied: Kroger isn't on for this account.
      throw KrogerProblem(e.code == 'unauthenticated' ? 'Sign in to use Kroger.' : (e.message ?? "Kroger isn't available."),
          needsSignIn: false);
    } on TimeoutException {
      throw const KrogerProblem(offline);
    } on IOException {
      throw const KrogerProblem(offline);
    }
  }
}
