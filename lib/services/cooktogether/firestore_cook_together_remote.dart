// Port of core/cooktogether/FirestoreCookTogetherRemote.kt: Cook Together on Firestore, listeners and plain writes only
// (no Cloud Functions). Writes are awaited for [writeWaitMs] only: a rules refusal comes back in that window, an
// offline phone keeps the write queued. A session start is the exception: it waits for the server ([startWaitMs]) or
// is withdrawn ([awaitServer]).
//
// Dart difference: Kotlin reads documents with ServerTimestampBehavior.ESTIMATE. cloud_firestore's snapshots() always
// use NONE, so a server time still pending (our own fresh write) reads as null and parses as `now()` (the parsers'
// fallback), which is what ESTIMATE would give within a few milliseconds.
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../../domain/cooktogether/cook_together.dart';
import '../../domain/kotlin_compat.dart';
import '../firebase/firebase_provider.dart';
import 'cook_together_docs.dart';

class FirestoreCookTogetherRemote implements CookTogetherRemote {
  FirestoreCookTogetherRemote(this._firebase, {int Function()? now})
      : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final FirebaseProvider _firebase;
  final int Function() _now;

  FirebaseFirestore get _db => _firebase.firestore;

  static Exception _asException(Object e) => e is Exception ? e : Exception(e.toString());

  @override
  AutoCloseable listenOpenSessions(
    String groupId,
    void Function(List<CookSession>) onSessions,
    void Function(Exception) onError,
  ) {
    final StreamSubscription<QuerySnapshot<Map<String, dynamic>>> sub = _db
        .collection(CookTogetherDocs.sessionsPath(groupId))
        // endsAt only (not status too): one range field needs no composite index, and a session the host never ended
        // stops being downloaded once it is past endsAt. Status is filtered by listedSessions.
        .where('endsAt', isGreaterThan: Timestamp.fromMillisecondsSinceEpoch(_now()))
        .snapshots()
        .listen(
      (QuerySnapshot<Map<String, dynamic>> snap) {
        final List<CookSession> parsed = <CookSession>[
          for (final QueryDocumentSnapshot<Map<String, dynamic>> d in snap.docs)
            if (CookTogetherDocs.parseSession(groupId, d.id, d.data(), _now()) case final CookSession s) s,
        ];
        onSessions(listedSessions(parsed, _now()));
      },
      onError: (Object e) => onError(_asException(e)),
    );
    return AutoCloseable(() => unawaited(sub.cancel()));
  }

  @override
  AutoCloseable listenSession(
    String groupId,
    String sessionId,
    void Function(CookSession?) onSession,
    void Function(Exception) onError,
  ) {
    final StreamSubscription<DocumentSnapshot<Map<String, dynamic>>> sub =
        _db.collection(CookTogetherDocs.sessionsPath(groupId)).doc(sessionId).snapshots().listen(
      (DocumentSnapshot<Map<String, dynamic>> snap) {
        onSession(snap.exists
            ? CookTogetherDocs.parseSession(groupId, snap.id, snap.data() ?? const <String, Object?>{}, _now())
            : null);
      },
      onError: (Object e) => onError(_asException(e)),
    );
    return AutoCloseable(() => unawaited(sub.cancel()));
  }

  @override
  AutoCloseable listenProgress(
    String groupId,
    String sessionId,
    void Function(List<CookProgress>) onProgress,
    void Function(Exception) onError,
  ) {
    final StreamSubscription<QuerySnapshot<Map<String, dynamic>>> sub =
        _db.collection(CookTogetherDocs.progressPath(groupId, sessionId)).snapshots().listen(
      (QuerySnapshot<Map<String, dynamic>> snap) {
        onProgress(<CookProgress>[
          for (final QueryDocumentSnapshot<Map<String, dynamic>> d in snap.docs)
            if (CookTogetherDocs.parseProgress(d.id, d.data(), _now()) case final CookProgress p) p,
        ]);
      },
      onError: (Object e) => onError(_asException(e)),
    );
    return AutoCloseable(() => unawaited(sub.cancel()));
  }

  @override
  Future<String> startSession(
    String groupId,
    String recipeId,
    SessionRecipe recipe,
    String hostUid,
    String hostName,
    int endsAt,
  ) async {
    final DocumentReference<Map<String, dynamic>> ref = _db.collection(CookTogetherDocs.sessionsPath(groupId)).doc();
    final Future<void> write =
        ref.set(CookTogetherDocs.sessionData(recipeId, recipe, hostUid, hostName, endsAt, FieldValue.serverTimestamp()));
    // Unlike progress, a start must reach the server: a queued start shows the host a session no cook can see, and
    // lands (or is refused) whenever the phone reconnects. Not confirmed in time: withdraw it and say so.
    await awaitServer(startWaitMs, write: () => _mapErrors(startRefused, () => write), withdraw: () {
      unawaited(ref.delete().then((_) {}, onError: (Object _) {}));
    });
    return ref.id;
  }

  @override
  Future<void> endSession(String groupId, String sessionId) => _settle(_db
      .collection(CookTogetherDocs.sessionsPath(groupId))
      .doc(sessionId)
      .update(<String, Object?>{'status': CookSessionStatus.ended.wire}));

  @override
  Future<void> writeProgress(String groupId, String sessionId, String uid, ProgressUpdate update) => _settle(_db
      .collection(CookTogetherDocs.progressPath(groupId, sessionId))
      .doc(uid)
      .set(CookTogetherDocs.progressData(update, FieldValue.serverTimestamp())));

  static Future<void> _settle(Future<void> task) => _mapErrors(refused, () async {
        try {
          await task.timeout(const Duration(milliseconds: writeWaitMs));
        } on TimeoutException {
          task.ignore();
        }
      });

  static Future<T> _mapErrors<T>(String refusedMessage, Future<T> Function() block) async {
    try {
      return await block();
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') throw CookTogetherException(refusedMessage);
      throw CookTogetherException(generic);
    }
  }

  static const int writeWaitMs = 4000;
  static const int startWaitMs = 10000;
  static const String offline = "You're offline, so the session didn't start. Try again when you have a connection.";
  static const String startRefused =
      "The server didn't allow starting the session. Check that your phone's date and time are set automatically.";
  static const String refused = "The server didn't allow that. Is the session still open?";
  static const String generic = 'Something went wrong. Try again in a minute.';

  /// Runs [write] for at most [waitMs]. When it has not finished by then, [withdraw] is called (fire and forget: it
  /// cancels the queued write) and the caller gets [offline]. Errors from [write] pass through.
  static Future<void> awaitServer(int waitMs, {required Future<void> Function() write, required void Function() withdraw}) async {
    final Future<void> running = write();
    try {
      await running.timeout(Duration(milliseconds: waitMs));
    } on TimeoutException {
      running.ignore();
      try {
        withdraw();
      } on Object {
        // Kotlin runCatching(withdraw).
      }
      throw CookTogetherException(offline);
    }
  }
}
