// Family on Firestore + the callables in Claude/firebase/functions/families.js. Membership is never written from here
// (the rules refuse it): create, invite, join, leave and the entitlement check are callables. Recipe snapshots and
// wishes are plain writes that Firestore's offline cache queues; a write is only awaited briefly, like the groups.
import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';

import '../../domain/family/family.dart';
import '../../domain/kotlin_compat.dart';
import '../firebase/firebase_provider.dart';

class FirestoreFamilyRemote implements FamilyRemote {
  FirestoreFamilyRemote(this._firebase, {int Function()? now})
      : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final FirebaseProvider _firebase;
  final int Function() _now;

  static const int writeWaitMs = 4000;
  static const int callTimeoutS = 20;
  static const String offline = "Can't reach Coquina right now. Check the connection and try again.";

  FirebaseFirestore get _db => _firebase.firestore;

  static Exception _asException(Object e) => e is Exception ? e : Exception(e.toString());

  @override
  AutoCloseable listenFamily(String uid, void Function(Family?) onFamily, void Function(Exception) onError) {
    StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? familySub;
    String? watching;
    final StreamSubscription<DocumentSnapshot<Map<String, dynamic>>> memberSub =
        _db.collection('familyMembers').doc(uid).snapshots().listen(
      (DocumentSnapshot<Map<String, dynamic>> snap) {
        final Object? fid = snap.data()?['familyId'];
        final String? id = fid is String && fid.isNotEmpty ? fid : null;
        if (id == watching) return;
        watching = id;
        unawaited(familySub?.cancel());
        familySub = null;
        if (id == null) {
          onFamily(null);
          return;
        }
        familySub = _db.collection('families').doc(id).snapshots().listen(
          (DocumentSnapshot<Map<String, dynamic>> f) => onFamily(f.exists ? parseFamily(f.id, f.data()!) : null),
          // Removed meanwhile: the rules stop the read before familyMembers says so. Treat it as no family.
          onError: (Object e) => onFamily(null),
        );
      },
      onError: (Object e) => onError(_asException(e)),
    );
    return AutoCloseable(() {
      unawaited(memberSub.cancel());
      unawaited(familySub?.cancel());
    });
  }

  /// families/{fid}: {name, members: {uid: {name, photoUrl}}, memberUids, entitled}.
  static Family? parseFamily(String id, Map<String, Object?> d) {
    final Object? members = d['members'];
    final Object? name = d['name'];
    if (members is! Map) return null;
    final List<FamilyMember> list = <FamilyMember>[];
    members.forEach((Object? uid, Object? m) {
      if (uid is! String || m is! Map) return;
      final Object? n = m['name'];
      final Object? p = m['photoUrl'];
      list.add(FamilyMember(uid, n is String && n.isNotEmpty ? n : 'Member', photoUrl: p is String ? p : null));
    });
    list.sort((FamilyMember a, FamilyMember b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return Family(id, name is String && name.isNotEmpty ? name : 'Our family', list,
        entitled: d['entitled'] == true, advancedOff: d['advancedOff'] == true);
  }

  @override
  AutoCloseable listenRecipes(String familyId, void Function(Map<String, FamilyRecipe>) onRecipes) {
    final StreamSubscription<QuerySnapshot<Map<String, dynamic>>> sub =
        _db.collection('families/$familyId/recipes').snapshots().listen(
      (QuerySnapshot<Map<String, dynamic>> snap) {
        onRecipes(<String, FamilyRecipe>{
          for (final QueryDocumentSnapshot<Map<String, dynamic>> d in snap.docs)
            if (FamilyRecipe.fromDoc(d.id, d.data()) case final FamilyRecipe r) d.id: r,
        });
      },
      onError: (Object _) {},
    );
    return AutoCloseable(() => unawaited(sub.cancel()));
  }

  @override
  AutoCloseable listenWishes(String familyId, void Function(List<MealWish>) onWishes) {
    final StreamSubscription<QuerySnapshot<Map<String, dynamic>>> sub =
        _db.collection('families/$familyId/mealWishes').snapshots().listen(
      (QuerySnapshot<Map<String, dynamic>> snap) {
        final List<MealWish> wishes = <MealWish>[
          for (final QueryDocumentSnapshot<Map<String, dynamic>> d in snap.docs)
            if (MealWish.fromDoc(d.id, d.data()) case final MealWish w) w,
        ]..sort((MealWish a, MealWish b) => b.wishedAt.compareTo(a.wishedAt));
        onWishes(wishes);
      },
      onError: (Object _) {},
    );
    return AutoCloseable(() => unawaited(sub.cancel()));
  }

  Future<Object?> _call(String name, Map<String, Object?> data) async {
    try {
      final HttpsCallable ref = _firebase.functions
          .httpsCallable(name, options: HttpsCallableOptions(timeout: const Duration(seconds: callTimeoutS)));
      final HttpsCallableResult<Object?> r =
          await ref.call<Object?>(data).timeout(const Duration(seconds: callTimeoutS + 5));
      return r.data;
    } on FirebaseFunctionsException catch (e) {
      throw FamilyException(_message(e), code: e.code);
    } on TimeoutException {
      throw const FamilyException(offline, code: 'unavailable');
    } on IOException {
      throw const FamilyException(offline, code: 'unavailable');
    }
  }

  /// The server's own sentences for the cases it explains; a fixed line for the rest.
  static String _message(FirebaseFunctionsException e) {
    switch (e.code) {
      case 'invalid-argument':
      case 'not-found':
      case 'failed-precondition':
      case 'resource-exhausted':
        final String? m = e.message;
        return m != null && m.isNotEmpty && m.length < 120 ? m : "That didn't work. Try again.";
      case 'unavailable':
      case 'deadline-exceeded':
        return offline;
      case 'unauthenticated':
        return 'Sign in first.';
      default:
        return "That didn't work. Try again.";
    }
  }

  @override
  Future<String> create(String name) async {
    // 1.0.41: keep = add to the families the person is already in (the server refuses an older app's second family).
    final Object? d = await _call('createFamily', <String, Object?>{'name': name, 'keep': true});
    final Object? id = d is Map ? d['familyId'] : null;
    if (id is! String) throw const FamilyException("That didn't work. Try again.");
    return id;
  }

  @override
  Future<FamilyInvite> invite() async {
    final Object? d = await _call('familyInvite', const <String, Object?>{});
    if (d is! Map || d['code'] is! String) throw const FamilyException("That didn't work. Try again.");
    final Object? at = d['expiresAt'];
    final Object? link = d['link'];
    final String code = d['code'] as String;
    return FamilyInvite(code, at is num ? at.toInt() : 0, link is String ? link : FamilyLinks.linkBase + code);
  }

  @override
  Future<String> join(String code) async {
    final Object? d = await _call('joinFamily', <String, Object?>{'code': code, 'keep': true});
    final Object? name = d is Map ? d['name'] : null;
    return name is String ? name : 'the family';
  }

  @override
  Future<void> leave({String? uid, String? familyId}) async {
    await _call('leaveFamily', <String, Object?>{'uid': ?uid, 'familyId': ?familyId});
  }

  @override
  Future<void> switchTo(String? familyId) async {
    await _call('switchFamily', <String, Object?>{'familyId': familyId});
  }

  @override
  AutoCloseable listenChoices(String uid, void Function(List<FamilyChoice>) onChoices) {
    int gen = 0;
    final StreamSubscription<DocumentSnapshot<Map<String, dynamic>>> sub =
        _db.collection('familyMembers').doc(uid).snapshots().listen((DocumentSnapshot<Map<String, dynamic>> snap) {
      final Map<String, dynamic>? d = snap.data();
      final List<String> ids = <String>[
        for (final Object? id in (d?['familyIds'] as List<Object?>?) ?? const <Object?>[]) if (id is String && id.isNotEmpty) id,
      ];
      final Object? cur = d?['familyId'];
      if (cur is String && cur.isNotEmpty && !ids.contains(cur)) ids.add(cur);
      final int n = ++gen;
      unawaited(() async {
        final List<FamilyChoice> out = <FamilyChoice>[];
        for (final String id in ids) {
          try {
            final DocumentSnapshot<Map<String, dynamic>> f = await _db.collection('families').doc(id).get();
            final Object? name = f.data()?['name'];
            if (f.exists) out.add(FamilyChoice(id, name is String && name.isNotEmpty ? name : 'Our family'));
          } on Object {
            // removed meanwhile (the rules stop the read): left out
          }
        }
        if (n == gen) onChoices(out);
      }());
    }, onError: (Object _) => onChoices(const <FamilyChoice>[]));
    return AutoCloseable(() => unawaited(sub.cancel()));
  }

  @override
  Future<bool> refreshEntitlement() async {
    final Object? d = await _call('familyStatus', const <String, Object?>{});
    return d is Map && d['entitled'] == true;
  }

  Future<void> _settle(Future<void> task) async {
    try {
      await task.timeout(const Duration(milliseconds: writeWaitMs));
    } on TimeoutException {
      task.ignore(); // offline: Firestore keeps it queued
    } on FirebaseException catch (e) {
      throw FamilyException(e.code == 'permission-denied' ? "You're not in that family any more." : offline,
          code: e.code);
    }
  }

  @override
  Future<void> setAdvancedOff(String familyId, bool off) =>
      _settle(_db.collection('families').doc(familyId).update(<String, Object?>{'advancedOff': off}));

  @override
  Future<void> rename(String familyId, String name) =>
      _settle(_db.collection('families').doc(familyId).update(<String, Object?>{'name': name}));

  @override
  Future<void> putRecipe(String familyId, FamilyRecipe recipe) => _settle(
      _db.collection('families/$familyId/recipes').doc(recipe.id).set(recipe.toDoc(), SetOptions(merge: true)));

  @override
  Future<void> putWish(String familyId, MealWish wish, {bool deleted = false}) {
    final int at = _now();
    final Map<String, Object?> fields = deleted ? <String, Object?>{'isDeleted': true} : <String, Object?>{
      ...wish.fields(),
      'isDeleted': false,
    };
    // Per-field last write wins, like personal sync: each field carries its own stamp in _ts.
    final Map<String, Object?> doc = <String, Object?>{
      ...fields,
      '_ts': <String, Object?>{for (final String k in fields.keys) k: at},
    };
    return _settle(_db.collection('families/$familyId/mealWishes').doc(wish.id).set(doc, SetOptions(merge: true)));
  }
}
