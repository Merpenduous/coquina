// Todd's change (1.0.10): "Show the ideas and give a place for people to vote up ideas." The ideas board: signed-in
// people post an idea (short title, optional detail) and vote others up, one vote each (a second tap takes it back).
// Only ideas posted here show: the private feedback/* entries never do. Todd can hide an idea and set its status.
// Firestore: ideas/{id}, ideas/{id}/votes/{uid}, ideaPosts/{uid} (rate limit); rules in Claude/firebase/firestore.rules.
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:meta/meta.dart';

import '../../domain/safety/content_filter.dart';
import '../firebase/firebase_provider.dart';

enum IdeaStatus {
  fresh('new', 'New'),
  considering('considering', 'Under consideration'),
  planned('planned', 'Planned'),
  shipped('shipped', 'Shipped'),
  notPlanned('notPlanned', 'Not planned');

  const IdeaStatus(this.wire, this.label);

  final String wire;
  final String label;

  static IdeaStatus of(Object? w) => values.firstWhere((IdeaStatus s) => s.wire == w, orElse: () => IdeaStatus.fresh);
}

@immutable
final class Idea {
  const Idea({
    required this.id,
    required this.title,
    this.detail = '',
    required this.uid,
    required this.firstName,
    required this.createdAt,
    this.votes = 0,
    this.status = IdeaStatus.fresh,
    this.hidden = false,
  });

  final String id;
  final String title;
  final String detail;
  final String uid;
  final String firstName;

  /// Epoch ms (0 while the server time is still on its way).
  final int createdAt;
  final int votes;
  final IdeaStatus status;
  final bool hidden;

  Idea copyWith({int? votes, IdeaStatus? status, bool? hidden}) => Idea(
        id: id,
        title: title,
        detail: detail,
        uid: uid,
        firstName: firstName,
        createdAt: createdAt,
        votes: votes ?? this.votes,
        status: status ?? this.status,
        hidden: hidden ?? this.hidden,
      );
}

abstract final class IdeaLimits {
  static const int titleMin = 3;
  static const int titleMax = 80;
  static const int detailMax = 500;
  static const int nameMax = 30;
  static const Duration between = Duration(minutes: 1);

  /// Why [title]/[detail] can't be posted, or null.
  static String? problem(String title, String detail) {
    final String t = title.trim();
    if (t.length < titleMin) return 'Give it a short title (at least $titleMin letters).';
    if (t.length > titleMax) return 'Keep the title under $titleMax characters.';
    if (detail.trim().length > detailMax) return 'Keep the details under $detailMax characters.';
    // 1.0.13 (UGC): everyone signed in sees it.
    if (ContentFilter.flags(t) || ContentFilter.flags(detail)) return ContentFilter.message;
    return null;
  }

  /// First name only, as the board shows it: "Todd Clark" -> "Todd"; no name -> "Someone".
  static String firstName(String? displayName) {
    final String n = (displayName ?? '').trim().split(RegExp(r'\s+')).first;
    if (n.isEmpty) return 'Someone';
    return n.length > nameMax ? n.substring(0, nameMax) : n;
  }

  /// Most votes first (then newest); or newest first.
  static List<Idea> sorted(Iterable<Idea> ideas, {required bool newest}) => List<Idea>.of(ideas)
    ..sort((Idea a, Idea b) {
      if (!newest) {
        final int v = b.votes.compareTo(a.votes);
        if (v != 0) return v;
      }
      return b.createdAt.compareTo(a.createdAt);
    });
}

/// Something the board can say no to.
class IdeaProblem implements Exception {
  const IdeaProblem(this.message);

  final String message;

  @override
  String toString() => 'IdeaProblem($message)';
}

abstract class IdeasRemote {
  /// The ideas ([all] = hidden ones too: Todd only).
  Stream<List<Idea>> watch({bool all = false});

  /// Of [ids], the ones [uid] voted for.
  Future<Set<String>> votedFor(String uid, Iterable<String> ids);

  Future<void> post({required String uid, required String firstName, required String title, required String detail});

  /// Votes, or takes the vote back when [on] is false.
  Future<void> vote(String uid, String ideaId, {required bool on});

  Future<void> setStatus(String ideaId, IdeaStatus status);
  Future<void> setHidden(String ideaId, bool hidden);
}

class FirestoreIdeasRemote implements IdeasRemote {
  FirestoreIdeasRemote(this._firebase);

  final FirebaseProvider _firebase;

  FirebaseFirestore get _db => _firebase.firestore;

  static Idea _idea(DocumentSnapshot<Map<String, dynamic>> d) {
    final Map<String, dynamic> m = d.data() ?? const <String, dynamic>{};
    final Object? at = m['createdAt'];
    return Idea(
      id: d.id,
      title: (m['title'] as String?) ?? '',
      detail: (m['detail'] as String?) ?? '',
      uid: (m['uid'] as String?) ?? '',
      firstName: (m['firstName'] as String?) ?? 'Someone',
      createdAt: at is Timestamp ? at.millisecondsSinceEpoch : 0,
      votes: (m['votes'] as num?)?.toInt() ?? 0,
      status: IdeaStatus.of(m['status']),
      hidden: m['hidden'] == true,
    );
  }

  @override
  Stream<List<Idea>> watch({bool all = false}) {
    Query<Map<String, dynamic>> q = _db.collection('ideas');
    if (!all) q = q.where('hidden', isEqualTo: false);
    // Sorted on the phone: no composite index to deploy, and the board is small.
    return q.limit(300).snapshots().map(
        (QuerySnapshot<Map<String, dynamic>> s) => <Idea>[for (final QueryDocumentSnapshot<Map<String, dynamic>> d in s.docs) _idea(d)]);
  }

  @override
  Future<Set<String>> votedFor(String uid, Iterable<String> ids) async {
    final List<String> list = ids.toList();
    final List<bool> got = await Future.wait(<Future<bool>>[
      for (final String id in list)
        _db.doc('ideas/$id/votes/$uid').get().then((DocumentSnapshot<Map<String, dynamic>> d) => d.exists,
            onError: (Object _) => false),
    ]);
    return <String>{for (int i = 0; i < list.length; i++) if (got[i]) list[i]};
  }

  @override
  Future<void> post({required String uid, required String firstName, required String title, required String detail}) async {
    final WriteBatch b = _db.batch();
    b.set(_db.collection('ideas').doc(), <String, Object?>{
      'title': title.trim(),
      'detail': detail.trim(),
      'uid': uid,
      'firstName': firstName,
      'createdAt': FieldValue.serverTimestamp(),
      'votes': 0,
      'status': IdeaStatus.fresh.wire,
      'hidden': false,
    });
    b.set(_db.doc('ideaPosts/$uid'), <String, Object?>{'last': FieldValue.serverTimestamp()});
    try {
      await b.commit();
    } on FirebaseException catch (e) {
      throw IdeaProblem(e.code == 'permission-denied'
          ? 'One idea a minute, please. Try again shortly.'
          : "Couldn't post that just now. Check your connection.");
    }
  }

  @override
  Future<void> vote(String uid, String ideaId, {required bool on}) async {
    final WriteBatch b = _db.batch();
    b.update(_db.doc('ideas/$ideaId'), <String, Object?>{'votes': FieldValue.increment(on ? 1 : -1)});
    final DocumentReference<Map<String, dynamic>> v = _db.doc('ideas/$ideaId/votes/$uid');
    if (on) {
      b.set(v, <String, Object?>{'at': FieldValue.serverTimestamp()});
    } else {
      b.delete(v);
    }
    try {
      await b.commit();
    } on FirebaseException {
      throw const IdeaProblem("Couldn't count that vote just now.");
    }
  }

  @override
  Future<void> setStatus(String ideaId, IdeaStatus status) =>
      _db.doc('ideas/$ideaId').update(<String, Object?>{'status': status.wire});

  @override
  Future<void> setHidden(String ideaId, bool hidden) => _db.doc('ideas/$ideaId').update(<String, Object?>{'hidden': hidden});
}

/// Tests and phones without Firebase: the same rules, in memory.
class InMemoryIdeasRemote implements IdeasRemote {
  InMemoryIdeasRemote({int Function()? now}) : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final int Function() _now;
  final Map<String, Idea> ideas = <String, Idea>{};
  final Map<String, Set<String>> votes = <String, Set<String>>{};
  final Map<String, int> lastPost = <String, int>{};
  final StreamController<void> _changed = StreamController<void>.broadcast();
  int _next = 0;

  void _tell() => _changed.add(null);

  @override
  Stream<List<Idea>> watch({bool all = false}) async* {
    List<Idea> now() => <Idea>[for (final Idea i in ideas.values) if (all || !i.hidden) i];
    yield now();
    await for (final void _ in _changed.stream) {
      yield now();
    }
  }

  @override
  Future<Set<String>> votedFor(String uid, Iterable<String> ids) async =>
      <String>{for (final String id in ids) if (votes[id]?.contains(uid) ?? false) id};

  @override
  Future<void> post({required String uid, required String firstName, required String title, required String detail}) async {
    final int t = _now();
    final int? last = lastPost[uid];
    if (last != null && t - last < IdeaLimits.between.inMilliseconds) {
      throw const IdeaProblem('One idea a minute, please. Try again shortly.');
    }
    final String? p = IdeaLimits.problem(title, detail);
    if (p != null) throw IdeaProblem(p);
    lastPost[uid] = t;
    final String id = 'idea${_next++}';
    ideas[id] = Idea(id: id, title: title.trim(), detail: detail.trim(), uid: uid, firstName: firstName, createdAt: t);
    _tell();
  }

  @override
  Future<void> vote(String uid, String ideaId, {required bool on}) async {
    final Idea? i = ideas[ideaId];
    if (i == null) throw const IdeaProblem("Couldn't count that vote just now.");
    final Set<String> v = votes.putIfAbsent(ideaId, () => <String>{});
    if (on == v.contains(uid)) throw const IdeaProblem("Couldn't count that vote just now.");
    on ? v.add(uid) : v.remove(uid);
    ideas[ideaId] = i.copyWith(votes: i.votes + (on ? 1 : -1));
    _tell();
  }

  @override
  Future<void> setStatus(String ideaId, IdeaStatus status) async {
    ideas[ideaId] = ideas[ideaId]!.copyWith(status: status);
    _tell();
  }

  @override
  Future<void> setHidden(String ideaId, bool hidden) async {
    ideas[ideaId] = ideas[ideaId]!.copyWith(hidden: hidden);
    _tell();
  }
}
