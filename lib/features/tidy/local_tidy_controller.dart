// The view-model half of ui/tidy/LocalTidyScreens.kt: Find duplicates and Tidy pantry (on the phone, free).
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/model/models.dart';
import '../../domain/tidy/duplicates.dart';
import '../../domain/tidy/pantry_tidy.dart';
import '../../services/cloud_services.dart';
import '../../services/tidy/tidy_repository.dart';
import '../common/off_main.dart';

/// The last thing done on a screen, with its Undo.
@immutable
final class LastAction {
  const LastAction(this.text, this.result, {this.undone, this.moreBatchIds = const <String>[]});

  final String text;
  final ApplyResult result;
  final UndoResult? undone;

  /// "Merge all" (a Flutter addition, Todd 2026-11-25) writes one batch per group: [result] holds the first, these the
  /// rest, so one Undo puts every group back.
  final List<String> moreBatchIds;

  LastAction withUndone(UndoResult? undone) => LastAction(text, result, undone: undone, moreBatchIds: moreBatchIds);
}

@immutable
final class DuplicatesState {
  const DuplicatesState({
    this.loaded = false,
    this.groups = const <DuplicateGroup>[],
    this.keep = const <String, String>{},
    this.putAside = const <String>{},
    this.busy = false,
    this.last,
  });

  final bool loaded;
  final List<DuplicateGroup> groups;

  /// Group key -> the copy that stays. Missing = the best copy (first).
  final Map<String, String> keep;

  /// Groups the person left as they are, for now ("Keep them all for now").
  final Set<String> putAside;
  final bool busy;
  final LastAction? last;

  static const Object _keep = Object();

  DuplicatesState copyWith({
    bool? loaded,
    List<DuplicateGroup>? groups,
    Map<String, String>? keep,
    Set<String>? putAside,
    bool? busy,
    Object? last = _keep,
  }) =>
      DuplicatesState(
        loaded: loaded ?? this.loaded,
        groups: groups ?? this.groups,
        keep: keep ?? this.keep,
        putAside: putAside ?? this.putAside,
        busy: busy ?? this.busy,
        last: identical(last, _keep) ? this.last : last as LastAction?,
      );
}

List<DuplicateGroup> _findDuplicates((List<Recipe>, Set<String>) a) =>
    DuplicateFinder.groups(a.$1, notDuplicates: a.$2);

class DuplicatesController {
  DuplicatesController(this._cloud) {
    unawaited(_reload());
  }

  final CloudServices _cloud;
  final ValueNotifier<DuplicatesState> state = ValueNotifier<DuplicatesState>(const DuplicatesState());
  bool _disposed = false;

  void _update(DuplicatesState Function(DuplicatesState) f) {
    if (!_disposed) state.value = f(state.value);
  }

  Future<void> _reload() async {
    // 1.0.12: every pair of recipes is compared, so it runs off the main thread.
    final List<DuplicateGroup> groups =
        await offMain(_findDuplicates, (await _cloud.data.recipes.all(), await _cloud.tidy.notDuplicates()));
    _update((DuplicatesState s) => s.copyWith(
          loaded: true,
          groups: <DuplicateGroup>[for (final DuplicateGroup g in groups) if (!s.putAside.contains(g.key)) g],
        ));
  }

  void keep(DuplicateGroup group, String id) =>
      _update((DuplicatesState s) => s.copyWith(keep: <String, String>{...s.keep, group.key: id}));

  void _act(Future<LastAction?> Function() block) {
    if (state.value.busy) return;
    _update((DuplicatesState s) => s.copyWith(busy: true));
    unawaited(() async {
      try {
        final LastAction? last = await block();
        _update((DuplicatesState s) => s.copyWith(last: last ?? s.last));
        await _reload();
      } finally {
        _update((DuplicatesState s) => s.copyWith(busy: false));
      }
    }());
  }

  void merge(DuplicateGroup group) => _act(() async {
        final String? keepId = state.value.keep[group.key];
        final Recipe keep = group.recipes.where((Recipe r) => r.id == keepId).firstOrNull ?? group.recipes.first;
        final ApplyResult r =
            await _cloud.tidy.mergeDuplicates(keep, <Recipe>[for (final Recipe x in group.recipes) if (x != keep) x]);
        return LastAction(r.changed > 0 ? 'Merged into ${keep.title}.' : 'Nothing was merged.', r);
      });

  /// "Merge all" (Todd, 2026-11-25; not in the Kotlin app): every group on screen merged into its chosen copy (the
  /// best copy unless the person picked another), one Undo for all of them.
  void mergeAll() => _act(() async {
        final List<DuplicateGroup> groups = state.value.groups;
        if (groups.isEmpty) return null;
        int changed = 0, merged = 0;
        final List<String> stale = <String>[];
        final List<String> batches = <String>[];
        for (final DuplicateGroup group in groups) {
          final String? keepId = state.value.keep[group.key];
          final Recipe keep = group.recipes.where((Recipe r) => r.id == keepId).firstOrNull ?? group.recipes.first;
          final ApplyResult r =
              await _cloud.tidy.mergeDuplicates(keep, <Recipe>[for (final Recipe x in group.recipes) if (x != keep) x]);
          changed += r.changed;
          stale.addAll(r.stale);
          if (r.changed > 0) merged++;
          if (r.batchId != null) batches.add(r.batchId!);
        }
        final String text = merged == 0
            ? 'Nothing was merged.'
            : merged == 1
                ? 'Merged 1 group of duplicates.'
                : 'Merged $merged groups of duplicates.';
        return LastAction(text, ApplyResult(changed, stale, batches.firstOrNull),
            moreBatchIds: batches.length > 1 ? batches.sublist(1) : const <String>[]);
      });

  void notDuplicates(DuplicateGroup group) => _act(() async {
        await _cloud.tidy.markNotDuplicates(group.recipes);
        return null;
      });

  void putAside(DuplicateGroup group) => _update((DuplicatesState s) => s.copyWith(
        putAside: <String>{...s.putAside, group.key},
        groups: <DuplicateGroup>[for (final DuplicateGroup g in s.groups) if (g != group) g],
      ));

  void undo() => _act(() async {
        final LastAction? last = state.value.last;
        final String? id = last?.result.batchId;
        if (last == null || id == null) return null;
        // Newest batch first, so a later merge is undone before an earlier one.
        int restored = 0, leftAlone = 0;
        for (final String b in <String>[id, ...last.moreBatchIds].reversed) {
          final UndoResult u = await _cloud.tidy.undo(b);
          restored += u.restored;
          leftAlone += u.leftAlone;
        }
        return last.withUndone(UndoResult(restored, leftAlone));
      });

  void dispose() {
    _disposed = true;
    state.dispose();
  }
}

@immutable
final class PantryTidyState {
  const PantryTidyState({
    this.loaded = false,
    this.merges = const <PantryMerge>[],
    this.unticked = const <String>{},
    this.busy = false,
    this.last,
  });

  final bool loaded;
  final List<PantryMerge> merges;
  final Set<String> unticked;
  final bool busy;
  final LastAction? last;

  static const Object _keep = Object();

  PantryTidyState copyWith({
    bool? loaded,
    List<PantryMerge>? merges,
    Set<String>? unticked,
    bool? busy,
    Object? last = _keep,
  }) =>
      PantryTidyState(
        loaded: loaded ?? this.loaded,
        merges: merges ?? this.merges,
        unticked: unticked ?? this.unticked,
        busy: busy ?? this.busy,
        last: identical(last, _keep) ? this.last : last as LastAction?,
      );
}

class PantryTidyController {
  PantryTidyController(this._cloud) {
    unawaited(_reload());
  }

  final CloudServices _cloud;
  final ValueNotifier<PantryTidyState> state = ValueNotifier<PantryTidyState>(const PantryTidyState());
  bool _disposed = false;

  void _update(PantryTidyState Function(PantryTidyState) f) {
    if (!_disposed) state.value = f(state.value);
  }

  Future<void> _reload() async {
    final List<PantryMerge> merges = PantryTidy.merges(await _cloud.data.pantry.all());
    _update((PantryTidyState s) => s.copyWith(loaded: true, merges: merges));
  }

  void toggle(PantryMerge m) => _update((PantryTidyState s) => s.copyWith(
        unticked: s.unticked.contains(m.key) ? (Set<String>.of(s.unticked)..remove(m.key)) : <String>{...s.unticked, m.key},
      ));

  void _act(Future<LastAction?> Function() block) {
    if (state.value.busy) return;
    _update((PantryTidyState s) => s.copyWith(busy: true));
    unawaited(() async {
      try {
        final LastAction? last = await block();
        _update((PantryTidyState s) => s.copyWith(last: last ?? s.last));
        await _reload();
      } finally {
        _update((PantryTidyState s) => s.copyWith(busy: false));
      }
    }());
  }

  void merge() => _act(() async {
        final PantryTidyState s = state.value;
        final ApplyResult r =
            await _cloud.tidy.mergePantry(<PantryMerge>[for (final PantryMerge m in s.merges) if (!s.unticked.contains(m.key)) m]);
        return LastAction(r.changed == 1 ? 'Merged 1 item.' : 'Merged ${r.changed} items.', r);
      });

  void undo() => _act(() async {
        final LastAction? last = state.value.last;
        final String? id = last?.result.batchId;
        if (last == null || id == null) return null;
        return last.withUndone(await _cloud.tidy.undo(id));
      });

  void dispose() {
    _disposed = true;
    state.dispose();
  }
}
