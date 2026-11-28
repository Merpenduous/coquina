// Port of core/tidy/TidyRepository.kt: applies what a person accepted on the Tidy up screens, through the normal
// repositories (so it syncs, only the changed fields, last write wins per field). Each item is re-read first: one that
// changed since the review is left alone. What was there before goes into the TidyStore so the batch can be undone.
//
// Kotlin runs each write "to the end" under NonCancellable: a Dart future is never cancelled, so the lock alone is kept.
import 'package:meta/meta.dart';

import '../../data/database/recipe_database.dart';
import '../../data/repositories.dart';
import '../../data/sync_outbox_writer.dart';
import '../../data/tidy_store.dart';
import '../../domain/grocery/grocery.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/kotlinx_json.dart';
import '../../domain/misc.dart';
import '../../domain/model/models.dart';
import '../../domain/tidy/clean_up.dart';
import '../../domain/tidy/duplicates.dart';
import '../../domain/tidy/organize.dart';
import '../../domain/tidy/tidy_filters.dart';
import '../../domain/tidy/pantry_tidy.dart';

/// [changed] = how many were written; [stale] = names left alone because they changed since the review.
@immutable
final class ApplyResult {
  const ApplyResult(this.changed, this.stale, this.batchId);

  final int changed;
  final List<String> stale;
  final String? batchId;

  @override
  bool operator ==(Object other) =>
      other is ApplyResult && other.changed == changed && _listEq(other.stale, stale) && other.batchId == batchId;

  @override
  int get hashCode => Object.hash(changed, Object.hashAll(stale), batchId);

  @override
  String toString() => 'ApplyResult(changed=$changed, stale=$stale, batchId=$batchId)';
}

bool _listEq(List<Object?> a, List<Object?> b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// [leftAlone] = things edited again since, which Undo does not overwrite.
@immutable
final class UndoResult {
  const UndoResult(this.restored, this.leftAlone);

  final int restored;
  final int leftAlone;

  @override
  bool operator ==(Object other) => other is UndoResult && other.restored == restored && other.leftAlone == leftAlone;

  @override
  int get hashCode => Object.hash(restored, leftAlone);

  @override
  String toString() => 'UndoResult(restored=$restored, leftAlone=$leftAlone)';
}

class TidyRepository {
  TidyRepository({
    required this._db,
    required this._recipes,
    required this._pantry,
    required this._plan,
    required this._grocery,
    required this._store,
    required this._clock,
    required this._uid,
  });

  final RecipeDatabase _db;
  final RecipeRepository _recipes;
  final PantryRepository _pantry;
  final PlanRepository _plan;
  final GroceryRepository _grocery;
  final TidyStore _store;
  final Clock _clock;
  final String? Function() _uid;

  /// One Tidy up write or undo at a time (a double tap must not apply twice).
  final Mutex _lock = Mutex();

  Future<T> _toTheEnd<T>(Future<T> Function() block) => _lock.withLock(block);

  static UndoBatch _copy(UndoBatch b,
          {String? label, List<RecipeChange>? recipes, List<SourceChange>? sources, List<PantryChange>? pantry}) =>
      UndoBatch(
        b.id,
        b.tool,
        label ?? b.label,
        b.at,
        uid: b.uid,
        recipes: recipes ?? b.recipes,
        removed: b.removed,
        repointed: b.repointed,
        sources: sources ?? b.sources,
        pantry: pantry ?? b.pantry,
      );

  Future<ApplyResult> applyOrganize(List<(Recipe, OrganizeSuggestion)> reviewed, {required bool replace}) =>
      _toTheEnd(() => _applyToRecipes<OrganizeSuggestion>(
            TidyTool.organize,
            (int n) => 'Organized ${_recipesLabel(n)}',
            reviewed,
            (Recipe now, Recipe seen) =>
                _listEq(now.courses, seen.courses) && _listEq(now.tags, seen.tags) && now.title == seen.title,
            (Recipe now, OrganizeSuggestion s) => TidyFilters.applyOrganize(now, s, replace),
          ));

  Future<ApplyResult> applyCleanUp(List<(Recipe, CleanedText)> reviewed) => _toTheEnd(() => _applyToRecipes<CleanedText>(
        TidyTool.cleanUp,
        (int n) => 'Cleaned up ${_recipesLabel(n)}',
        reviewed,
        CleanUpLogic.sameText,
        CleanUpLogic.apply,
      ));

  /// Todd's change (1.0.39, "Tidy everything"): saves simplified steps (the recipe's own steps never change, so the
  /// original is always one tap away on the recipe screen too). [also] = steps per recipe id that also count as
  /// "not edited since" (the cleaned-up steps, when the same review cleaned it up first). Undone like any other Tidy
  /// up change; filed under Clean up, a tool every app version's undo list can read.
  Future<ApplyResult> applySimplify(List<(Recipe, List<Step>)> reviewed, {Map<String, List<Step>> also = const <String, List<Step>>{}}) =>
      _toTheEnd(() => _applyToRecipes<List<Step>>(
            TidyTool.cleanUp,
            (int n) => 'Simplified ${_recipesLabel(n)}',
            reviewed,
            (Recipe now, Recipe seen) =>
                _listEq(now.steps, seen.steps) || (also[seen.id] != null && _listEq(now.steps, also[seen.id]!)),
            (Recipe now, List<Step> steps) => now.copyWith(simplifiedSteps: steps),
          ));

  static String _recipesLabel(int n) => n == 1 ? '1 recipe' : '$n recipes';

  Future<ApplyResult> _applyToRecipes<T>(
    TidyTool tool,
    String Function(int) label,
    List<(Recipe, T)> reviewed,
    bool Function(Recipe now, Recipe seen) unchanged,
    Recipe Function(Recipe, T) change,
  ) async {
    final List<String> stale = <String>[];
    final List<RecipeChange> done = <RecipeChange>[];
    // Remembered before the first write, as intended; corrected below to what was really written.
    final List<RecipeChange> intended = <RecipeChange>[];
    for (final (Recipe seen, T value) in reviewed) {
      final Recipe? now = await _recipes.get(seen.id);
      if (now == null || !unchanged(now, seen)) continue;
      final Recipe after = change(now, value);
      if (after != now) intended.add(RecipeChange(now, after));
    }
    final UndoBatch batch = UndoBatch(Ids.newId(), tool, label(intended.length), _clock(), uid: _uid(), recipes: intended);
    if (intended.isNotEmpty) await _remember(batch);
    for (final (Recipe seen, T value) in reviewed) {
      Recipe? before;
      // Checked inside the repository's own write lock, so no local edit can slip in between check and write.
      final Recipe? after = await _recipes.updateIf(seen.id, (Recipe now) {
        before = now;
        if (!unchanged(now, seen)) return null;
        final Recipe c = change(now, value);
        return c != now ? c : null;
      });
      final Recipe? b = before;
      if (after != null && b != null) {
        done.add(RecipeChange(b, after));
      } else if (b == null || !unchanged(b, seen)) {
        stale.add(seen.title);
      }
    }
    if (done.isEmpty) {
      await _forget(batch.id);
      return ApplyResult(0, stale, null);
    }
    await _remember(_copy(batch, label: label(done.length), recipes: done));
    return ApplyResult(done.length, stale, batch.id);
  }

  /// Merges [others] into [keep]: content of [keep], everything personal from all of them. Plan entries, "from this
  /// recipe" marks on the grocery list and the cook history move to the kept copy before the others are removed.
  /// Nothing happens when any of them changed since the review.
  Future<ApplyResult> mergeDuplicates(Recipe keep, List<Recipe> others) => _toTheEnd(() async {
        final List<Recipe> stale = <Recipe>[];
        for (final Recipe seen in <Recipe>[keep, ...others]) {
          final Recipe? now = await _recipes.get(seen.id);
          if (now == null || !DuplicateFinder.sameContent(now, seen)) stale.add(seen);
        }
        if (others.isEmpty || others.any((Recipe it) => it.id == keep.id) || stale.isNotEmpty) {
          return ApplyResult(0, stale.map((Recipe it) => it.title).toList(), null);
        }

        // Remembered before the first write, as intended: whatever happens next, the copies can be brought back.
        final List<PlanEntry> allPlans = await _plan.range(longMinValue, longMaxValue);
        final List<Repointed> repointed = <Repointed>[
          for (final Recipe other in others)
            Repointed(
              other.id,
              keep.id,
              planIds: allPlans.where((PlanEntry it) => it.recipeId == other.id).map((PlanEntry it) => it.id).toList(),
              cookLogIds: await _db.cookLogDao().idsFor(other.id),
            ),
        ];
        UndoBatch batch = UndoBatch(
          Ids.newId(),
          TidyTool.duplicates,
          'Merged ${others.length + 1} copies of ${keep.title}',
          _clock(),
          uid: _uid(),
          recipes: <RecipeChange>[RecipeChange(keep, DuplicateFinder.merge(keep, others))],
          removed: others,
          repointed: repointed,
        );
        await _remember(batch);
        Recipe? before;
        final Recipe? after = await _recipes.updateIf(keep.id, (Recipe now) {
          before = now;
          return DuplicateFinder.sameContent(now, keep) ? DuplicateFinder.merge(now, others) : null;
        });
        if (after == null) {
          await _forget(batch.id);
          return ApplyResult(0, <String>[keep.title], null);
        }
        batch = _copy(batch, recipes: <RecipeChange>[RecipeChange(before!, after)]);
        await _remember(batch);
        final Map<String, SourceChange> sources = <String, SourceChange>{};
        for (int i = 0; i < others.length; i++) {
          final Recipe other = others[i];
          final Repointed moved = repointed[i];
          final List<PlanEntry> entries = (await _plan.range(longMinValue, longMaxValue))
              .where((PlanEntry it) => moved.planIds.contains(it.id) && it.recipeId == other.id)
              .toList();
          if (entries.isNotEmpty) await _plan.upsertAll(entries.map((PlanEntry it) => it.copyWith(recipeId: keep.id)).toList());
          await _recipes.moveCooks(moved.cookLogIds, other.id, keep.id);
          for (final (GroceryItem b, GroceryItem a)
              in await _grocery.repointSource(GroceryMerger.recipeSource(other.id), GroceryMerger.recipeSource(keep.id))) {
            sources[a.id] = SourceChange(a.id, sources[a.id]?.before ?? b.sources, a.sources);
          }
        }
        if (sources.isNotEmpty) await _remember(_copy(batch, sources: sources.values.toList()));
        for (final Recipe it in others) {
          await _recipes.delete(it.id);
        }
        return ApplyResult(others.length, const <String>[], batch.id);
      });

  Future<void> markNotDuplicates(List<Recipe> recipes) => _store.update((TidyData d) {
        final List<String> pairs = <String>[
          for (int i = 0; i < recipes.length; i++)
            for (final Recipe b in recipes.skip(i + 1)) DuplicateFinder.pairKey(recipes[i].id, b.id),
        ];
        return d.copyWith(notDuplicates: <String>{...d.notDuplicates, ...pairs});
      });

  Future<Set<String>> notDuplicates() async => (await _store.load()).notDuplicates;

  Future<ApplyResult> mergePantry(List<PantryMerge> reviewed) => _toTheEnd(() async {
        final List<String> stale = <String>[];
        final List<PantryChange> changes = <PantryChange>[];
        String label(int n) => 'Merged $n pantry item${n == 1 ? '' : 's'}';
        // Remembered before the first write, as intended; corrected below to what was really written.
        final Map<String, PantryItem> shelf = <String, PantryItem>{for (final PantryItem it in await _pantry.all()) it.id: it};
        final List<PantryMerge> fresh = reviewed
            .where((PantryMerge m) => m.items.every((PantryItem seen) => shelf[seen.id] != null && _same(shelf[seen.id]!, seen)))
            .toList();
        final UndoBatch batch = UndoBatch(
          Ids.newId(),
          TidyTool.pantry,
          label(fresh.length),
          _clock(),
          uid: _uid(),
          pantry: <PantryChange>[
            for (final PantryMerge m in fresh) ...<PantryChange>[
              PantryChange(shelf[m.merged.id]!, after: m.merged),
              for (final PantryItem it in m.removed) PantryChange(shelf[it.id]!),
            ],
          ],
        );
        if (fresh.isNotEmpty) await _remember(batch);
        for (final PantryMerge m in reviewed) {
          final Map<String, PantryItem> now = <String, PantryItem>{for (final PantryItem it in await _pantry.all()) it.id: it};
          if (m.items.any((PantryItem seen) => now[seen.id] == null || !_same(now[seen.id]!, seen))) {
            stale.add(m.merged.name);
            continue;
          }
          final PantryItem keptBefore = now[m.merged.id]!;
          await _pantry.upsert(<PantryItem>[m.merged]);
          final PantryItem keptAfter = (await _pantry.all()).firstWhere((PantryItem it) => it.id == m.merged.id);
          changes.add(PantryChange(keptBefore, after: keptAfter));
          for (final PantryItem it in m.removed) {
            changes.add(PantryChange(now[it.id]!));
            await _pantry.delete(it.id);
          }
        }
        if (changes.isEmpty) {
          await _forget(batch.id);
          return ApplyResult(0, stale, null);
        }
        final int merged = changes.where((PantryChange it) => it.after != null).length;
        await _remember(_copy(batch, label: label(merged), pantry: changes));
        return ApplyResult(merged, stale, batch.id);
      });

  static bool _same(PantryItem a, PantryItem b) => a.copyWith(updatedAt: 0) == b.copyWith(updatedAt: 0);

  /// Adds the batch, or corrects the one already there with the same id.
  Future<void> _remember(UndoBatch batch) => _store.update((TidyData d) =>
      d.copyWith(batches: <UndoBatch>[batch, ...d.batches.where((UndoBatch it) => it.id != batch.id)]));

  Future<void> _forget(String batchId) =>
      _store.update((TidyData d) => d.copyWith(batches: d.batches.where((UndoBatch it) => it.id != batchId).toList()));

  /// Todd's change (1.0.5): "Give ability to dismiss recent changes". The batch stops being offered for Undo; nothing in
  /// the box changes. [batchIds] null = all of this account's.
  Future<void> dismiss([Set<String>? batchIds]) async {
    final String? me = _uid();
    await _store.update((TidyData d) => d.copyWith(
        batches: d.batches
            .where((UndoBatch it) => it.uid != me || (batchIds != null && !batchIds.contains(it.id)))
            .toList()));
  }

  /// What can be undone, newest first: this account's batches only.
  Future<List<UndoBatch>> undoable() async =>
      (await _store.load()).batches.where((UndoBatch it) => it.uid == _uid()).toList();

  /// Puts a batch back as new writes. Anything changed again since (here or on another phone) is left as it is now.
  Future<UndoResult> undo(String batchId) => _toTheEnd(() async {
        final UndoBatch? batch = (await undoable()).where((UndoBatch it) => it.id == batchId).firstOrNull;
        if (batch == null) return const UndoResult(0, 0);
        int restored = 0;
        int leftAlone = 0;
        // A batch that was cut short can hold things that were never changed: those are fine as they are.
        for (final Recipe gone in batch.removed) {
          final Recipe? now = await _recipes.get(gone.id);
          if (now == null) {
            await _recipes.save(gone);
            restored++;
          } else if (!DuplicateFinder.sameContent(now, gone)) {
            leftAlone++;
          }
        }
        for (final Repointed r in batch.repointed) {
          final List<PlanEntry> entries = (await _plan.range(longMinValue, longMaxValue))
              .where((PlanEntry it) => r.planIds.contains(it.id) && it.recipeId == r.to)
              .toList();
          if (entries.isNotEmpty) await _plan.upsertAll(entries.map((PlanEntry it) => it.copyWith(recipeId: r.from)).toList());
          await _recipes.moveCooks(r.cookLogIds, r.to, r.from);
        }
        if (batch.sources.isNotEmpty) {
          await _grocery.restoreSources(<String, (List<String>, List<String>)>{
            for (final SourceChange it in batch.sources) it.itemId: (it.before, it.after),
          });
        }
        for (final RecipeChange c in batch.recipes) {
          bool skipped = false;
          final Recipe? written = await _recipes.updateIf(c.after.id, (Recipe now) {
            final (Map<String, JsonElement> back, bool missed) = _putBack(
              SyncMappers.recipeFields(now),
              SyncMappers.recipeFields(c.before),
              SyncMappers.recipeFields(c.after),
              const <String>{'updatedAt'},
            );
            skipped = missed;
            return SyncMappers.decodeRecipe(now.id, back) ?? now;
          }, exactPhotoRef: true);
          if (written == null || skipped) {
            leftAlone++;
          } else {
            restored++;
          }
        }
        final Map<String, PantryItem> shelf = <String, PantryItem>{for (final PantryItem it in await _pantry.all()) it.id: it};
        for (final PantryChange c in batch.pantry) {
          final PantryItem? now = shelf[c.before.id];
          final PantryItem? after = c.after;
          if (after == null && now == null) {
            await _pantry.upsert(<PantryItem>[c.before]);
            restored++;
          } else if (after != null && now != null && _same(now, after)) {
            await _pantry.upsert(<PantryItem>[c.before]);
            restored++;
          } else if (now != null && _same(now, c.before)) {
            // already as it was
          } else {
            leftAlone++;
          }
        }
        await _forget(batchId);
        return UndoResult(restored, leftAlone);
      });

  /// Field by field: what the batch changed goes back where it is still as the batch left it. Second = something wasn't.
  static (Map<String, JsonElement>, bool) _putBack(
    Map<String, JsonElement> now,
    Map<String, JsonElement> before,
    Map<String, JsonElement> after,
    Set<String> ignore,
  ) {
    final Map<String, JsonElement> out = Map<String, JsonElement>.of(now);
    bool missed = false;
    for (final String key in before.keys) {
      if (ignore.contains(key) || before[key] == after[key]) continue;
      if (now[key] == after[key]) {
        out[key] = before[key]!;
      } else if (now[key] != before[key]) {
        missed = true;
      }
    }
    return (out, missed);
  }
}
