// Port of ui/grocery/ShopModeViewModel.kt: walks the unchecked grocery items one at a time, in aisle order. "Got it"
// checks the item off; "Skip" passes over it for this session. Pantry-covered items are left out, like the list does.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/cloud_contracts.dart';
import '../../domain/grocery/grocery.dart';
import '../../domain/grocery/meijer_search.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../../services/cloud_services.dart';
import 'grocery_controller.dart' show KrogerSearch;

@immutable
class ShopModeUiState {
  const ShopModeUiState({
    this.loaded = false,
    this.current,
    this.currentName = '',
    this.currentAmount,
    this.currentFrom,
    this.remaining = 0,
    this.skipped = 0,
    this.gotIt = 0,
  });

  final bool loaded;

  /// The item on screen, or null when there is nothing left to show.
  final GroceryItem? current;
  final String currentName;
  final String? currentAmount;
  final String? currentFrom;

  /// Unchecked items still to buy (including skipped ones).
  final int remaining;

  /// Items passed over with Skip this session and still unchecked.
  final int skipped;
  final int gotIt;

  /// Every unchecked item has been skipped: offer to go round again.
  bool get onlySkippedLeft => current == null && skipped > 0;
  bool get allDone => loaded && remaining == 0;
}

class ShopModeController {
  ShopModeController(this._cloud) {
    _subs.add(_cloud.data.grocery.observe().listen((List<GroceryItem> v) {
      _items = v;
      _emit();
    }));
    _subs.add(_cloud.data.pantry.observe().listen((List<PantryItem> v) {
      _pantry = v;
      _emit();
    }));
    _subs.add(_cloud.data.settings.unitSystem.listen((UnitSystem v) {
      _system = v;
      _emit();
    }));
    _subs.add(_cloud.data.settings.storePreference.listen((GroceryStorePreference v) => store.value = v));
  }

  final CloudServices _cloud;
  final List<StreamSubscription<Object?>> _subs = <StreamSubscription<Object?>>[];
  final ValueNotifier<ShopModeUiState> state = ValueNotifier<ShopModeUiState>(const ShopModeUiState());

  /// Where "Open in ..." searches: Kroger when that is the picked store, otherwise Meijer (Instacart is Meijer's).
  final ValueNotifier<GroceryStorePreference> store = ValueNotifier<GroceryStorePreference>(GroceryStorePreference.kroger);

  List<GroceryItem>? _items;
  List<PantryItem>? _pantry;
  UnitSystem? _system;
  final List<String> _skippedIds = <String>[];

  /// Checked off here; hidden at once so a quick double tap can't act on the same item before the database answers.
  final List<String> _doneIds = <String>[];
  bool _disposed = false;

  void _emit() {
    final List<GroceryItem>? items = _items;
    final List<PantryItem>? pantry = _pantry;
    final UnitSystem? system = _system;
    if (_disposed || items == null || pantry == null || system == null) return;
    final List<GroceryItem> list = GroceryMerger.skipPantry(items, pantry).$1;
    final List<GroceryItem> open = <GroceryItem>[
      for (final GroceryItem it in list)
        if (!it.checked && !_doneIds.contains(it.id)) it,
    ];
    final List<GroceryItem> ordered = <GroceryItem>[
      for (final AisleCategory aisle in AisleCategory.values)
        for (final GroceryItem it in open)
          if (it.category == aisle) it,
    ];
    GroceryItem? current;
    for (final GroceryItem it in ordered) {
      if (!_skippedIds.contains(it.id)) {
        current = it;
        break;
      }
    }
    String? amount;
    if (current != null) {
      final String a = GroceryMerger.display(current, system).removePrefix(current.name).removePrefix(', ');
      if (a.kotlinIsNotBlank && a != current.name) amount = a;
    }
    state.value = ShopModeUiState(
      loaded: true,
      current: current,
      currentName: current?.name ?? '',
      currentAmount: amount,
      currentFrom: (current?.fromRecipes.isNotEmpty ?? false) ? current!.fromRecipes.join(', ') : null,
      remaining: ordered.length,
      skipped: ordered.where((GroceryItem it) => _skippedIds.contains(it.id)).length,
      gotIt: _doneIds.length,
    );
  }

  void gotIt() {
    final GroceryItem? item = state.value.current;
    if (item == null) return;
    _doneIds.add(item.id);
    _emit();
    unawaited(_cloud.data.grocery.setChecked(item.id, true).then((_) {}, onError: (Object _) {}));
  }

  void skip() {
    final GroceryItem? item = state.value.current;
    if (item == null) return;
    _skippedIds.add(item.id);
    _emit();
  }

  /// Go round the skipped items again.
  void startOver() {
    _skippedIds.clear();
    _emit();
  }

  bool get isKroger => store.value == GroceryStorePreference.kroger;

  String? currentUrl() {
    final GroceryItem? c = state.value.current;
    if (c == null) return null;
    return isKroger ? KrogerSearch.urlForItem(c) : MeijerSearch.urlForItem(c);
  }

  void dispose() {
    _disposed = true;
    for (final StreamSubscription<Object?> s in _subs) {
      unawaited(s.cancel());
    }
    state.dispose();
    store.dispose();
  }
}
