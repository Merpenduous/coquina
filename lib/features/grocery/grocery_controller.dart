// Port of ui/grocery/GroceryViewModel.kt and KrogerSearch.kt's url half.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/cloud_contracts.dart';
import '../../domain/grocery/grocery.dart';
import '../../domain/grocery/meijer_search.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/misc.dart';
import '../../domain/model/models.dart';
import '../../services/cloud_services.dart';

/// Kroger is deferred (no developer account yet, so no cart API): the list only offers a plain "Search at Kroger"
/// link per item. The query is the same cleaned product phrase Meijer gets (MeijerSearch.query: no amounts, units,
/// prep words), percent-encoded with %20 for spaces.
abstract final class KrogerSearch {
  static const String searchUrl = 'https://www.kroger.com/search?query=';

  static String url(String query) => searchUrl + javaUrlEncode(query.kotlinTrim()).replaceAll('+', '%20');

  static String urlForItem(GroceryItem item) => url(MeijerSearch.query(item));
}

/// One list row, display text worked out once.
@immutable
class GroceryRow {
  const GroceryRow(this.item, this.text, this.detail);

  final GroceryItem item;
  final String text;
  final String? detail;
}

@immutable
class GroceryUiState {
  const GroceryUiState({
    this.loaded = false,
    this.system = UnitSystem.us,
    this.groups = const <(AisleCategory, List<GroceryRow>)>[],
    this.checked = const <GroceryRow>[],
    this.skipped = const <GroceryRow>[],
    this.showSkipped = false,
    this.toBuy = const <GroceryItem>[],
    this.store = GroceryStorePreference.kroger,
  });

  final bool loaded;
  final UnitSystem system;

  /// Unchecked items to buy, by aisle in enum order.
  final List<(AisleCategory, List<GroceryRow>)> groups;
  final List<GroceryRow> checked;
  final List<GroceryRow> skipped;
  final bool showSkipped;

  /// Unchecked items for share / cart.
  final List<GroceryItem> toBuy;

  /// Which store button the list shows prominently (settings storePreference).
  final GroceryStorePreference store;

  bool get isEmpty => groups.isEmpty && checked.isEmpty && skipped.isEmpty;
}

class GroceryController {
  GroceryController(this._cloud) {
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
    _subs.add(_cloud.data.settings.storePreference.listen((GroceryStorePreference v) {
      _store = v;
      _emit();
    }));
  }

  final CloudServices _cloud;
  final List<StreamSubscription<Object?>> _subs = <StreamSubscription<Object?>>[];
  final ValueNotifier<GroceryUiState> state = ValueNotifier<GroceryUiState>(const GroceryUiState());

  List<GroceryItem>? _items;
  List<PantryItem>? _pantry;
  UnitSystem? _system;
  GroceryStorePreference? _store;
  bool _showSkipped = false;
  bool _disposed = false;

  void _emit() {
    final List<GroceryItem>? items = _items;
    final List<PantryItem>? pantry = _pantry;
    final UnitSystem? system = _system;
    final GroceryStorePreference? store = _store;
    if (_disposed || items == null || pantry == null || system == null || store == null) return;
    // What to buy and what the pantry covers.
    final (List<GroceryItem> toBuy, List<GroceryItem> skipped) = GroceryMerger.skipPantry(items, pantry);
    GroceryRow row(GroceryItem item) => GroceryRow(
          item,
          GroceryMerger.display(item, system),
          item.pantryNote ?? (item.fromRecipes.isNotEmpty ? item.fromRecipes.join(', ') : null),
        );
    final List<GroceryItem> open = <GroceryItem>[
      for (final GroceryItem it in toBuy)
        if (!it.checked) it,
    ];
    state.value = GroceryUiState(
      loaded: true,
      system: system,
      groups: <(AisleCategory, List<GroceryRow>)>[
        for (final AisleCategory a in AisleCategory.values)
          if (open.where((GroceryItem it) => it.category == a).toList() case final List<GroceryItem> l when l.isNotEmpty)
            (a, l.map(row).toList()),
      ],
      checked: <GroceryRow>[
        for (final GroceryItem it in toBuy)
          if (it.checked) row(it),
      ],
      skipped: skipped.map(row).toList(),
      showSkipped: _showSkipped,
      toBuy: open,
      store: store,
    );
  }

  void toggleSkipped() {
    _showSkipped = !_showSkipped;
    _emit();
  }

  void _run(Future<void> Function() block) => unawaited(block().then((_) {}, onError: (Object _) {}));

  void setStore(GroceryStorePreference store) => _run(() => _cloud.data.settings.setStorePreference(store));

  /// The row's Remove: takes one item off the list.
  void remove(GroceryItem item) => _run(() => _cloud.data.grocery.remove(item.id));

  /// "Add anyway" on an item skipped because the pantry has it: manual items are never skipped.
  void addAnyway(GroceryItem item) => _run(() => _cloud.data.grocery.setManual(item.id));

  /// Kroger search for one item (plain link; Kroger cart is deferred).
  String krogerUrl(GroceryItem item) => KrogerSearch.urlForItem(item);

  /// Meijer search for one item ("Roma tomatoes, 2 lb" -> ...search.html?text=roma%20tomatoes).
  String meijerUrl(GroceryItem item) => MeijerSearch.urlForItem(item);

  void setChecked(GroceryItem item, bool checked) => _run(() => _cloud.data.grocery.setChecked(item.id, checked));

  void addManual(String text) {
    final String name = text.kotlinTrim();
    if (name.isEmpty) return;
    final GroceryItem item = GroceryItem(
      Ids.newId(),
      GroceryMerger.keyOf(name),
      name,
      category: AisleCategorizer.categorize(name),
      manual: true,
    );
    _run(() => _cloud.data.grocery.addItems(<GroceryItem>[item]));
  }

  void clearChecked() => _run(() => _cloud.data.grocery.clearChecked());

  /// Plain text of what is left to buy, for SMS / share.
  String shareText() => GroceryMerger.shareText(state.value.toBuy, state.value.system);

  void dispose() {
    _disposed = true;
    for (final StreamSubscription<Object?> s in _subs) {
      unawaited(s.cancel());
    }
    state.dispose();
  }
}
