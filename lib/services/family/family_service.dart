// Family (2026-11-27): follows the signed-in person's family and keeps the phone's plan and grocery tables on the
// right copy:
//   - in a family that syncs (FamilySync: any member has a pack): the tables hold the FAMILY's plan and list, synced to
//     families/{fid}/plan|grocery; the person's own plan and list wait in a stash (FamilyRoute), untouched;
//   - not in one, or the family doesn't sync: the person's own, as always.
// Joining offers to add the person's own plan and list to the family's ([mergeOffer]); leaving puts their own back.
// Recipe snapshots (families/{fid}/recipes) go up whenever the family's plan or a wish uses a recipe, so every member
// can open, cook and save it.
import 'dart:async';

import '../../data/family_route.dart';
import '../../data/local_sync_store.dart';
import '../../data/repositories.dart';
import '../../data/sync_outbox_writer.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/family/family.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/misc.dart';
import '../../domain/model/meal_slot.dart';
import '../../domain/model/models.dart';

class FamilyService {
  FamilyService({
    required this._remote,
    required this._auth,
    required this._route,
    required this._tables,
    required this._recipes,
    required this._plan,
    required this._grocery,
    void Function(bool syncs)? onFamilySyncs,
    int Function()? now,
  })  : _onFamilySyncs = onFamilySyncs, // ignore: prefer_initializing_formals
        _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final FamilyRemote _remote;
  final AuthService _auth;
  final FamilyRoute _route;
  final FamilyTables _tables;
  final RecipeRepository _recipes;
  final PlanRepository _plan;
  final GroceryRepository _grocery;
  final void Function(bool syncs)? _onFamilySyncs;
  final int Function() _now;

  final MutableStateFlow<Family?> _family = MutableStateFlow<Family?>(null);
  final MutableStateFlow<Map<String, FamilyRecipe>> _snapshots =
      MutableStateFlow<Map<String, FamilyRecipe>>(const <String, FamilyRecipe>{});
  final MutableStateFlow<List<MealWish>> _wishes = MutableStateFlow<List<MealWish>>(const <MealWish>[]);
  final MutableStateFlow<bool> _mergeOffer = MutableStateFlow<bool>(false);
  final MutableStateFlow<String?> _pendingCode = MutableStateFlow<String?>(null);

  /// A family invite opened from a link (coquina://family/CODE), waiting for the app to show Settings > Family.
  late final StateFlow<String?> pendingCode = _pendingCode.asStateFlow();

  /// Called with any opened link; true when it was a family invite (then it waits in [pendingCode]).
  bool offerLink(String? link) {
    final String? code = FamilyLinks.codeFrom(link);
    if (code == null) return false;
    _pendingCode.value = code;
    return true;
  }

  String? consumeCode() {
    final String? code = _pendingCode.value;
    _pendingCode.value = null;
    return code;
  }

  /// The signed-in person's family, or null.
  late final StateFlow<Family?> family = _family.asStateFlow();

  /// Todd's change (1.0.41): every family this account is in (the picker on Plan and List).
  final MutableStateFlow<List<FamilyChoice>> _choices = MutableStateFlow<List<FamilyChoice>>(const <FamilyChoice>[]);
  late final StateFlow<List<FamilyChoice>> choices = _choices.asStateFlow();
  AutoCloseable? _choicesSub;

  /// The family's recipe snapshots by recipe id.
  late final StateFlow<Map<String, FamilyRecipe>> snapshots = _snapshots.asStateFlow();

  /// The family's wishes, newest first (planned ones included).
  late final StateFlow<List<MealWish>> wishes = _wishes.asStateFlow();

  /// Just joined, and the person had a plan or list of their own: ask "add them to the family's, or keep for later?".
  late final StateFlow<bool> mergeOffer = _mergeOffer.asStateFlow();

  /// The family whose plan and list are on screen (null = the person's own).
  StateFlow<String?> get routed => _route.active;

  StreamSubscription<AuthUser?>? _authSub;
  AutoCloseable? _familySub;
  AutoCloseable? _recipesSub;
  AutoCloseable? _wishesSub;
  String? _uid;
  String? _listeningFamily;
  final Mutex _lock = Mutex();
  bool _expectJoin = false;
  StreamSubscription<List<PlanEntry>>? _planSub;
  final Set<String> _shared = <String>{};

  void start() {
    _authSub ??= _auth.signedInUser.stream.listen((AuthUser? u) => _follow(u));
  }

  void _follow(AuthUser? u) {
    final String? uid = u?.uid;
    if (uid == _uid) return;
    _uid = uid;
    _familySub?.close();
    _familySub = null;
    _choicesSub?.close();
    _choicesSub = null;
    _choices.value = const <FamilyChoice>[];
    _closeData();
    _family.value = null;
    _lastFamilyId = null;
    _onFamilySyncs?.call(false);
    unawaited(_lock.withLock(() async {
      // Another account than the one the tables were routed for: its family rows go with the account switch (sync
      // deletes rows owned by others); its stash stays for when it comes back.
      if (uid != null && _route.uid != null && _route.uid != uid && _route.active.value != null) {
        await _route.route(uid, null);
      }
    }));
    if (uid == null) return;
    _familySub = _remote.listenFamily(uid, (Family? f) => unawaited(_onFamily(uid, f)), (Exception _) {});
    _choicesSub = _remote.listenChoices(uid, (List<FamilyChoice> c) {
      if (_uid == uid) _choices.value = c;
    });
  }

  bool _checkedEntitlement = false;

  /// Todd's change (1.0.43, "a toggle to go between family and me"): the family this account was last in on this
  /// phone, so the toggle's Family side goes back to it from Me. Null before any family showed (or after a sign-out).
  String? get lastFamilyId => _lastFamilyId;
  String? _lastFamilyId;

  Future<void> _onFamily(String uid, Family? f) async {
    if (_uid != uid) return;
    _family.value = f;
    if (f != null) _lastFamilyId = f.id;
    if (f == null) {
      _checkedEntitlement = false;
      _closeData();
      _onFamilySyncs?.call(false);
      await _lock.withLock(() => _leaveTables(uid));
      return;
    }
    if (_listeningFamily != f.id) {
      _closeData();
      _listeningFamily = f.id;
      _recipesSub = _remote.listenRecipes(f.id, (Map<String, FamilyRecipe> m) => _snapshots.value = m);
      _wishesSub = _remote.listenWishes(f.id, (List<MealWish> w) => _wishes.value = w);
    }
    if (!_checkedEntitlement) {
      _checkedEntitlement = true;
      // The doc's flag may be stale (someone bought a pack since): ask the server once per session; the answer comes
      // back through the family doc.
      unawaited(_remote.refreshEntitlement().then((_) {}, onError: (Object _) {}));
    }
    _onFamilySyncs?.call(f.syncs);
    await _lock.withLock(() async {
      if (f.syncs) {
        await _enterTables(uid, f.id);
      } else {
        await _leaveTables(uid);
      }
    });
  }

  void _closeData() {
    _recipesSub?.close();
    _wishesSub?.close();
    _recipesSub = null;
    _wishesSub = null;
    _listeningFamily = null;
    _snapshots.value = const <String, FamilyRecipe>{};
    _wishes.value = const <MealWish>[];
  }

  Future<void> _enterTables(String uid, String fid) async {
    if (_route.active.value == fid && _route.uid == uid) return;
    final FamilyStash? kept = _route.stashOf(uid);
    final FamilyStash stash = kept ?? await _tables.snapshot();
    await _tables.clear();
    await _route.route(uid, fid, stash: stash);
    if (kept == null && _expectJoin && !stash.isEmpty) _mergeOffer.value = true;
    _expectJoin = false;
    _watchPlan();
  }

  /// Whatever puts one of the person's own recipes on the family's plan (the plan screen, Fill my week, a wish), its
  /// snapshot goes up once, so the others can open it.
  void _watchPlan() {
    _planSub ??= _plan.observeRange(-1 << 31, 1 << 31).listen((List<PlanEntry> entries) {
      for (final PlanEntry e in entries) {
        final String? id = e.recipeId;
        if (id == null || _snapshots.value.containsKey(id) || !_shared.add(id)) continue;
        unawaited(shareRecipeOf(id));
      }
    });
  }

  void _stopPlanWatch() {
    unawaited(_planSub?.cancel());
    _planSub = null;
    _shared.clear();
  }

  Future<void> _leaveTables(String uid) async {
    _stopPlanWatch();
    if (_route.active.value == null) return;
    await _tables.clear();
    final FamilyStash? stash = _route.stashOf(uid);
    if (stash != null) await _tables.restore(stash);
    await _route.route(uid, null, dropStash: true);
    _mergeOffer.value = false;
  }

  // ------------------------------------------------------------------ actions

  Future<String> create(String name) {
    _expectJoin = true;
    return _remote.create(name);
  }

  Future<String> join(String code) {
    _expectJoin = true;
    return _remote.join(code);
  }

  Future<FamilyInvite> invite() => _remote.invite();

  Future<void> leave({String? familyId}) => _remote.leave(familyId: familyId);

  /// Todd's change (1.0.41): make [familyId] this account's current family (null = "Just me": your own plan and list).
  /// The tables follow through the family listener (FamilyRoute keeps your own plan and list in their stash).
  Future<void> switchTo(String? familyId) async {
    if (familyId == _family.value?.id) return;
    await _remote.switchTo(familyId);
  }

  Future<void> remove(String uid) => _remote.leave(uid: uid);

  Future<void> rename(String name) async {
    final Family? f = _family.value;
    if (f == null) return;
    await _remote.rename(f.id, name);
  }

  /// Todd's change (1.0.39): advanced features off (or back on) for every member of the family.
  Future<void> setAdvancedOff(bool off) async {
    final Family? f = _family.value;
    if (f == null) return;
    await _remote.setAdvancedOff(f.id, off);
  }

  /// After a pack purchase: the family may sync now.
  Future<void> recheck() async {
    if (_family.value == null) return;
    try {
      await _remote.refreshEntitlement();
    } on Object {
      // offline: the doc's flag stays
    }
  }

  /// "Keep them for later": the person's own plan and list stay in the stash until they leave.
  void keepForLater() => _mergeOffer.value = false;

  /// "Add them to the family's": copies the stashed plan (new ids) and list into the family's.
  Future<void> mergeMine() async {
    _mergeOffer.value = false;
    final String? uid = _uid;
    final Family? f = _family.value;
    if (uid == null || f == null) return;
    final FamilyStash? stash = _route.stashOf(uid);
    if (stash == null) return;
    final List<PlanEntry> entries = <PlanEntry>[];
    for (final StashedRow r in stash.plan) {
      if (r.deleted) continue;
      final PlanEntry? e = SyncMappers.decodePlan(r.id, LocalSyncStore.parseFields(r.fieldsJson));
      if (e != null) entries.add(e.copyWith(id: Ids.newId()));
    }
    if (entries.isNotEmpty) {
      await _plan.upsertAll(entries);
      for (final PlanEntry e in entries) {
        await shareRecipeOf(e.recipeId);
      }
    }
    final List<GroceryItem> items = <GroceryItem>[];
    for (final StashedRow r in stash.grocery) {
      if (r.deleted) continue;
      final GroceryItem? g = SyncMappers.decodeGrocery(r.id, LocalSyncStore.parseFields(r.fieldsJson));
      if (g != null) items.add(g);
    }
    if (items.isNotEmpty) await _grocery.addItems(items);
  }

  /// Puts the snapshot of the person's own recipe [recipeId] up for the family (nothing when it isn't theirs).
  Future<void> shareRecipeOf(String? recipeId) async {
    final Family? f = _family.value;
    final String? uid = _uid;
    if (recipeId == null || f == null || uid == null || _route.active.value != f.id) return;
    final Recipe? r = await _recipes.get(recipeId);
    if (r == null) return;
    try {
      await _remote.putRecipe(f.id, FamilyRecipe.of(r, sharedBy: uid, at: _now()));
    } on Object {
      // Firestore keeps it queued offline; a refusal (left meanwhile) has nowhere to go.
    }
  }

  /// The recipe for a plan entry or wish: the person's own copy, else the family's snapshot.
  Future<Recipe?> recipeFor(String recipeId) async =>
      await _recipes.get(recipeId) ?? _snapshots.value[recipeId]?.toRecipe();

  /// "Save to my box": a copy of the family's snapshot as a new recipe of the person's own.
  Future<Recipe?> saveToMyBox(String recipeId) async {
    final FamilyRecipe? s = _snapshots.value[recipeId];
    if (s == null) return null;
    return _recipes.save(s.toRecipe().copyWith(id: ''));
  }

  /// "Sounds good" on a recipe of the person's own.
  Future<MealWish?> wish(Recipe recipe) async {
    final Family? f = _family.value;
    final String? uid = _uid;
    if (f == null || uid == null) return null;
    String name = '';
    for (final FamilyMember m in f.members) {
      if (m.uid == uid) name = m.name;
    }
    final MealWish w = MealWish(
      id: Ids.newId(),
      recipeId: recipe.id,
      title: recipe.title,
      wishedBy: uid,
      wishedByName: name,
      wishedAt: _now(),
    );
    await _remote.putRecipe(f.id, FamilyRecipe.of(recipe, sharedBy: uid, at: _now()));
    await _remote.putWish(f.id, w);
    return w;
  }

  /// Puts a wish on [epochDay] (through the plan, so it lands in the family's plan) and marks it planned.
  Future<PlanEntry?> planWish(MealWish w, int epochDay, {MealSlot? slot}) async {
    final Family? f = _family.value;
    if (f == null) return null;
    final PlanEntry entry = PlanEntry(Ids.newId(), epochDay, PlanKind.recipe, w.title, recipeId: w.recipeId, course: slot);
    await _plan.upsert(entry);
    await _remote.putWish(f.id, MealWish(
      id: w.id,
      recipeId: w.recipeId,
      title: w.title,
      wishedBy: w.wishedBy,
      wishedByName: w.wishedByName,
      wishedAt: w.wishedAt,
      plannedFor: epochDay,
      planEntryId: entry.id,
    ));
    return entry;
  }

  Future<void> dropWish(MealWish w) async {
    final Family? f = _family.value;
    if (f == null) return;
    await _remote.putWish(f.id, w, deleted: true);
  }

  Future<void> dispose() async {
    await _authSub?.cancel();
    _authSub = null;
    _familySub?.close();
    _choicesSub?.close();
    _closeData();
    _stopPlanWatch();
  }
}
