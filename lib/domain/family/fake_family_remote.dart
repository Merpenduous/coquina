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
    if (memberOf.containsKey(uid)) {
      throw const FamilyException("You're already in a family. Leave it first.", code: 'failed-precondition');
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
    final String? mine = memberOf[uid];
    if (mine != null && mine != fid) {
      throw const FamilyException("You're already in a family. Leave it first.", code: 'failed-precondition');
    }
    final Family f = families[fid]!;
    if (mine == null) {
      families[fid] = f.copyWith(members: <FamilyMember>[...f.members, FamilyMember(uid, name)]);
      memberOf[uid] = fid;
      _changed();
    }
    return f.name;
  }

  @override
  Future<void> leave({String? uid}) async {
    _check();
    final String target = uid ?? this.uid;
    final String? fid = memberOf[this.uid];
    if (fid == null) throw const FamilyException("You're not in a family.", code: 'not-found');
    final Family f = families[fid]!;
    final List<FamilyMember> left = <FamilyMember>[for (final FamilyMember m in f.members) if (m.uid != target) m];
    memberOf.remove(target);
    if (left.isEmpty) {
      families.remove(fid);
    } else {
      families[fid] = f.copyWith(members: left);
    }
    _changed();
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
