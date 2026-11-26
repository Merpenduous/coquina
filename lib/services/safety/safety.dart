// 1.0.13 store readiness (Play User Generated Content policy, App Store 1.2): reporting and blocking.
//
//   reports/{id}                {reporterUid, targetType, targetPath, targetOwnerUid, reason, note, excerpt, kind,
//                                createdAt, status}: create-only from the app (firestore.rules); Todd reads them with
//                                Claude/firebase/tools/feedback-digest.js (Admin SDK) and in the console.
//   users/{uid}/blocked/{other} {name, at}: the person's own list (their own tree, which the rules already let them
//                                write). A blocked person's ideas and shared group recipes are hidden for them.
//
// Against a server whose rules have no `reports` match yet, a report fails with permission-denied and the app says
// "couldn't send"; nothing else breaks.
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:meta/meta.dart';

import '../../domain/cloud_contracts.dart';
import '../../domain/kotlin_compat.dart';
import '../firebase/firebase_provider.dart';

enum ReportReason {
  offensive('offensive', 'Hateful or offensive'),
  harassment('harassment', 'Bullying or harassment'),
  sexual('sexual', 'Sexual content'),
  dangerous('dangerous', 'Violent, dangerous or illegal'),
  spam('spam', 'Spam or advertising'),
  wrongAnswer('wrong', 'Wrong or unsafe answer'),
  other('other', 'Something else');

  const ReportReason(this.wire, this.label);

  final String wire;
  final String label;

  /// What a person can pick for [target] (an answer from advanced features can also be just wrong).
  static List<ReportReason> forTarget(ReportTarget target) => target == ReportTarget.aiAnswer
      ? const <ReportReason>[wrongAnswer, offensive, sexual, dangerous, other]
      : const <ReportReason>[offensive, harassment, sexual, dangerous, spam, other];
}

enum ReportTarget {
  idea('idea'),
  groupRecipe('groupRecipe'),
  group('group'),
  aiAnswer('aiAnswer');

  const ReportTarget(this.wire);

  final String wire;
}

abstract final class ReportLimits {
  static const int note = 500;
  static const int excerpt = 2000;
  static const int path = 300;
}

@immutable
final class ContentReport {
  const ContentReport({
    required this.target,
    required this.targetPath,
    this.targetOwnerUid,
    this.reason = ReportReason.other,
    this.note = '',
    this.excerpt = '',
    this.kind = '',
  });

  final ReportTarget target;

  /// e.g. `ideas/abc`, `groups/g/recipes/r`, `ai/simplify`.
  final String targetPath;
  final String? targetOwnerUid;
  final ReportReason reason;
  final String note;

  /// For an advanced features answer: the start of the answer, so Todd can see what was wrong.
  final String excerpt;

  /// The advanced feature (`simplify`, `tidy`, ...), for an answer.
  final String kind;

  ContentReport withReason(ReportReason r, String note) => ContentReport(
        target: target,
        targetPath: targetPath,
        targetOwnerUid: targetOwnerUid,
        reason: r,
        note: note,
        excerpt: excerpt,
        kind: kind,
      );

  Map<String, Object?> fields(String reporterUid) => <String, Object?>{
        'reporterUid': reporterUid,
        'targetType': target.wire,
        'targetPath': targetPath.take(ReportLimits.path),
        'targetOwnerUid': targetOwnerUid,
        'reason': reason.wire,
        'note': note.trim().take(ReportLimits.note),
        'excerpt': excerpt.take(ReportLimits.excerpt),
        'kind': kind.take(20),
        'status': 'new',
      };
}

class SafetyProblem implements Exception {
  const SafetyProblem(this.message);

  final String message;

  @override
  String toString() => 'SafetyProblem($message)';
}

abstract class SafetyRemote {
  Future<void> report(String uid, ContentReport r);

  /// uid -> the name shown when they were blocked.
  Stream<Map<String, String>> watchBlocked(String uid);

  Future<void> block(String uid, String other, String name);

  Future<void> unblock(String uid, String other);
}

class FirestoreSafetyRemote implements SafetyRemote {
  FirestoreSafetyRemote(this._firebase);

  final FirebaseProvider _firebase;

  FirebaseFirestore get _db => _firebase.firestore;

  @override
  Future<void> report(String uid, ContentReport r) async {
    try {
      await _db
          .collection('reports')
          .add(<String, Object?>{...r.fields(uid), 'createdAt': FieldValue.serverTimestamp()})
          .timeout(const Duration(seconds: 15));
    } on Object {
      throw const SafetyProblem("Couldn't send the report just now. Check your connection, or email "
          'todd@bluegrass.digital.');
    }
  }

  @override
  Stream<Map<String, String>> watchBlocked(String uid) => _db.collection('users/$uid/blocked').snapshots().map(
        (QuerySnapshot<Map<String, dynamic>> s) => <String, String>{
          for (final QueryDocumentSnapshot<Map<String, dynamic>> d in s.docs) d.id: (d.data()['name'] as String?) ?? '',
        },
      );

  @override
  Future<void> block(String uid, String other, String name) async {
    try {
      await _db.doc('users/$uid/blocked/$other').set(<String, Object?>{
        'name': name.take(60),
        'at': FieldValue.serverTimestamp(),
      });
    } on Object {
      throw const SafetyProblem("Couldn't block them just now. Try again in a moment.");
    }
  }

  @override
  Future<void> unblock(String uid, String other) async {
    try {
      await _db.doc('users/$uid/blocked/$other').delete();
    } on Object {
      throw const SafetyProblem("Couldn't unblock them just now. Try again in a moment.");
    }
  }
}

/// Tests and builds without Firebase.
class InMemorySafetyRemote implements SafetyRemote {
  final List<(String, ContentReport)> reports = <(String, ContentReport)>[];
  final Map<String, Map<String, String>> blocked = <String, Map<String, String>>{};
  final StreamController<void> _changed = StreamController<void>.broadcast();

  /// Set to make the next report fail (tests).
  bool failReports = false;

  @override
  Future<void> report(String uid, ContentReport r) async {
    if (failReports) throw const SafetyProblem("Couldn't send the report just now.");
    reports.add((uid, r));
  }

  // A plain controller, not async*: cancelling an async* stream parked on `await for` never completes, which hung
  // every CloudServices.close() in the tests.
  @override
  Stream<Map<String, String>> watchBlocked(String uid) {
    late final StreamController<Map<String, String>> out;
    StreamSubscription<void>? sub;
    Map<String, String> now() => Map<String, String>.of(blocked[uid] ?? const <String, String>{});
    out = StreamController<Map<String, String>>(
      onListen: () {
        out.add(now());
        sub = _changed.stream.listen((_) => out.add(now()));
      },
      onCancel: () => sub?.cancel(),
    );
    return out.stream;
  }

  @override
  Future<void> block(String uid, String other, String name) async {
    (blocked[uid] ??= <String, String>{})[other] = name;
    _changed.add(null);
  }

  @override
  Future<void> unblock(String uid, String other) async {
    blocked[uid]?.remove(other);
    _changed.add(null);
  }
}

/// The signed-in person's block list, kept current, and the actions. One per [CloudServices].
class Safety {
  Safety({required this._auth, required this._remote}) {
    _authSub = _auth.signedInUser.stream.listen((_) => _follow());
    _follow();
  }

  final AuthService _auth;
  final SafetyRemote? Function() _remote;
  late final StreamSubscription<AuthUser?> _authSub;
  StreamSubscription<Map<String, String>>? _sub;
  String? _forUid;

  final MutableStateFlow<Map<String, String>> _blocked = MutableStateFlow<Map<String, String>>(const <String, String>{});

  /// uid -> name of everyone the signed-in person blocked (empty while signed out).
  late final StateFlow<Map<String, String>> blocked = _blocked.asStateFlow();

  bool isBlocked(String? uid) => uid != null && _blocked.value.containsKey(uid);

  void _follow() {
    final String? uid = _auth.signedInUser.value?.uid;
    if (uid == _forUid && (_sub != null || uid == null)) return;
    _forUid = uid;
    unawaited(_sub?.cancel());
    _sub = null;
    _blocked.value = const <String, String>{};
    final SafetyRemote? r = uid == null ? null : _remote();
    if (r == null || uid == null) return;
    _sub = r.watchBlocked(uid).listen((Map<String, String> m) {
      if (_forUid == uid) _blocked.value = Map<String, String>.unmodifiable(m);
    }, onError: (Object _) {});
  }

  SafetyRemote _need() {
    final SafetyRemote? r = _remote();
    if (r == null) throw const SafetyProblem("This isn't available in this build.");
    return r;
  }

  String _uid() => _auth.signedInUser.value?.uid ?? (throw const SafetyProblem('Sign in (Settings) first.'));

  Future<void> report(ContentReport r) => _need().report(_uid(), r);

  Future<void> block(String other, String name) async {
    final String me = _uid();
    if (other == me) throw const SafetyProblem("You can't block yourself.");
    await _need().block(me, other, name);
    // Hidden at once, before the listener catches up.
    _blocked.value = Map<String, String>.unmodifiable(<String, String>{..._blocked.value, other: name});
  }

  Future<void> unblock(String other) async {
    await _need().unblock(_uid(), other);
    _blocked.value = Map<String, String>.unmodifiable(Map<String, String>.of(_blocked.value)..remove(other));
  }

  /// Never waits on a remote's stream to finish cancelling (a Firestore listener can take its time).
  Future<void> dispose() async {
    unawaited(_authSub.cancel());
    unawaited(_sub?.cancel());
    _sub = null;
  }
}
