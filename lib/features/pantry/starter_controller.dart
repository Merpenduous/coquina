// Port of ui/pantry/StarterViewModel.kt: the three-step spice rack / staples / fridge starter.
import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';

import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../../domain/pantry/pantry.dart';
import '../../services/cloud_services.dart';

/// A titled group of pills on one step. [more] and [variants] sit behind a "More options" button (collapsed by
/// default); [key] is stable so the expanded state can be kept per section.
@immutable
class StarterSection {
  const StarterSection(
    this.category,
    this.title,
    this.names, {
    String? key,
    this.more = const <String>[],
    this.variants = const <StarterVariant>[],
    this.extras = const <String>[],
  }) : key = key ?? title ?? 'plain';

  final PantryCategory? category;
  final String? title;
  final List<String> names;
  final String key;
  final List<String> more;
  final List<StarterVariant> variants;

  /// Names only shown when expanded (variant kinds already among [names] left out).
  final List<String> extras;

  bool get hasMore => more.isNotEmpty || variants.isNotEmpty;
  List<String> get allNames => <String>{...names, ...extras}.toList();
}

@immutable
class StarterUiState {
  const StarterUiState({
    this.step = 1,
    required this.steps,
    required this.selected,
    this.saving = false,
    this.expanded = const <String>{},
    required this.initial,
  });

  static const int lastStep = 3;

  final int step;
  final Map<int, List<StarterSection>> steps;
  final Set<String> selected;
  final bool saving;

  /// Sections the user opened with "More options".
  final Set<String> expanded;

  /// What was ticked when the screen opened (defaults + already owned), to tell whether anything changed.
  final Set<String> initial;

  List<StarterSection> get sections => steps[step] ?? const <StarterSection>[];

  String get title => switch (step) { 1 => 'Stock your spice rack', 2 => 'Pantry staples', _ => 'Fridge and fresh' };

  /// Picked among the pills on the current step, extras included.
  int get pickedHere => <String>{for (final StarterSection s in sections) ...s.allNames}.where(selected.contains).length;

  String get buttonText => switch (step) {
        1 => 'Next: pantry staples · $pickedHere picked',
        2 => 'Next: fridge · $pickedHere picked',
        _ => 'Add ${selected.length} to my pantry',
      };

  /// Ticked extras in a section: they keep it open (they would otherwise be hidden while ticked).
  int extrasPicked(StarterSection section) => section.extras.where(selected.contains).length;

  bool isExpanded(StarterSection section) => expanded.contains(section.key) || extrasPicked(section) > 0;

  /// The user ticked or unticked something since the screen opened.
  bool get changed => !const SetEquality<String>().equals(selected, initial);

  StarterUiState copyWith({int? step, Set<String>? selected, bool? saving, Set<String>? expanded, Set<String>? initial}) =>
      StarterUiState(
        step: step ?? this.step,
        steps: steps,
        selected: selected ?? this.selected,
        saving: saving ?? this.saving,
        expanded: expanded ?? this.expanded,
        initial: initial ?? this.initial,
      );
}

class StarterController {
  StarterController(this._cloud, {int Function()? now}) : _now = now ?? _cloud.data.clock {
    final Map<int, List<StarterSection>> steps = <int, List<StarterSection>>{
      1: <StarterSection>[
        for (final RackSection it in SpiceStarter.rackSections)
          StarterSection(it.category, it.title, it.common,
              key: it.key, more: it.more, variants: it.variants, extras: it.extras),
      ],
      2: <StarterSection>[StarterSection(null, null, SpiceStarter.staples, key: 'staples')],
      3: <StarterSection>[StarterSection(null, null, SpiceStarter.fridge, key: 'fridge')],
    };
    final Set<String> all = <String>{
      for (final List<StarterSection> l in steps.values)
        for (final StarterSection s in l) ...s.allNames,
    };
    final Set<String> defaults = SpiceStarter.preselected.intersection(all);
    state = ValueNotifier<StarterUiState>(StarterUiState(steps: steps, selected: defaults, initial: defaults));
    // Items already in the pantry show ticked (and keep their "More options" list open).
    unawaited(() async {
      List<PantryItem> owned;
      try {
        owned = await _cloud.data.pantry.all();
      } on Object {
        owned = const <PantryItem>[];
      }
      final Set<String> names = <String>{for (final PantryItem p in owned) p.name.kotlinTrim().kotlinLowercase()};
      if (names.isEmpty || _disposed) return;
      final Set<String> ownedNames = <String>{
        for (final String n in all)
          if (names.contains(n.kotlinTrim().kotlinLowercase())) n,
      };
      final StarterUiState s = state.value;
      state.value = s.copyWith(selected: <String>{...s.selected, ...ownedNames}, initial: <String>{...s.initial, ...ownedNames});
    }());
  }

  final CloudServices _cloud;
  final int Function() _now;
  late final ValueNotifier<StarterUiState> state;
  bool _disposed = false;

  void toggle(String name) {
    final StarterUiState s = state.value;
    state.value = s.copyWith(
        selected: s.selected.contains(name) ? (Set<String>.of(s.selected)..remove(name)) : <String>{...s.selected, name});
  }

  /// "More options" / "Fewer options". A section with ticked extras stays open.
  void toggleMore(String key) {
    final StarterUiState s = state.value;
    state.value =
        s.copyWith(expanded: s.expanded.contains(key) ? (Set<String>.of(s.expanded)..remove(key)) : <String>{...s.expanded, key});
  }

  /// Returns false when already on step 1 (the screen then lets the back gesture through).
  bool back() {
    final StarterUiState s = state.value;
    if (s.step <= 1) return false;
    state.value = s.copyWith(step: s.step - 1);
    return true;
  }

  /// Next step, or on the last step saves the picks and calls [onDone].
  void next(VoidCallback onDone) {
    final StarterUiState s = state.value;
    if (s.step < StarterUiState.lastStep) {
      state.value = s.copyWith(step: s.step + 1);
      return;
    }
    if (s.saving) return;
    state.value = s.copyWith(saving: true);
    unawaited(() async {
      final Set<String> have = <String>{
        for (final PantryItem p in await _cloud.data.pantry.all()) p.name.kotlinTrim().kotlinLowercase(),
      };
      final List<String> fresh = <String>[
        for (final String n in s.selected)
          if (!have.contains(n.kotlinTrim().kotlinLowercase())) n,
      ];
      if (fresh.isNotEmpty) await _cloud.data.pantry.upsert(SpiceStarter.toPantryItems(fresh, _now()));
      await _cloud.data.settings.setStarterDone(true);
      onDone();
    }());
  }

  /// Close: nothing is added. The "Stock your spice rack" card is NOT dismissed for good (that is what "Add things
  /// myself" is for), so the starter can be opened again; the Pantry top bar also offers it.
  void close(VoidCallback onDone) {
    if (state.value.saving) return;
    state.value = state.value.copyWith(saving: true);
    onDone();
  }

  void dispose() {
    _disposed = true;
    state.dispose();
  }
}
