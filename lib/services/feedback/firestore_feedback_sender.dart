// Port of core/feedback/FirestoreFeedbackSender.kt: writes one `feedback/{autoId}` doc. The write is NOT awaited:
// Firestore's persistent cache holds it as a pending write and sends it when the phone is online, so the sheet can say
// "Thanks, sent" at once. Works signed out (the rules allow create with uid/email null). The key set and sizes come
// from FeedbackPayload.toFields() and must match firestore.rules exactly (+ createdAt = server time).
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../../domain/feedback/feedback.dart';
import '../firebase/firebase_provider.dart';

/// Starts one write of `collection/{autoId}` = [fields] and does not wait for it. Throwing = could not even queue it.
typedef FeedbackWrite = void Function(String collection, Map<String, Object?> fields);

class FirestoreFeedbackSender implements FeedbackSender {
  /// [isAvailable] false = no Firebase in this build; [write] does the plugin call ([firestoreWrite] in the app).
  FirestoreFeedbackSender({required this._isAvailable, required this._write});

  /// The app's sender over FirebaseProvider.firestore.
  factory FirestoreFeedbackSender.of(FirebaseProvider firebase) =>
      FirestoreFeedbackSender(isAvailable: () => firebase.isAvailable, write: firestoreWrite(() => firebase.firestore));

  final bool Function() _isAvailable;
  final FeedbackWrite _write;

  /// The value written as `createdAt` (server time: the rules require `createdAt == request.time`).
  static Object get serverTimestamp => FieldValue.serverTimestamp();

  @override
  Future<FeedbackSendResult> send(FeedbackPayload payload) async {
    if (!_isAvailable()) return const FeedbackSendResultNotConfigured();
    try {
      final Map<String, Object?> fields = <String, Object?>{...payload.toFields(), 'createdAt': serverTimestamp};
      _write(FeedbackLimits.collection, fields);
      return const FeedbackSendResultSent();
    } on Exception {
      // Kotlin logs "feedback not queued: <class>" (never the message text).
      return const FeedbackSendResultFailed();
    }
  }

  /// `collection(c).doc().set(fields)`, not awaited; a later rejection is only swallowed (Kotlin only logs it: the
  /// person was already thanked, and a rules rejection means payload and rules disagree, a bug for us).
  static FeedbackWrite firestoreWrite(FirebaseFirestore Function() firestore) => (String collection, Map<String, Object?> fields) {
        unawaited(firestore().collection(collection).doc().set(fields).then((_) {}, onError: (Object _) {}));
      };
}
