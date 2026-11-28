// Port of core/data/Repositories.kt: RecipeRepository, PantryRepository, PlanRepository, GroceryRepository,
// BoxRepository.
//
// Same rules as Kotlin: a row and its queued sync write go in one transaction with ONE timestamp; read-modify-write
// changes take the repository's write lock first, then the transaction (Kotlin Mutex + withTransaction; the compat
// Mutex is FIFO and not reentrant, like kotlinx's). Room Flows are drift watch streams: `distinctUntilChanged` is
// Stream.distinct, `conflate` + `map` is asyncMap.
import 'dart:convert';

import 'package:collection/collection.dart';

import '../domain/cooking/make_time.dart';
import '../domain/grocery/grocery.dart';
import '../domain/kotlin_compat.dart';
import '../domain/kotlinx_json.dart';
import '../domain/misc.dart';
import '../domain/model/meal_slot.dart';
import '../domain/model/models.dart';
import '../domain/pantry/pantry_draw.dart';
import '../domain/photo_backup.dart';
import '../domain/recipe_photos.dart';
import 'database/recipe_database.dart' hide CookLog;
import 'recipe_decoder.dart';
import 'sync_outbox_writer.dart';

export 'sync_outbox_writer.dart' show Clock;

/// Kotlin `Recipe.toRecipeEntity()` (shared with sync, which writes remote changes straight into the table).
RecipeEntity toRecipeEntity(Recipe r) {
  final StringBuffer search = StringBuffer()
    ..write(r.title.kotlinLowercase())
    ..write(' ');
  for (final Ingredient i in r.ingredients) {
    search
      ..write(i.name.kotlinLowercase())
      ..write(' ');
  }
  for (final String t in r.tags) {
    search
      ..write(t.kotlinLowercase())
      ..write(' ');
  }
  return RecipeEntity(
      r.id, r.boxId, r.title, search.toString(), r.favorite, RecipeJson.encodeRecipe(r), r.createdAt, r.updatedAt);
}

/// Kotlin `RecipeRepository`.
class RecipeRepository {
  RecipeRepository(this._db, this._clock, [SyncOutboxWriter? outbox]) : _outbox = outbox ?? SyncOutboxWriter.none(_db);

  final RecipeDatabase _db;
  final Clock _clock;
  final SyncOutboxWriter _outbox;

  /// Read-modify-write updates (favourite, rating, simplify, cook log) are serialised so taps never overwrite each other.
  final Mutex _writeLock = Mutex();

  /// Shared by every screen: a change decodes only the rows it touched.
  final RecipeDecoder decoder = RecipeDecoder();

  RecipeDao get _dao => _db.recipesDao();

  Stream<List<Recipe>> observeBox([String boxId = myBox]) => _decoded(_dao.observeBox(boxId));

  Stream<List<Recipe>> observeAll() => _decoded(_dao.observeAll());

  Stream<Recipe?> observe(String id) => _dao.observe(id).map((RecipeEntity? e) => e == null ? null : _toRecipe(e)).distinct();

  Future<Recipe?> get(String id) async {
    final RecipeEntity? e = await _dao.get(id);
    return e == null ? null : _toRecipe(e);
  }

  Future<List<Recipe>> all() async => decoder.decode(await _dao.all());

  Stream<List<Recipe>> _decoded(Stream<List<RecipeEntity>> rows) => rows.asyncMap(decoder.decode).distinct(_sameObjects);

  /// Unchanged rows give the very same objects back, so this costs nothing (no deep comparison of the box).
  static bool _sameObjects(List<Recipe> a, List<Recipe> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

  Future<int> count() => _dao.count();

  /// Saves and returns the stored copy (id assigned, timestamps set).
  Future<Recipe> save(Recipe recipe) => _save(recipe, exactPhotoRef: false);

  /// [exactPhotoRef]: [recipe] was made from the row as it is now (Undo), so its photoRef is meant, null included.
  Future<Recipe> _save(Recipe recipe, {required bool exactPhotoRef}) => _db.withTransaction(() async {
        // Read inside the transaction: whoever writes last also carries the later time.
        final int now = _clock();
        final Recipe? existing = recipe.id.kotlinIsNotBlank ? await get(recipe.id) : null;
        final Recipe stored = recipe.copyWith(
          id: recipe.id.kotlinIsBlank ? Ids.newId() : recipe.id,
          photoRef: existing == null || exactPhotoRef ? recipe.photoRef : PhotoRefs.afterSave(existing, recipe),
          createdAt: recipe.createdAt == 0 ? now : recipe.createdAt,
          updatedAt: now,
        );
        await _dao.upsert(toRecipeEntity(stored));
        await _noteReplaced(existing?.photoRef, stored.photoRef, now);
        await _outbox.recipe(existing, stored, at: now);
        return stored;
      });

  /// A backed-up photo that was replaced or removed is deleted later, once nothing points at it (PhotoBackup.sweep).
  Future<void> _noteReplaced(String? old, String? neu, int now) async {
    final String? uid = PhotoRefs.parse(old)?.uid;
    if (uid == null) return;
    if (old != null && old != neu) {
      await _db.photoNotesDao().addIfNew(PhotoNoteEntity(old, uid, PhotoNoteEntity.delete, now));
    }
  }

  /// Photo backup: recipe id -> (the photo that was uploaded, its Storage path). Touches nothing else.
  Future<void> setPhotoRefs(String uid, Map<String, (String, String)> refs) async {
    if (refs.isEmpty) return;
    await _alone(() async {
      for (final MapEntry<String, (String, String)> e in refs.entries) {
        final (String photo, String ref) = e.value;
        final Recipe? now = await get(e.key);
        if (now == null || now.photo != photo) {
          await _noteReplaced(ref, null, _clock());
          continue;
        }
        if (now.photoRef == ref) continue;
        await _noteReplaced(now.photoRef, ref, _clock());
        await _dao.setJson(e.key, RecipeJson.encodeRecipe(now.copyWith(photoRef: ref)));
        await _outbox.photoRef(uid, now, ref);
      }
    });
  }

  Future<void> saveAll(List<Recipe> recipes) async {
    final int now = _clock();
    final Map<String, Recipe> here = recipes.isEmpty
        ? const <String, Recipe>{}
        : <String, Recipe>{for (final Recipe r in await all()) r.id: r};
    final List<Recipe> stored = <Recipe>[
      for (final Recipe r in recipes)
        (here[r.id] == null ? r : r.copyWith(photoRef: PhotoRefs.afterSave(here[r.id]!, r))).let((Recipe it) =>
            it.copyWith(createdAt: it.createdAt == 0 ? now : it.createdAt, updatedAt: it.updatedAt > 0 ? it.updatedAt : now)),
    ];
    final List<RecipeEntity> rows = stored.map(toRecipeEntity).toList();
    await _db.withTransaction(() async {
      final Map<String, Recipe> before =
          _outbox.active ? <String, Recipe>{for (final Recipe r in await all()) r.id: r} : const <String, Recipe>{};
      await _dao.upsertAll(rows);
      // Stamped with each recipe's own updatedAt: the seeded samples (SampleRecipes.sampleTimestamp) must lose to any
      // real cloud edit; everything else saved here was stamped `now` anyway.
      for (final Recipe it in stored) {
        await _outbox.recipe(before[it.id], it, at: it.updatedAt);
      }
    });
  }

  /// A file import: brand-new rows, all or none, stamped [at]; whatever [recipes] or [check] throws undoes everything.
  /// [keepCreatedAt] (Todd's change 1.0.15, a Coquina export): a recipe's own createdAt stays.
  Future<void> addNew(Iterable<Recipe> recipes, int at, {void Function()? check, bool keepCreatedAt = false}) async {
    final void Function() checkNow = check ?? () {};
    await _db.withTransaction(() async {
      for (final List<Recipe> part in recipes.slices(50)) {
        checkNow();
        final List<Recipe> stored = <Recipe>[
          for (final Recipe r in part)
            r.copyWith(createdAt: keepCreatedAt && r.createdAt > 0 ? r.createdAt : at, updatedAt: at),
        ];
        await _dao.upsertAll(stored.map(toRecipeEntity).toList());
        for (final Recipe it in stored) {
          await _outbox.recipe(null, it, at: at);
        }
      }
      checkNow();
    });
  }

  /// Undo of [addNew]: deletes those of [ids] still as they were written [at]. Second = how many were changed since.
  Future<(List<String>, int)> removeUnchanged(List<String> ids, int at) => _alone(() async {
        final List<String> removed = <String>[];
        int changed = 0;
        for (final String id in ids) {
          final RecipeEntity? row = await _dao.get(id);
          if (row == null) continue;
          if (row.updatedAt != at) {
            changed++;
            continue;
          }
          final int c = _clock();
          final int now = c > at + 1 ? c : at + 1;
          await _dao.softDelete(id, now);
          await _outbox.deleted(SyncCollection.recipes, id, at: now);
          removed.add(id);
        }
        return (removed, changed);
      });

  /// A row over 2 MB can't be read back from the database, and a synced document stops at 1 MB.
  static const int _maxJsonBytes = 900000;

  static bool fits(Recipe r) {
    final String text = RecipeJson.encodeRecipe(r);
    return text.length <= _maxJsonBytes ~/ 3 || utf8.encode(text).length <= _maxJsonBytes;
  }

  Future<void> delete(String id) => _db.withTransaction(() async {
        final int now = _clock();
        await _dao.softDelete(id, now);
        await _outbox.deleted(SyncCollection.recipes, id, at: now);
      });

  /// Runs [block] alone, reads and writes together.
  Future<T> _alone<T>(Future<T> Function() block) => _writeLock.withLock(() => _db.withTransaction(block));

  Future<Recipe?> update(String id, Recipe Function(Recipe) change) => _alone(() async {
        final Recipe? r = await get(id);
        return r == null ? null : save(change(r));
      });

  /// Like [update], but writes nothing at all (no timestamp, nothing for sync) when [change] answers null.
  Future<Recipe?> updateIf(String id, Recipe? Function(Recipe) change, {bool exactPhotoRef = false}) => _alone(() async {
        final Recipe? r = await get(id);
        final Recipe? changed = r == null ? null : change(r);
        return changed == null ? null : _save(changed, exactPhotoRef: exactPhotoRef);
      });

  /// Merging duplicates, and its Undo: the cooks follow the recipe, and so do their docs in the account.
  Future<void> moveCooks(List<String> ids, String from, String to) async {
    if (ids.isEmpty) return;
    await _db.withTransaction(() async {
      final List<CookLogEntity> moving = await _db.cookLogDao().of(ids, from);
      await _db.cookLogDao().move(ids, from, to);
      final String? me = _outbox.owner;
      if (me == null) return;
      for (final CookLogEntity c in moving) {
        if (c.ownerUid == me && PhotoRefs.isOwn(c.photoRef, me)) {
          await _outbox.enqueue('users/$me/cooks', c.id, <String, JsonElement>{'recipeId': JsonPrimitive(to)}, _clock());
        }
      }
    });
  }

  /// Sync gave up sending [ref]: while the photo file is here, photo backup works it out again.
  Future<void> photoRefNotSent(String id, String ref) async {
    await _alone(() async {
      final Recipe? now = await get(id);
      if (now != null && now.photoRef == ref && now.photo != null && RecipePhotos.isWorkingLocal(now.photo)) {
        await _dao.setJson(id, RecipeJson.encodeRecipe(now.copyWith(photoRef: null)));
      }
    });
  }

  Future<Recipe?> toggleFavorite(String id) => update(id, (Recipe it) => it.copyWith(favorite: !it.favorite));

  Future<Recipe?> setRating(String id, int? rating) => update(id, (Recipe it) => it.copyWith(rating: rating));

  /// Todd's change (1.0.39): "how easy was this to make" set on the recipe screen (1, 3 or 5; see EaseLevel).
  Future<Recipe?> setEase(String id, int ease) => update(id, (Recipe it) => it.copyWith(easeRating: ease));

  /// Todd's change (1.0.39): the main protein, picked on the recipe screen (one of ProteinGuess.names).
  Future<Recipe?> setProtein(String id, String protein) => update(id, (Recipe it) => it.copyWith(protein: protein));

  /// The original steps are never touched.
  Future<Recipe?> setSimplified(String id, List<Step>? steps) =>
      update(id, (Recipe it) => it.copyWith(simplifiedSteps: steps));

  /// Puts a photo file on a recipe that has none to show on this phone. False = not needed any more.
  Future<bool> restorePhoto(String id, String path) => _alone(() async {
        final Recipe? current = await get(id);
        if (current == null) return false;
        if (RecipePhotos.usable(current.photo) != null) return false;
        await _dao.setJson(id, RecipeJson.encodeRecipe(current.copyWith(photo: path)));
        return true;
      });

  /// [ease] (Todd's change 1.0.5): "how easy was this to make", kept on the recipe like the stars.
  /// [makeSeconds] (Todd's change 1.0.29): how long this cook took (MakeTime), added to the recipe's average.
  Future<void> logCook(CookLog log, {int? ease, int? makeSeconds}) async {
    await _db.cookLogDao().upsert(CookLogEntity(log.id.kotlinIsBlank ? Ids.newId() : log.id, log.recipeId, log.cookedAt,
        log.rating, log.note, log.photo, ownerUid: _outbox.owner));
    await update(
        log.recipeId,
        (Recipe it) => MakeTime.add(
            it.copyWith(
                cookedCount: it.cookedCount + 1, rating: log.rating ?? it.rating, easeRating: ease ?? it.easeRating),
            makeSeconds));
  }

  /// Todd's change (1.0.15): every cook on this phone (Export my recipes), oldest first.
  Future<List<CookLog>> allCooks() async {
    final List<CookLogEntity> rows = List<CookLogEntity>.of(await _db.cookLogDao().all());
    rows.sort((CookLogEntity a, CookLogEntity b) => a.cookedAt.compareTo(b.cookedAt));
    return <CookLog>[
      for (final CookLogEntity e in rows) CookLog(e.id, e.recipeId, e.cookedAt, rating: e.rating, note: e.note, photo: e.photo),
    ];
  }

  /// Todd's change (1.0.15): cooks brought in by an import, as they were (the recipe's cookedCount, rating and ease
  /// came with it, so nothing is counted again). One whose id is taken gets a new id. Answers how many.
  Future<int> addCooks(List<CookLog> cooks) async {
    if (cooks.isEmpty) return 0;
    final Set<String> here = (await _db.cookLogDao().ids()).toSet();
    int added = 0;
    await _db.withTransaction(() async {
      for (final CookLog c in cooks) {
        final String id = c.id.kotlinIsBlank || here.contains(c.id) ? Ids.newId() : c.id;
        here.add(id);
        await _db.cookLogDao().upsert(
            CookLogEntity(id, c.recipeId, c.cookedAt, c.rating, c.note, c.photo, ownerUid: _outbox.owner));
        added++;
      }
    });
    return added;
  }

  /// Recipe id -> when it was last cooked on this phone.
  Future<Map<String, int>> lastCooked() async =>
      <String, int>{for (final LastCooked l in await _db.cookLogDao().lastCooked()) l.recipeId: l.cookedAt};

  Recipe _toRecipe(RecipeEntity e) => RecipeJson.decodeRecipe(e.json);
}

extension _Let<T> on T {
  R let<R>(R Function(T) f) => f(this);
}

/// Kotlin `PantryRepository`.
class PantryRepository {
  PantryRepository(this._db, this._clock, [SyncOutboxWriter? outbox]) : _outbox = outbox ?? SyncOutboxWriter.none(_db);

  final RecipeDatabase _db;
  final Clock _clock;
  final SyncOutboxWriter _outbox;

  /// Every change is read, work out, write: one at a time, or quick taps undo each other.
  final Mutex _writeLock = Mutex();
  int _lastStamp = 0;

  PantryDao get _dao => _db.pantryDao();

  Stream<List<PantryItem>> observe() => _dao
      .observe()
      .map((List<PantryEntity> l) => l.map(_toItem).toList())
      .distinct(const ListEquality<PantryItem>().equals);

  Future<List<PantryItem>> all() async => (await _dao.all()).map(_toItem).toList();

  /// Two changes in the same millisecond get different stamps (sync breaks an exact tie by value, not by order).
  int _stamp() {
    final int now = _clock();
    final int next = now <= _lastStamp && _lastStamp - now < 1000 ? _lastStamp + 1 : now;
    _lastStamp = next;
    return next;
  }

  Future<T> _change<T>(Future<T> Function() block) => _writeLock.withLock(() => _db.withTransaction(block));

  Future<void> upsert(List<PantryItem> items) => _change(() => _write(items));

  Future<void> _write(List<PantryItem> items) async {
    final int now = _stamp();
    final Map<String, PantryItem> before =
        _outbox.active ? <String, PantryItem>{for (final PantryItem p in await all()) p.id: p} : const <String, PantryItem>{};
    // reconciled(): a copy(level = ...) keeps a stale fraction; the level name wins.
    final List<PantryItem> stored = <PantryItem>[
      for (final PantryItem it in items)
        it.reconciled().copyWith(id: it.id.kotlinIsBlank ? Ids.newId() : it.id, updatedAt: now),
    ];
    await _dao.upsertAll(stored.map(_toEntity).toList());
    for (final PantryItem it in stored) {
      await _outbox.pantry(before[it.id], it, at: now);
    }
  }

  Future<PantryItem?> _stored(String id) async => (await all()).firstWhereOrNull((PantryItem it) => it.id == id);

  /// A whole bucket (long-press menu): the fraction goes to its top value. Only the level changes.
  Future<void> setLevel(PantryItem item, PantryLevel level) =>
      _change(() async => _writeLevel(await _stored(item.id) ?? item, level));

  Future<void> _writeLevel(PantryItem item, PantryLevel level) => _write(<PantryItem>[
        item.withLevel(level).copyWith(usesSinceRestock: level == PantryLevel.full ? 0 : item.usesSinceRestock),
      ]);

  /// One tap on the gauge drops one full bar; OUT wraps to full. Null when the item is gone.
  Future<PantryLevel?> tap(PantryItem item) => _change(() async {
        // The stored row, not the (possibly a frame old) item the screen drew: two quick taps must be two bars.
        final PantryItem? current = await _stored(item.id);
        if (current == null) return null;
        final PantryLevel next = current.level.next();
        await _writeLevel(current, next);
        return next;
      });

  Future<void> delete(String id) => _change(() async {
        final int now = _stamp();
        await _dao.softDelete(id, now);
        await _outbox.deleted(SyncCollection.pantry, id, at: now);
      });

  /// "I made this": the recipe's herbs, spices, blends, basics and oils drain by the amount used (PantryDraw).
  Future<List<PantryUse>> drawDown(Recipe recipe, {double factor = 1.0}) => _change(() async {
        final List<PantryItem> shelf = await all();
        final List<PantryUse> uses = PantryDraw.draw(recipe, shelf, _clock(), factor: factor);
        if (uses.isNotEmpty) await _write(<PantryItem>[for (final PantryUse u in uses) u.after]);
        return uses;
      });

  /// Undo of [drawDown]: puts back each item exactly as it was; an item changed again since is left alone.
  Future<void> undoDraw(List<PantryUse> uses) => _change(() async {
        final Map<String, PantryItem> now = <String, PantryItem>{for (final PantryItem p in await all()) p.id: p};
        final List<PantryItem> restore = <PantryItem>[
          for (final PantryUse u in uses)
            if (now[u.after.id] case final PantryItem it
                when it.fraction == u.after.fraction &&
                    it.level == u.after.level &&
                    it.usesSinceRestock == u.after.usesSinceRestock)
              u.before,
        ];
        if (restore.isNotEmpty) await _write(restore);
      });

  PantryItem _toItem(PantryEntity e) => PantryItem(e.id, e.name,
          category: e.category,
          level: e.level,
          note: e.note,
          usesSinceRestock: e.usesSinceRestock,
          updatedAt: e.updatedAt,
          fraction: e.fraction)
      .reconciled();

  PantryEntity _toEntity(PantryItem p) =>
      PantryEntity(p.id, p.name, p.category, p.level, p.note, p.usesSinceRestock, p.updatedAt, fraction: p.fraction);
}

/// Kotlin `PlanRepository`.
class PlanRepository {
  PlanRepository(this._db, this._clock, [SyncOutboxWriter? outbox]) : _outbox = outbox ?? SyncOutboxWriter.none(_db);

  final RecipeDatabase _db;
  final Clock _clock;
  final SyncOutboxWriter _outbox;

  PlanDao get _dao => _db.planDao();

  /// Entries come back with a course: one a 0.2.4 phone wrote (no course) gets its recipe's default slot.
  Stream<List<PlanEntry>> observeRange(int fromDay, int toDay) => _dao.observeRange(fromDay, toDay).asyncMap(_resolve);

  Future<List<PlanEntry>> range(int fromDay, int toDay) async => _resolve(await _dao.range(fromDay, toDay));

  Future<void> upsert(PlanEntry entry) => upsertAll(<PlanEntry>[entry]);

  Future<void> upsertAll(List<PlanEntry> entries) async {
    final List<PlanEntry> stored = <PlanEntry>[
      for (final PlanEntry e in entries) e.copyWith(id: e.id.kotlinIsBlank ? Ids.newId() : e.id),
    ];
    await _db.withTransaction(() async {
      final int now = _clock();
      final Map<String, PlanEntry> before = _outbox.active
          ? <String, PlanEntry>{for (final PlanEntry p in await range(longMinValue, longMaxValue)) p.id: p}
          : const <String, PlanEntry>{};
      await _dao.upsertAll(<PlanEntity>[
        for (final PlanEntry it in stored)
          PlanEntity(it.id, it.epochDay, it.kind, it.title, it.recipeId, it.servings, it.note, it.makesExtra, now,
              course: it.course),
      ]);
      for (final PlanEntry it in stored) {
        await _outbox.plan(before[it.id], it, at: now);
      }
    });
  }

  Future<void> delete(String id) async {
    await _db.withTransaction(() async {
      final int now = _clock();
      await _dao.softDelete(id, now);
      await _outbox.deleted(SyncCollection.plan, id, at: now);
    });
  }

  /// Saves only the entries whose day and meal slot are still empty, and whose recipe is not already planned in the
  /// week from [weekStart]. Returns what was saved.
  Future<List<PlanEntry>> addWhereFree(List<PlanEntry> entries, int weekStart) async {
    if (entries.isEmpty) return const <PlanEntry>[];
    return _db.withTransaction(() async {
      final List<PlanEntry> there = await range(weekStart, weekStart + 6);
      final Set<(int, MealSlot)> takenSlots = <(int, MealSlot)>{
        for (final PlanEntry it in there) (it.epochDay, it.course ?? MealSlot.defaultSlot),
      };
      final Set<String> takenRecipes = <String>{
        for (final PlanEntry it in there)
          if (it.recipeId != null) it.recipeId!,
      };
      final List<PlanEntry> free = <PlanEntry>[];
      for (final PlanEntry e0 in entries) {
        final PlanEntry e = e0.copyWith(id: e0.id.kotlinIsBlank ? Ids.newId() : e0.id);
        final (int, MealSlot) slot = (e.epochDay, e.course ?? MealSlot.defaultSlot);
        final bool ok = !takenSlots.contains(slot) && (e.recipeId == null || !takenRecipes.contains(e.recipeId));
        if (ok) {
          takenSlots.add(slot);
          if (e.recipeId != null) takenRecipes.add(e.recipeId!);
          free.add(e);
        }
      }
      if (free.isNotEmpty) await upsertAll(free);
      return free;
    });
  }

  /// Undo of [addWhereFree]: removes them, except any moved or changed since. Returns how many went.
  Future<int> removeIfUnchanged(List<PlanEntry> entries) async {
    if (entries.isEmpty) return 0;
    return _db.withTransaction(() async {
      final Set<PlanEntry> there = (await range(
        entries.map((PlanEntry e) => e.epochDay).reduce((int a, int b) => a < b ? a : b),
        entries.map((PlanEntry e) => e.epochDay).reduce((int a, int b) => a > b ? a : b),
      ))
          .toSet();
      final List<PlanEntry> gone = <PlanEntry>[for (final PlanEntry it in entries) if (there.contains(it)) it];
      for (final PlanEntry it in gone) {
        await delete(it.id);
      }
      return gone.length;
    });
  }

  /// "Repeat a week": copies [fromDay]..+6 onto [toDay]..+6.
  Future<void> copyWeek(int fromDay, int toDay) async {
    final List<PlanEntry> src = await range(fromDay, fromDay + 6);
    await upsertAll(<PlanEntry>[
      for (final PlanEntry it in src) it.copyWith(id: Ids.newId(), epochDay: it.epochDay - fromDay + toDay),
    ]);
  }

  /// Moves an entry to another meal slot (same day).
  Future<void> setCourse(PlanEntry entry, MealSlot slot) => upsert(entry.copyWith(course: slot));

  Future<List<PlanEntry>> _resolve(List<PlanEntity> rows) async {
    final Map<String, Recipe?> recipes = <String, Recipe?>{};
    final List<PlanEntry> out = <PlanEntry>[];
    for (final PlanEntity row in rows) {
      final PlanEntry entry = _toEntry(row);
      if (entry.course != null) {
        out.add(entry);
        continue;
      }
      Recipe? recipe;
      final String? id = entry.recipeId;
      if (id != null) {
        if (!recipes.containsKey(id)) {
          final RecipeEntity? e = await _db.recipesDao().get(id);
          recipes[id] = e == null ? null : RecipeJson.decodeRecipe(e.json);
        }
        recipe = recipes[id];
      }
      out.add(entry.copyWith(course: PlanCourses.defaultSlot(recipe)));
    }
    return out;
  }

  PlanEntry _toEntry(PlanEntity e) => PlanEntry(e.id, e.epochDay, e.kind, e.title,
      recipeId: e.recipeId, servings: e.servings, note: e.note, makesExtra: e.makesExtra, course: e.course);
}

/// Kotlin `GroceryRepository`.
class GroceryRepository {
  GroceryRepository(this._db, this._clock, [SyncOutboxWriter? outbox]) : _outbox = outbox ?? SyncOutboxWriter.none(_db);

  final RecipeDatabase _db;
  final Clock _clock;
  final SyncOutboxWriter _outbox;

  /// Every list change is read-modify-write of the whole list: one at a time, or quick taps undo each other.
  final Mutex _writeLock = Mutex();

  GroceryDao get _dao => _db.groceryDao();

  Stream<List<GroceryItem>> observe() => _dao.observe().map((List<GroceryEntity> l) => l.map(_toItem).toList());

  Future<List<GroceryItem>> all() async => (await _dao.all()).map(_toItem).toList();

  /// Replaces the whole list (after a merge). Items no longer present are soft-deleted.
  Future<void> replaceAll(List<GroceryItem> items) => _writeLock.withLock(() => _replaceAllLocked(items));

  Future<void> _mutate(List<GroceryItem> Function(List<GroceryItem>) change) =>
      _writeLock.withLock(() => _db.withTransaction(() async => _replaceAllLocked(change(await all()))));

  Future<void> _replaceAllLocked(List<GroceryItem> items) => _db.withTransaction(() async {
        final List<GroceryEntity> beforeRows = await _dao.all();
        final Set<String> before = <String>{for (final GroceryEntity r in beforeRows) r.id};
        final int now = _clock();
        await _dao.upsertAll(<GroceryEntity>[for (int i = 0; i < items.length; i++) _toEntity(items[i], i, now)]);
        final Set<String> kept = <String>{for (final GroceryItem it in items) it.id};
        final List<String> gone = <String>[for (final String id in before) if (!kept.contains(id)) id];
        if (gone.isNotEmpty) await _dao.softDelete(gone, now);
        if (_outbox.active) {
          final Map<String, (GroceryItem, int)> old = <String, (GroceryItem, int)>{
            for (final GroceryEntity r in beforeRows) r.id: (_toItem(r), r.sortOrder),
          };
          for (int i = 0; i < items.length; i++) {
            await _outbox.grocery(old[items[i].id], items[i], i, at: now);
          }
          for (final String id in gone) {
            await _outbox.deleted(SyncCollection.grocery, id, at: now);
          }
        }
      });

  /// Merge a recipe's ingredients into the list.
  Future<void> addRecipe(Recipe recipe, {double factor = 1.0}) async {
    final List<GroceryItem> incoming = GroceryMerger.fromRecipe(recipe, factor);
    await _mutate((List<GroceryItem> it) => GroceryMerger.merge(it, incoming));
  }

  /// Merge a recipe's ingredients in, tagged with [source]. False, and nothing changed, when that source is already
  /// on the list, unless [force].
  Future<bool> addRecipeOnce(Recipe recipe, double factor, String source, {bool force = false}) async {
    final List<GroceryItem> incoming = GroceryMerger.fromRecipe(recipe, factor, source);
    return _writeLock.withLock(() => _db.withTransaction(() async {
          final List<GroceryItem> current = await all();
          if (!force && GroceryMerger.hasSource(current, source)) return false;
          await _replaceAllLocked(GroceryMerger.merge(current, incoming));
          return true;
        }));
  }

  /// Marks an item as wanted even though the pantry has it ("Add anyway").
  Future<void> setManual(String id) => _mutate((List<GroceryItem> list) =>
      <GroceryItem>[for (final GroceryItem it in list) it.id == id ? it.copyWith(manual: true) : it]);

  /// Removes one item (the list row's Remove).
  Future<void> remove(String id) =>
      _mutate((List<GroceryItem> list) => <GroceryItem>[for (final GroceryItem it in list) if (it.id != id) it]);

  Future<void> addItems(List<GroceryItem> items) => _mutate((List<GroceryItem> it) => GroceryMerger.merge(it, items));

  /// Todd's change (1.0.18): [addItems] that says what it did, for Undo: (before, after) per line it added (before
  /// null) or merged into.
  Future<List<(GroceryItem?, GroceryItem)>> addItemsForUndo(List<GroceryItem> items) async {
    final List<(GroceryItem?, GroceryItem)> changed = <(GroceryItem?, GroceryItem)>[];
    await _mutate((List<GroceryItem> list) {
      changed.clear();
      final Map<String, GroceryItem> before = <String, GroceryItem>{for (final GroceryItem it in list) it.id: it};
      final List<GroceryItem> merged = GroceryMerger.merge(list, items);
      for (final GroceryItem it in merged) {
        final GroceryItem? was = before[it.id];
        if (was != it) changed.add((was, it));
      }
      return merged;
    });
    return changed;
  }

  /// Todd's change (1.0.18): Undo of [addItemsForUndo]. A line it added goes, a line it merged into goes back to what
  /// it was; a line changed again since (ticked, edited) is left alone.
  Future<void> undoAdd(List<(GroceryItem?, GroceryItem)> changes) {
    final Map<String, (GroceryItem?, GroceryItem)> byId = <String, (GroceryItem?, GroceryItem)>{
      for (final (GroceryItem?, GroceryItem) c in changes) c.$2.id: c,
    };
    return _mutate((List<GroceryItem> list) {
      final List<GroceryItem> out = <GroceryItem>[];
      for (final GroceryItem item in list) {
        final (GroceryItem?, GroceryItem)? c = byId[item.id];
        if (c == null || c.$2 != item) {
          out.add(item);
        } else if (c.$1 != null) {
          out.add(c.$1!);
        }
      }
      return out;
    });
  }

  /// Todd's change (1.0.8): pushes these items to [store]'s cart (null = back to the master list only).
  Future<void> setStore(List<String> ids, String? store) {
    final Set<String> want = ids.toSet();
    return _mutate((List<GroceryItem> list) =>
        <GroceryItem>[for (final GroceryItem it in list) want.contains(it.id) ? it.copyWith(store: store) : it]);
  }

  Future<void> setChecked(String id, bool checked) => _mutate((List<GroceryItem> list) =>
      <GroceryItem>[for (final GroceryItem it in list) it.id == id ? it.copyWith(checked: checked) : it]);

  /// Changes which recipe some items came from. Returns before -> after.
  Future<List<(GroceryItem, GroceryItem)>> repointSource(String from, String to) async {
    if ((await all()).none((GroceryItem it) => it.sources.contains(from))) return const <(GroceryItem, GroceryItem)>[];
    final List<(GroceryItem, GroceryItem)> changed = <(GroceryItem, GroceryItem)>[];
    await _mutate((List<GroceryItem> list) => <GroceryItem>[
          for (final GroceryItem item in list)
            if (!item.sources.contains(from))
              item
            else
              () {
                final GroceryItem after = item.copyWith(
                    sources: <String>{for (final String s in item.sources) s == from ? to : s}.toList());
                changed.add((item, after));
                return after;
              }(),
        ]);
    return changed;
  }

  /// Undo of [repointSource], item id -> (sources before, after): only where the sources are still what it left.
  Future<void> restoreSources(Map<String, (List<String>, List<String>)> changes) => _mutate((List<GroceryItem> list) =>
      <GroceryItem>[
        for (final GroceryItem item in list)
          if (changes[item.id] case (final List<String> before, final List<String> after)
              when const ListEquality<String>().equals(item.sources, after))
            item.copyWith(sources: before)
          else
            item,
      ]);

  Future<void> clearChecked() =>
      _mutate((List<GroceryItem> list) => <GroceryItem>[for (final GroceryItem it in list) if (!it.checked) it]);

  Future<void> clearAll() => replaceAll(const <GroceryItem>[]);

  GroceryItem _toItem(GroceryEntity e) => RecipeJson.decodeGrocery(e.json);

  GroceryEntity _toEntity(GroceryItem g, int order, int now) =>
      GroceryEntity(g.id, g.checked, order, RecipeJson.encodeGrocery(g), now);
}

extension _None<T> on List<T> {
  bool none(bool Function(T) test) => !any(test);
}

/// The Library box switcher's list: "My box" + one per group. Fed by GroupsRepository.boxes (Phase 4).
class BoxRepository {
  BoxRepository(this.boxes);

  final StateFlow<List<Box>> boxes;
}
