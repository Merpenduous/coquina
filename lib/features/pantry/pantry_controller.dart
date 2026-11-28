// Port of ui/pantry/PantryViewModel.kt.
//
// 0.2.11: the list and "You can make ..." are worked out separately. The list never waits for canMake (a 1000-recipe
// box froze 0.2.10 here); canMake fills in when it is ready and starts over when the pantry or the box changes, and an
// answer that is out of date by then is dropped.
//
// Fable-pass fix (Todd: "fix all leftovers"): Kotlin had no rename / re-categorise and no duplicate check. Here
// [edit] renames and moves an item, and [duplicateOf] finds an item that is already the same thing (PantryTidy's rule:
// plurals, capitals, accents, punctuation and word order ignored, fresh / fridge / freezer kept apart), so the add and
// edit dialogs can warn before a second "Eggs" lands beside the first.
import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';

import '../../domain/kotlin_compat.dart';
import '../../domain/misc.dart';
import '../../domain/model/models.dart';
import '../../domain/pantry/pantry.dart';
import '../../domain/pantry/pantry_package.dart';
import '../../domain/tidy/pantry_tidy.dart';
import '../../services/cloud_services.dart';
import '../cooking/cooking_controller.dart' show pantryGroceryItem;

@immutable
class PantryUiState {
  const PantryUiState({
    this.loaded = false,
    this.isEmpty = true,
    this.starterDone = true,
    this.query = '',
    this.groups = const <(PantryCategory, List<PantryItem>)>[],
    this.canMake = const <Recipe>[],
    this.probablyLow = const <PantryItem>[],
    this.problem,
    this.all = const <PantryItem>[],
  });

  final bool loaded;
  final bool isEmpty;
  final bool starterDone;
  final String query;

  /// Items grouped by category in enum order, already filtered by [query].
  final List<(PantryCategory, List<PantryItem>)> groups;
  final List<Recipe> canMake;
  final List<PantryItem> probablyLow;

  /// Set when the pantry could not be read: say so (with "Try again") instead of crashing.
  final String? problem;

  /// The whole pantry, unfiltered (the duplicate check reads it).
  final List<PantryItem> all;

  bool get showWelcome => loaded && isEmpty && !starterDone;

  PantryUiState copyWith({List<Recipe>? canMake}) => PantryUiState(
        loaded: loaded,
        isEmpty: isEmpty,
        starterDone: starterDone,
        query: query,
        groups: groups,
        canMake: canMake ?? this.canMake,
        probablyLow: probablyLow,
        problem: problem,
        all: all,
      );
}

/// A snackbar line, optionally with an action ("Add to grocery list", "Undo").
@immutable
class PantryMessage {
  const PantryMessage(this.text, {this.actionLabel, this.action});

  final String text;
  final String? actionLabel;
  final VoidCallback? action;
}

/// One "You can make" run: [cancelled] turns true (and [whenCancelled] completes) once a newer pantry or box makes its
/// answer out of date (Kotlin mapLatest cancelling the old coroutine).
class CanMakeRun {
  final Completer<void> _cancel = Completer<void>();

  bool get cancelled => _cancel.isCompleted;
  Future<void> get whenCancelled => _cancel.future;

  void _stop() {
    if (!_cancel.isCompleted) _cancel.complete();
  }
}

/// Thrown inside [canMakeCancellable] when its run is out of date.
class CanMakeCancelled implements Exception {
  const CanMakeCancelled();
}

/// Kotlin `canMakeCancellable`: stops between recipes when the run is out of date. Runs as its own event (Dart has no
/// shared-memory threads; the list keeps working because it never waits for this).
Future<List<Recipe>> canMakeCancellable(List<Recipe> recipes, List<PantryItem> pantry, CanMakeRun run) =>
    Future<List<Recipe>>(() => PantryLogic.canMake(recipes, pantry, keepGoing: () {
          if (run.cancelled) throw const CanMakeCancelled();
        }));

typedef CanMakeOf = Future<List<Recipe>> Function(List<Recipe> recipes, List<PantryItem> pantry, CanMakeRun run);

class PantryController {
  PantryController(
    this._cloud, {
    Stream<List<PantryItem>> Function()? pantry,
    CanMakeOf? canMakeOf,
  })  : _pantrySource = pantry ?? (() => _cloud.data.pantry.observe()),
        _canMakeOf = canMakeOf ?? canMakeCancellable {
    _starterSub = _cloud.data.settings.starterDone.listen((bool done) {
      _starterDone = done;
      _emitList();
    });
    _recipesSub = _cloud.data.recipes.observeAll().listen((List<Recipe> r) {
      _recipes = r;
      _startCanMake();
    }, onError: (Object _) {});
    _follow();
  }

  final CloudServices _cloud;
  final Stream<List<PantryItem>> Function() _pantrySource;
  final CanMakeOf _canMakeOf;

  final ValueNotifier<PantryUiState> state = ValueNotifier<PantryUiState>(const PantryUiState());
  final StreamController<PantryMessage> _messages = StreamController<PantryMessage>();

  /// One-off snackbar lines (Kotlin: a buffered Channel; held until the screen listens).
  Stream<PantryMessage> get messages => _messages.stream;

  StreamSubscription<List<PantryItem>>? _pantrySub;
  StreamSubscription<bool>? _starterSub;
  StreamSubscription<List<Recipe>>? _recipesSub;

  List<PantryItem>? _pantry;
  bool? _starterDone;
  List<Recipe>? _recipes;
  String _query = '';
  String? _problem;
  List<Recipe> _canMake = const <Recipe>[];
  List<(String, PantryLevel)>? _canMakeKey;
  CanMakeRun? _run;
  bool _disposed = false;

  static const String cantRead = "Couldn't read your pantry just now.";
  static const String cantSave = "Couldn't save that. Please try again.";

  void _follow() {
    _pantrySub?.cancel();
    _problem = null;
    try {
      _pantrySub = _pantrySource().listen((List<PantryItem> items) {
        _problem = null;
        _pantry = items;
        _emitList();
        _startCanMake();
      }, onError: (Object _) {
        _problem = cantRead;
        _pantry = null;
        _emitList();
      });
    } on Object {
      _problem = cantRead;
      _emitList();
    }
  }

  void _emitList() {
    if (_disposed) return;
    if (_problem != null) {
      state.value = PantryUiState(loaded: true, problem: _problem, query: _query);
      return;
    }
    final List<PantryItem>? pantry = _pantry;
    final bool? starterDone = _starterDone;
    if (pantry == null || starterDone == null) return;
    final String needle = _query.kotlinTrim().kotlinLowercase();
    final List<PantryItem> visible = needle.isEmpty
        ? pantry
        : <PantryItem>[
            for (final PantryItem p in pantry)
              if (p.name.kotlinLowercase().contains(needle)) p,
          ];
    final Map<PantryCategory, List<PantryItem>> byCategory = groupBy(visible, (PantryItem it) => it.category);
    state.value = PantryUiState(
      loaded: true,
      isEmpty: pantry.isEmpty,
      starterDone: starterDone,
      query: _query,
      groups: <(PantryCategory, List<PantryItem>)>[
        for (final PantryCategory c in PantryCategory.values)
          if (byCategory[c] case final List<PantryItem> list)
            (c, sortedBy<PantryItem>(list, (PantryItem it) => it.name.kotlinLowercase())),
      ],
      canMake: _canMake,
      probablyLow: PantryLogic.probablyLow(pantry),
      all: pantry,
    );
  }

  /// Only names and levels decide it: a note, a use count or a sync stamp starts nothing. A new box always does.
  void _startCanMake() {
    final List<PantryItem>? pantry = _pantry;
    final List<Recipe>? recipes = _recipes;
    if (pantry == null || recipes == null || _disposed) return;
    final List<(String, PantryLevel)> key = <(String, PantryLevel)>[
      for (final PantryItem p in pantry) (p.name, p.level),
    ];
    final bool samePantry = _canMakeKey != null && const ListEquality<(String, PantryLevel)>().equals(_canMakeKey, key);
    if (samePantry && identical(recipes, _lastRecipes)) return;
    _canMakeKey = key;
    _lastRecipes = recipes;
    _run?._stop();
    if (pantry.isEmpty) {
      _run = null;
      _setCanMake(const <Recipe>[]);
      return;
    }
    final CanMakeRun run = CanMakeRun();
    _run = run;
    unawaited(() async {
      List<Recipe> made;
      try {
        made = await _canMakeOf(recipes, pantry, run);
      } on Object {
        made = const <Recipe>[]; // a nicety: the pantry works without it
      }
      if (run.cancelled || _disposed || !identical(_run, run)) return;
      _setCanMake(made);
    }());
  }

  List<Recipe>? _lastRecipes;

  void _setCanMake(List<Recipe> made) {
    if (const ListEquality<Recipe>().equals(made, _canMake)) return;
    _canMake = made;
    if (_disposed) return;
    final PantryUiState s = state.value;
    if (s.loaded && s.problem == null) state.value = s.copyWith(canMake: made);
  }

  /// "Try again" after [PantryUiState.problem].
  void retry() {
    _canMakeKey = null;
    _follow();
  }

  /// A failed save says so; it never takes the app down.
  void _act(Future<void> Function() block) {
    unawaited(() async {
      try {
        await block();
      } on Object {
        _send(const PantryMessage(cantSave));
      }
    }());
  }

  void _send(PantryMessage m) {
    if (!_disposed) _messages.add(m);
  }

  void setQuery(String text) {
    if (text == _query) return;
    _query = text;
    _emitList();
  }

  /// Tap empties one bar, to the top of the next bucket: 1.0 (3) -> 0.66 (2) -> 0.33 (1) -> 0 (out) -> back to 1.0;
  /// a partly used 0.5 (2 bars) goes to 0.33. Reaching OUT offers "Add to grocery list".
  void cycle(PantryItem item) {
    _act(() async {
      final PantryLevel? next = await _cloud.data.pantry.tap(item);
      if (next == PantryLevel.out) {
        _send(PantryMessage('${item.name} is out.', actionLabel: 'Add to grocery list', action: () => addToList(item)));
      }
    });
  }

  void setLevel(PantryItem item, PantryLevel level) => _act(() => _cloud.data.pantry.setLevel(item, level));

  /// Puts one pantry item on the grocery list (manual, so the "you have this at home" skip never hides it).
  void addToList(PantryItem item) {
    _act(() async {
      await _cloud.data.grocery.addItems(<GroceryItem>[pantryGroceryItem(item)]);
      _send(PantryMessage('Added ${item.name} to your list.'));
    });
  }

  void remove(PantryItem item) {
    _act(() async {
      await _cloud.data.pantry.delete(item.id);
      _send(PantryMessage('Removed ${item.name}.', actionLabel: 'Undo', action: () => _restore(item)));
    });
  }

  void _restore(PantryItem item) => _act(() => _cloud.data.pantry.upsert(<PantryItem>[item]));

  /// [pack] (Todd's barcode pantry / inventory idea): the package size typed in, kept first in the note.
  void add(String name, PantryCategory category, PantryLevel level, {PantryPackage? pack}) {
    final String clean = name.kotlinTrim();
    if (clean.isEmpty) return;
    _act(() => _cloud.data.pantry
        .upsert(<PantryItem>[PantryItem(Ids.newId(), clean, category: category, level: level, note: pack?.label)]));
  }

  /// Fable-pass fix: rename and / or move [item] to another category. Level, note and use count stay as they are.
  /// [pack]: the package size as it is now in the dialog (null = none); the rest of the note stays.
  void edit(PantryItem item, String name, PantryCategory category, {PantryPackage? pack}) {
    final String clean = name.kotlinTrim();
    final bool packSame = pack == PantryPackage.inNote(item.note);
    if (clean.isEmpty || (clean == item.name && category == item.category && packSame)) return;
    _act(() async {
      final PantryItem current =
          (await _cloud.data.pantry.all()).firstWhereOrNull((PantryItem it) => it.id == item.id) ?? item;
      final String? note = packSame
          ? current.note
          : pack == null
              ? PantryPackage.noteWithout(current.note)
              : pack.noteWith(current.note);
      await _cloud.data.pantry.upsert(<PantryItem>[current.copyWith(name: clean, category: category, note: note)]);
    });
  }

  /// Fable-pass fix: an item already in the pantry that is the same thing as [name] in [category] (PantryTidy's
  /// matching), or null. [exceptId] = the item being edited.
  PantryItem? duplicateOf(String name, PantryCategory category, {String? exceptId}) =>
      pantryDuplicateOf(state.value.all, name, category, exceptId: exceptId);

  void addLowToList(List<PantryItem> items) {
    if (items.isEmpty) return;
    _act(() async {
      await _cloud.data.grocery.addItems(<GroceryItem>[for (final PantryItem it in items) pantryGroceryItem(it)]);
      _send(PantryMessage('Added ${items.length} to your list.'));
    });
  }

  /// "Add things myself": the welcome card goes away for good.
  void skipStarter() => _act(() => _cloud.data.settings.setStarterDone(true));

  void dispose() {
    _disposed = true;
    _run?._stop();
    unawaited(_pantrySub?.cancel());
    unawaited(_starterSub?.cancel());
    unawaited(_recipesSub?.cancel());
    unawaited(_messages.close());
    state.dispose();
  }
}

/// Fable-pass fix: the item in [pantry] that PantryTidy would merge with a new [name] in [category], or null.
PantryItem? pantryDuplicateOf(List<PantryItem> pantry, String name, PantryCategory category, {String? exceptId}) {
  final String clean = name.kotlinTrim();
  if (clean.isEmpty) return null;
  const String probeId = '\u0000probe';
  final List<PantryItem> others = <PantryItem>[
    for (final PantryItem p in pantry)
      if (p.id != exceptId) p,
  ];
  for (final PantryMerge m in PantryTidy.merges(<PantryItem>[...others, PantryItem(probeId, clean, category: category)])) {
    if (m.items.any((PantryItem it) => it.id == probeId)) {
      return m.items.firstWhereOrNull((PantryItem it) => it.id != probeId);
    }
  }
  return null;
}
