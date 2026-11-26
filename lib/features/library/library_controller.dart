// Port of ui/library/LibraryViewModel.kt.
import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';

import '../../domain/groups/groups.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../../domain/search/library_sort.dart';
import '../../domain/search/recipe_search.dart';
import '../../services/cloud_services.dart';
import '../../services/groups/groups_repository.dart';
import '../common/minutes.dart';

export '../common/minutes.dart' show formatMinutes;

/// What the grid shows when it has nothing to show.
enum LibraryEmpty { none, emptyBox, groupBox, noMatches }

@immutable
class LibraryUiState {
  const LibraryUiState({
    this.boxes = const <Box>[],
    this.selectedBox = 0,
    this.search = const RecipeSearchResult(),
    this.empty = LibraryEmpty.none,
    this.groupRecipes = const <String, GroupRecipe>{},
    this.myUid,
    this.sort = LibrarySort.recent,
  });

  final List<Box> boxes;
  final int selectedBox;

  /// Search, ticks, chips and what they leave. [RecipeSearchResult.all] is null until the box's first read.
  final RecipeSearchResult search;
  final LibraryEmpty empty;

  /// M2-groups: for a group box, each recipe's shared copy (votes, who shared it), by recipe id.
  final Map<String, GroupRecipe> groupRecipes;
  final String? myUid;

  /// Todd's change (1.0.2): the box's sort choice ([visible] is already in this order).
  final LibrarySort sort;

  Box? get currentBox => selectedBox >= 0 && selectedBox < boxes.length ? boxes[selectedBox] : null;
  String get query => search.query.text;
  List<Recipe>? get boxRecipes => search.all;
  List<Recipe> get visible => search.visible;

  /// A different key = a different list: the grid goes back to its top.
  String get listKey => '$selectedBox|${search.query.listKey}|${sort.wire}';
}

/// Kotlin's `work` dispatcher (Dispatchers.Default): search and filters read the whole box, so they are run through
/// this, never inline in a tap or a keystroke. Dart has no shared-memory threads, so the default runs the job as its
/// own event on the main isolate (see HANDOVER "Phase 5a" deviations); tests pass one that holds jobs back.
typedef LibraryWork = Future<T> Function<T>(T Function() job);

Future<T> runAsOwnEvent<T>(T Function() job) => Future<T>(job);

class _BoxContent {
  const _BoxContent(this.recipes, this.groupRecipes);

  static const _BoxContent unread = _BoxContent(null, <String, GroupRecipe>{});

  final List<Recipe>? recipes;
  final Map<String, GroupRecipe> groupRecipes;
}

/// The recipe box's state holder (Kotlin LibraryViewModel). Owned by the Library screen; [dispose] when it goes.
class LibraryController {
  LibraryController(this._cloud, RecipeSearchIndex index, {LibraryWork? work})
      : _index = index,
        _finder = RecipeFinder(index),
        _work = work ?? runAsOwnEvent {
    _boxes = _cloud.boxes.boxes.value;
    _boxesSub = _cloud.boxes.boxes.stream.listen((List<Box> b) {
      _boxes = b;
      _followBox();
      _schedule();
    });
    _followBox();
    _sortSub = _cloud.data.settings.librarySort.listen((LibrarySort s) {
      if (_disposed || s == _sort) return;
      _sort = s;
      _schedule();
    });
    // Todd's change (1.0.19): the Filters panel picks come back as they were left (read once; a pick made before
    // they arrive wins).
    unawaited(_cloud.data.settings.libraryFilters.first.then((Set<RecipeFilter> saved) {
      if (_disposed || _filtersTouched || saved.isEmpty) return;
      _update(_query.copyWith(filters: saved), save: false);
    }, onError: (Object _) {}));
    _schedule();
  }

  final CloudServices _cloud;
  final RecipeSearchIndex _index;
  final RecipeFinder _finder;
  final LibraryWork _work;

  final ValueNotifier<LibraryUiState> state = ValueNotifier<LibraryUiState>(const LibraryUiState());

  List<Box> _boxes = const <Box>[];
  int _selectedBox = 0;
  RecipeSearchQuery _query = const RecipeSearchQuery();
  _BoxContent _content = _BoxContent.unread;

  /// What the shown box held last: coming back to it starts from it, so the grid keeps its place.
  (String?, _BoxContent)? _lastContent;
  bool _following = false;
  String? _followedGroup;
  StreamSubscription<List<Box>>? _boxesSub;
  StreamSubscription<_BoxContent>? _contentSub;
  StreamSubscription<LibrarySort>? _sortSub;
  LibrarySort _sort = LibrarySort.recent;
  bool _running = false;
  bool _dirty = false;
  bool _disposed = false;
  bool _filtersTouched = false;

  /// M2-groups: a group box reads the group's shared copies (GroupsRepository); My box reads the database.
  void _followBox() {
    final Box? box = _selectedBox >= 0 && _selectedBox < _boxes.length ? _boxes[_selectedBox] : null;
    final String? groupId = (box != null && box.isGroup) ? box.id : null;
    if (_following && groupId == _followedGroup) return;
    _following = true;
    _followedGroup = groupId;
    _contentSub?.cancel();
    final (String?, _BoxContent)? last = _lastContent;
    _content = (last != null && last.$1 == groupId) ? last.$2 : _BoxContent.unread;
    final Stream<_BoxContent> source = groupId == null
        ? _cloud.data.recipes.observeBox(myBox).map((List<Recipe> r) => _BoxContent(r, const <String, GroupRecipe>{}))
        : _cloud.groups.recipes(groupId).map(
              (List<GroupRecipe> list) => _BoxContent(
                <Recipe>[for (final GroupRecipe g in list) g.recipe],
                <String, GroupRecipe>{for (final GroupRecipe g in list) g.id: g},
              ),
            );
    _contentSub = source.listen((_BoxContent c) {
      if (_disposed) return;
      _content = c;
      _lastContent = (groupId, c);
      // The search text is worked out ahead, so the first letter typed doesn't wait for it.
      final List<Recipe> recipes = c.recipes ?? const <Recipe>[];
      unawaited(_work<void>(() => _index.warm(recipes)));
      _schedule();
    });
  }

  /// Kotlin's `combine(...).conflate().flowOn(work)`: one computation at a time, and only the latest inputs count.
  void _schedule() {
    if (_disposed) return;
    if (_running) {
      _dirty = true;
      return;
    }
    _running = true;
    final List<Box> boxes = _boxes;
    final int boxIndex = _selectedBox;
    final RecipeSearchQuery q = _query;
    final _BoxContent content = _content;
    final String? myUid = _cloud.groups.uid;
    final LibrarySort sort = _sort;
    _work<LibraryUiState>(() => _compute(boxes, boxIndex, q, content, myUid, sort)).then(
      (LibraryUiState s) {
        if (_disposed) return;
        state.value = s;
        _done();
      },
      onError: (Object _) => _done(),
    );
  }

  void _done() {
    _running = false;
    if (_dirty) {
      _dirty = false;
      _schedule();
    }
  }

  LibraryUiState _compute(
    List<Box> boxes,
    int boxIndex,
    RecipeSearchQuery q,
    _BoxContent content,
    String? myUid,
    LibrarySort sort,
  ) {
    final int index = boxIndex >= 0 && boxIndex < boxes.length ? boxIndex : 0;
    final RecipeSearchResult found = _finder.find(content.recipes, q);
    // Todd's change (1.0.2): a group box sorts by the group's average, your own box by your rating.
    final Map<String, GroupRecipe> shared = content.groupRecipes;
    final RecipeSearchResult search = sort == LibrarySort.recent
        ? found
        : found.copyWith(
            visible: sortRecipes(found.visible, sort,
                starsOf: shared.isEmpty ? null : (Recipe r) => shared[r.id]?.average ?? r.rating?.toDouble()),
          );
    final List<Recipe> all = content.recipes ?? const <Recipe>[];
    final bool isGroup = index < boxes.length && boxes[index].isGroup;
    return LibraryUiState(
      boxes: boxes,
      selectedBox: index,
      search: search,
      empty: content.recipes == null
          ? LibraryEmpty.none
          : isGroup && all.isEmpty
              ? LibraryEmpty.groupBox
              : all.isEmpty
                  ? LibraryEmpty.emptyBox
                  : search.visible.isEmpty
                      ? LibraryEmpty.noMatches
                      : LibraryEmpty.none,
      groupRecipes: content.groupRecipes,
      myUid: myUid,
      sort: sort,
    );
  }

  void selectBox(int index) {
    if (index == _selectedBox) return;
    _selectedBox = index;
    _query = _query.copyWith(
      filters: Set<RecipeFilter>.unmodifiable(_query.filters.where((RecipeFilter f) => f is! RecipeFilterTag)),
    );
    _followBox();
    _schedule();
  }

  /// M2-groups: tap a star on a group recipe card.
  void vote(String groupId, String recipeId, int stars) {
    unawaited(_cloud.groups.vote(groupId, recipeId, stars).then((_) {}, onError: (Object _) {}));
  }

  /// Todd's change (1.0.2): remembered in settings, so the box opens the same way next time.
  void setSort(LibrarySort sort) {
    if (sort == _sort) return;
    _sort = sort;
    _schedule();
    unawaited(_cloud.data.settings.setLibrarySort(sort).then((_) {}, onError: (Object _) {}));
  }

  /// Todd's change (1.0.3): the star you gave, tapped again, takes your vote back. Online only: the answer says
  /// whether it worked (the screen shows a failure).
  Future<GroupResult> clearVote(String groupId, String recipeId) async {
    try {
      return await _cloud.groups.clearVote(groupId, recipeId);
    } on Object {
      return const GroupResultFailed(GroupsRepository.clearVoteFailed);
    }
  }

  void setQuery(String text) => _update(_query.copyWith(text: text));
  void toggle(RecipeFilter filter) => _update(_query.toggle(filter));
  void toggleField(SearchField field) => _update(_query.toggleField(field));

  /// Clears what was typed and the chips; the ticks stay as they are.
  void clearSearch() => _update(RecipeSearchQuery(fields: _query.fields));

  /// Todd's change (1.0.19): the Filters panel's "Clear all": every filter off, the typed search stays.
  void clearFilters() => _update(_query.copyWith(filters: const <RecipeFilter>{}));

  void _update(RecipeSearchQuery q, {bool save = true}) {
    if (q == _query) return;
    final bool filtersChanged = !const SetEquality<RecipeFilter>().equals(q.filters, _query.filters);
    _query = q;
    _schedule();
    if (save && filtersChanged) {
      _filtersTouched = true;
      unawaited(_cloud.data.settings.setLibraryFilters(q.filters).then((_) {}, onError: (Object _) {}));
    }
  }

  void dispose() {
    _disposed = true;
    _boxesSub?.cancel();
    _contentSub?.cancel();
    _sortSub?.cancel();
    state.dispose();
  }
}

/// "55 min · Serves 4", "30 min · Makes 12".
String metaLine(Recipe recipe) {
  final int? minutes = recipe.effectiveTotalMinutes;
  final String? yieldText = recipe.yieldText;
  final String? amount = (yieldText != null && yieldText.kotlinIsNotBlank)
      ? yieldText
      : (recipe.servings == null ? null : 'Serves ${recipe.servings}');
  return <String>[
    if (minutes != null && minutes > 0) formatMinutes(minutes),
    ?amount,
  ].join(' · ');
}
