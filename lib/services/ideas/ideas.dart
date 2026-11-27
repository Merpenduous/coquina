// Todd's change (1.0.10): "Show the ideas and give a place for people to vote up ideas." The ideas board: signed-in
// people post an idea (short title, optional detail) and vote others up, one vote each (a second tap takes it back).
// Only ideas posted here show: the private feedback/* entries never do. Todd can hide an idea and set its status.
// Firestore: ideas/{id}, ideas/{id}/votes/{uid}, ideaPosts/{uid} (rate limit); rules in Claude/firebase/firestore.rules.
//
// Todd's change (1.0.22): "can you show everyone else's ideas and give the option to vote up or down?" Each idea has
// up and down counts and a net score (up - down); a person has one vote: up (+1), down (-1) or none. Tapping the same
// arrow again clears it; tapping the other one switches it. Firestore: ideas/{id} gains `up`, `down`, `score` (and
// keeps `votes` moving with score, for apps up to 1.0.21); the vote doc becomes {value: 1 | -1, at}. An idea without `score` is
// the old shape (read as up = votes, down = 0) and an old {at} vote doc counts as up; the first new vote on an old
// idea writes its counts out in full. The rules make the counts move only with the vote doc, in the same batch.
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
    this.up = 0,
    this.down = 0,
    this.status = IdeaStatus.fresh,
    this.hidden = false,
    this.oldShape = false,
    this.moderation = '',
  });

  final String id;
  final String title;
  final String detail;
  final String uid;
  final String firstName;

  /// Epoch ms (0 while the server time is still on its way).
  final int createdAt;

  /// Todd's change (1.0.22): up votes and down votes; [score] is the net.
  final int up;
  final int down;
  final IdeaStatus status;
  final bool hidden;

  /// Todd's change (1.0.22): posted by an app up to 1.0.21 (no up / down / score yet); its first new vote writes the
  /// counts out in full instead of adding to them.
  final bool oldShape;

  /// Todd's change (moderation, 2026-11-27): '' (not moderated: before the server change), 'pending',
  /// 'needs_human', 'approved' or 'rejected' (written by the server and by Todd only).
  final String moderation;

  /// Waiting for (or held for) a check: shown to its author as "Waiting for review" and to Todd in Review ideas.
  bool get awaitingReview => moderation == 'pending' || moderation == 'needs_human';
  bool get rejected => moderation == 'rejected';

  int get score => up - down;

  Idea copyWith({int? up, int? down, IdeaStatus? status, bool? hidden, bool? oldShape, String? moderation}) => Idea(
        id: id,
        title: title,
        detail: detail,
        uid: uid,
        firstName: firstName,
        createdAt: createdAt,
        up: up ?? this.up,
        down: down ?? this.down,
        status: status ?? this.status,
        hidden: hidden ?? this.hidden,
        oldShape: oldShape ?? this.oldShape,
        moderation: moderation ?? this.moderation,
      );

  /// Todd's change (1.0.22): the counts after a person's vote goes [from] -> [to] (1, -1 or 0 = none).
  Idea withVote(int from, int to) {
    final (int du, int dd) = IdeaVote.delta(from, to);
    return copyWith(up: up + du, down: down + dd, oldShape: false);
  }
}

/// Todd's change (1.0.22): one vote per person: up (+1), down (-1) or none (0).
abstract final class IdeaVote {
  static const int up = 1;
  static const int down = -1;
  static const int none = 0;

  /// The vote after tapping [tapped] (up or down) while the vote is [current]: the same arrow again clears it, the
  /// other arrow switches it.
  static int next(int current, int tapped) => current == tapped ? none : tapped;

  /// How the up and down counts move when a vote goes [from] -> [to].
  static (int, int) delta(int from, int to) =>
      ((to == up ? 1 : 0) - (from == up ? 1 : 0), (to == down ? 1 : 0) - (from == down ? 1 : 0));

  /// A stored vote value: 1 or -1; an old {at} vote doc (no value) counts as up.
  static int of(Object? value) => switch (value) {
        null => up,
        final num v when v.toInt() == down => down,
        final num v when v.toInt() == up => up,
        _ => none,
      };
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

  /// Highest score first (then newest); or newest first. (Todd's change (1.0.22): the net score, up - down.)
  static List<Idea> sorted(Iterable<Idea> ideas, {required bool newest}) => List<Idea>.of(ideas)
    ..sort((Idea a, Idea b) {
      if (!newest) {
        final int v = b.score.compareTo(a.score);
        if (v != 0) return v;
      }
      return b.createdAt.compareTo(a.createdAt);
    });

  /// Todd's change (1.0.22): feedback text as an idea: the first line is the title (cut at a word, up to [titleMax]),
  /// the rest the detail (up to [detailMax]). A first line too long to fit carries on into the detail.
  static (String, String) fromText(String text) {
    final String all = text.trim();
    final int nl = all.indexOf('\n');
    String title = (nl < 0 ? all : all.substring(0, nl)).trim();
    String rest = nl < 0 ? '' : all.substring(nl + 1).trim();
    if (title.length > titleMax) {
      int cut = title.lastIndexOf(' ', titleMax - 1);
      if (cut < titleMin) cut = titleMax - 1;
      final String more = title.substring(cut).trim();
      title = '${title.substring(0, cut).trim()}…';
      rest = rest.isEmpty ? '…$more' : '…$more\n$rest';
    }
    if (rest.length > detailMax) rest = '${rest.substring(0, detailMax - 1).trim()}…';
    return (title, rest);
  }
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

  /// Todd's change (1.0.22): of [ids], [uid]'s vote on each one voted on (1 up, -1 down); the rest have none.
  Future<Map<String, int>> myVotes(String uid, Iterable<String> ids);

  Future<void> post({required String uid, required String firstName, required String title, required String detail});

  /// Todd's change (1.0.22): [uid]'s vote on [idea] goes [from] -> [to] (1, -1 or 0 = take it back); the idea's
  /// counts move with it.
  Future<void> vote(String uid, Idea idea, {required int from, required int to});

  Future<void> setStatus(String ideaId, IdeaStatus status);
  Future<void> setHidden(String ideaId, bool hidden);

  /// Todd's change (moderation, 2026-11-27): [uid]'s own ideas, hidden ones too (waiting for review). Before the
  /// moderation rules are live this read is refused for anyone but Todd: then it is simply empty.
  Stream<List<Idea>> watchMine(String uid);

  /// Todd's Approve / Reject in Review ideas: the moderation fields and hidden, nothing else.
  Future<void> moderate(String ideaId, {required bool approve});
}

/// Todd's change (moderation, 2026-11-27): what the author sees under their own idea while it waits.
const String ideaWaitingForReview = 'Waiting for review (usually within a day)';

class FirestoreIdeasRemote implements IdeasRemote {
  FirestoreIdeasRemote(this._firebase);

  final FirebaseProvider _firebase;

  FirebaseFirestore get _db => _firebase.firestore;

  static Idea _idea(DocumentSnapshot<Map<String, dynamic>> d) => fromFields(d.id, d.data() ?? const <String, dynamic>{});

  /// An idea doc's fields as an [Idea] (old shape included).
  @visibleForTesting
  static Idea fromFields(String id, Map<String, dynamic> m) {
    final Object? at = m['createdAt'];
    // Todd's change (1.0.22): an idea without `score` is the old shape: up = votes, down = 0.
    final bool old = !m.containsKey('score');
    int count(String k) => (m[k] as num?)?.toInt() ?? 0;
    return Idea(
      id: id,
      title: (m['title'] as String?) ?? '',
      detail: (m['detail'] as String?) ?? '',
      uid: (m['uid'] as String?) ?? '',
      firstName: (m['firstName'] as String?) ?? 'Someone',
      createdAt: at is Timestamp ? at.millisecondsSinceEpoch : 0,
      up: old ? count('votes') : count('up'),
      down: old ? 0 : count('down'),
      status: IdeaStatus.of(m['status']),
      hidden: m['hidden'] == true,
      oldShape: old,
      moderation: (m['moderation'] as String?) ?? '',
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
  Future<Map<String, int>> myVotes(String uid, Iterable<String> ids) async {
    final List<String> list = ids.toList();
    final List<int> got = await Future.wait(<Future<int>>[
      for (final String id in list)
        _db.doc('ideas/$id/votes/$uid').get().then(
            (DocumentSnapshot<Map<String, dynamic>> d) => d.exists ? IdeaVote.of(d.data()?['value']) : IdeaVote.none,
            onError: (Object _) => IdeaVote.none),
    ]);
    return <String, int>{for (int i = 0; i < list.length; i++) if (got[i] != IdeaVote.none) list[i]: got[i]};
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
      // Todd's change (1.0.22)
      'up': 0,
      'down': 0,
      'score': 0,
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
  Future<void> vote(String uid, Idea idea, {required int from, required int to}) async {
    if (from == to) return;
    final WriteBatch b = _db.batch();
    final DocumentReference<Map<String, dynamic>> ref = _db.doc('ideas/${idea.id}');
    if (idea.oldShape) {
      // An old-shape idea: its counts written out in full (the rules check them against up = votes, down = 0).
      final Idea n = idea.withVote(from, to);
      b.update(ref, <String, Object?>{'up': n.up, 'down': n.down, 'score': n.score, 'votes': n.score});
    } else {
      final (int du, int dd) = IdeaVote.delta(from, to);
      b.update(ref, <String, Object?>{
        'up': FieldValue.increment(du),
        'down': FieldValue.increment(dd),
        'score': FieldValue.increment(du - dd),
        'votes': FieldValue.increment(du - dd),
      });
    }
    final DocumentReference<Map<String, dynamic>> v = _db.doc('ideas/${idea.id}/votes/$uid');
    if (to == IdeaVote.none) {
      b.delete(v);
    } else {
      b.set(v, <String, Object?>{'value': to, 'at': FieldValue.serverTimestamp()});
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

  @override
  Stream<List<Idea>> watchMine(String uid) => _db
      .collection('ideas')
      .where('uid', isEqualTo: uid)
      .limit(50)
      .snapshots()
      .map((QuerySnapshot<Map<String, dynamic>> s) =>
          <Idea>[for (final QueryDocumentSnapshot<Map<String, dynamic>> d in s.docs) _idea(d)])
      .handleError((Object _) {}); // old rules: refused, so nothing of mine is waiting

  @override
  Future<void> moderate(String ideaId, {required bool approve}) => _db.doc('ideas/$ideaId').update(<String, Object?>{
        'moderation': approve ? 'approved' : 'rejected',
        'moderationReason': approve ? 'ok' : 'todd',
        'moderatedAt': FieldValue.serverTimestamp(),
        'hidden': !approve,
      });
}

/// Tests and phones without Firebase: the same rules, in memory.
class InMemoryIdeasRemote implements IdeasRemote {
  InMemoryIdeasRemote({int Function()? now}) : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final int Function() _now;
  final Map<String, Idea> ideas = <String, Idea>{};
  /// Todd's change (1.0.22): idea id -> uid -> 1 (up) or -1 (down).
  final Map<String, Map<String, int>> votes = <String, Map<String, int>>{};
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
  Future<Map<String, int>> myVotes(String uid, Iterable<String> ids) async =>
      <String, int>{for (final String id in ids) if (votes[id]?[uid] case final int v) id: v};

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
  Future<void> vote(String uid, Idea idea, {required int from, required int to}) async {
    // The rules' checks: the idea is there and visible, [from] is the vote on record, and the vote changes.
    final Idea? i = ideas[idea.id];
    final Map<String, int> v = votes.putIfAbsent(idea.id, () => <String, int>{});
    if (i == null || i.hidden || from == to || (v[uid] ?? IdeaVote.none) != from || !<int>[1, 0, -1].contains(to)) {
      throw const IdeaProblem("Couldn't count that vote just now.");
    }
    to == IdeaVote.none ? v.remove(uid) : v[uid] = to;
    ideas[idea.id] = i.withVote(from, to);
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

  @override
  Stream<List<Idea>> watchMine(String uid) async* {
    List<Idea> now() => <Idea>[for (final Idea i in ideas.values) if (i.uid == uid) i];
    yield now();
    await for (final void _ in _changed.stream) {
      yield now();
    }
  }

  @override
  Future<void> moderate(String ideaId, {required bool approve}) async {
    ideas[ideaId] = ideas[ideaId]!.copyWith(moderation: approve ? 'approved' : 'rejected', hidden: !approve);
    _tell();
  }
}
