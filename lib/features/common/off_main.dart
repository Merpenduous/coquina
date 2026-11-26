// 1.0.12 (the 1.0.11 freeze): whole-box work (scoring suggestions, finding duplicates) runs in another isolate so the
// screen keeps answering. [fn] must be a top-level or static function and [arg] plain data: only they are sent.
//
// Under `flutter test` it runs in place: a widget test's fake clock never lets another isolate answer.
import 'package:flutter/foundation.dart' show ComputeCallback, compute;

import '../../services/firebase/firebase_provider.dart';

Future<R> offMain<A, R>(ComputeCallback<A, R> fn, A arg) async =>
    FirebaseProvider.isUnderTests ? fn(arg) : compute<A, R>(fn, arg);
