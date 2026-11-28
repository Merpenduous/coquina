// In-memory FamilyRemote for tests and for a build without Firebase: one process plays the server (families.js).
import 'dart:async';

import '../groups/groups.dart' show InviteCodes;
import '../kotlin_compat.dart';
import 'family.dart';

class FakeFamilyRemote implements FamilyRemote {
  FakeFamilyRemote({required this.uid, this.name = 'Me'});

  /// Who is calling (the signed-in person).
  String uid;
  String name;

  /// families by id; membership by uid.
  final Map<String, Family> families = <String, Family>{};
  final Map<String, String> memberOf = <String, String>{};

  /// 1.0.41: every family a uid is in ([memberOf] is the CURRENT one; absent = just me).
  final Map<String, List<String>> allOf = <String, List<String>>{};

  List<String> _all(String u) => <String>{...?allOf[u], ?memberOf[u]}.toList();
  final Map<String, String> invites = <String, String>{}; // code -> familyId
  final Map<String, Map<String, FamilyRecipe>> recipes = <String, Map<String, FamilyRecipe>>{};
  final Map<String, Map<String, MealWish>> wishes = <String, Map<String, MealWish>>{};

  /// What familyStatus answers.
  bool entitled = false;

  /// Set to make every call fail as if offline.
  bool offline = false;

  final StreamController<void> _changes = StreamController<void>.broadcast();
  int _ids = 0;

  void _changed() => _changes.add(null);

  void _check() {
    if (offline) throw const FamilyException("Can't reach Coquina right now.", code: 'unavailable');
  }

  /// Seeds a family with [members] (uid -> name), as if created elsewhere.
  Family seed(String id, String familyName, Map<String, String> members, {bool isEntitled = false}) {
    final Family f = Family(id, familyName, <FamilyMember>[for (final MapEntry<String, String> m in members.entries) FamilyMember(m.key, m.value)],
        entitled: isEntitled);
    families[id] = f;
    for (final String m in members.keys) {
      memberOf[m] = id;
      allOf[m] = <String>{...?allOf[m], id}.toList();
    }
    _changed();
    return f;
  }

  @override
  AutoCloseable listenFamily(String forUid, void Function(Family?) onFamily, void Function(Exception) onError) {
    Family? last;
    bool first = true;
    void emit() {
      final String? fid = memberOf[forUid];
      final Family? f = fid == null ? null : families[fid];
      if (!first && f == last) return;
      first = false;
      last = f;
      onFamily(f);
    }

    scheduleMicrotask(emit);
    final StreamSubscription<void> sub = _changes.stream.listen((_) => emit());
    return AutoCloseable(() => unawaited(sub.cancel()));
  }

  @override
  AutoCloseable listenRecipes(String familyId, void Function(Map<String, FamilyRecipe>) onRecipes) {
    void emit() => onRecipes(Map<String, FamilyRecipe>.of(recipes[familyId] ?? const <String, FamilyRecipe>{}));
    scheduleMicrotask(emit);
    final StreamSubscription<void> sub = _changes.stream.listen((_) => emit());
    return AutoCloseable(() => unawaited(sub.cancel()));
  }

  @override
  AutoCloseable listenWishes(String familyId, void Function(List<MealWish>) onWishes) {
    void emit() => onWishes((wishes[familyId]?.values.toList() ?? <MealWish>[])
      ..sort((MealWish a, MealWish b) => b.wishedAt.compareTo(a.wishedAt)));
    scheduleMicrotask(emit);
    final StreamSubscription<void> sub = _changes.stream.listen((_) => emit());
    return AutoCloseable(() => unawaited(sub.cancel()));
  }

  @override
  Future<String> create(String familyName) async {
    _check();
    // 1.0.41: the app always sends keep (several families); at most 5.
    if (_all(uid).length >= 5) {
      throw const FamilyException('You can be in up to 5 families.', code: 'resource-exhausted');
    }
    final String id = 'fam${++_ids}';
    seed(id, familyName.trim().isEmpty ? 'Our family' : familyName.trim(), <String, String>{uid: name});
    return id;
  }

  @override
  Future<FamilyInvite> invite() async {
    _check();
    final String? fid = memberOf[uid];
    if (fid == null) throw const FamilyException("You're not in a family yet.", code: 'failed-precondition');
    final String code = InviteCodes.generate();
    invites[code] = fid;
    return FamilyInvite(code, 0, FamilyLinks.linkBase + code);
  }

  @override
  Future<String> join(String code) async {
    _check();
    final String? c = InviteCodes.normalize(code);
    final String? fid = c == null ? null : invites[c];
    if (fid == null || !families.containsKey(fid)) {
      throw const FamilyException("That invite code isn't valid.", code: 'not-found');
    }
    final Family f = families[fid]!;
    if (!f.members.any((FamilyMember m) => m.uid == uid)) {
      families[fid] = f.copyWith(members: <FamilyMember>[...f.members, FamilyMember(uid, name)]);
      allOf[uid] = <String>{..._all(uid), fid}.toList();
      memberOf[uid] = fid;
      _changed();
    }
    return f.name;
  }

  @override
  Future<void> leave({String? uid, String? familyId}) async {
    _check();
    final String target = uid ?? this.uid;
    final String? fid = familyId ?? memberOf[this.uid];
    if (fid == null || !_all(this.uid).contains(fid)) throw const FamilyException("You're not in a family.", code: 'not-found');
    final Family f = families[fid]!;
    final List<FamilyMember> left = <FamilyMember>[for (final FamilyMember m in f.members) if (m.uid != target) m];
    final List<String> rest = <String>[for (final String id in _all(target)) if (id != fid) id];
    allOf[target] = rest;
    if (memberOf[target] == fid) {
      if (rest.isEmpty) {
        memberOf.remove(target);
      } else {
        memberOf[target] = rest.first;
      }
    }
    if (left.isEmpty) {
      families.remove(fid);
    } else {
      families[fid] = f.copyWith(members: left);
    }
    _changed();
  }

  @override
  Future<void> switchTo(String? familyId) async {
    _check();
    if (familyId == null) {
      memberOf.remove(uid);
    } else {
      if (!_all(uid).contains(familyId)) throw const FamilyException("You're not in that family.", code: 'not-found');
      allOf[uid] = _all(uid);
      memberOf[uid] = familyId;
    }
    _changed();
  }

  @override
  AutoCloseable listenChoices(String forUid, void Function(List<FamilyChoice>) onChoices) {
    void emit() => onChoices(<FamilyChoice>[
          for (final String id in _all(forUid))
            if (families[id] case final Family f) FamilyChoice(id, f.name),
        ]);
    scheduleMicrotask(emit);
    final StreamSubscription<void> sub = _changes.stream.listen((_) => emit());
    return AutoCloseable(() => unawaited(sub.cancel()));
  }

  @override
  Future<bool> refreshEntitlement() async {
    _check();
    final String? fid = memberOf[uid];
    if (fid == null) return false;
    families[fid] = families[fid]!.copyWith(entitled: entitled);
    _changed();
    return entitled;
  }

  @override
  Future<void> setAdvancedOff(String familyId, bool off) async {
    _check();
    families[familyId] = families[familyId]!.copyWith(advancedOff: off);
    _changed();
  }

  @override
  Future<void> rename(String familyId, String newName) async {
    _check();
    families[familyId] = families[familyId]!.copyWith(name: newName);
    _changed();
  }

  @override
  Future<void> putRecipe(String familyId, FamilyRecipe recipe) async {
    (recipes[familyId] ??= <String, FamilyRecipe>{})[recipe.id] = recipe;
    _changed();
  }

  @override
  Future<void> putWish(String familyId, MealWish wish, {bool deleted = false}) async {
    final Map<String, MealWish> w = wishes[familyId] ??= <String, MealWish>{};
    if (deleted) {
      w.remove(wish.id);
    } else {
      w[wish.id] = wish;
    }
    _changed();
  }
}
