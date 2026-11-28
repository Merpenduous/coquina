// Port of ui/grocery/GroceryViewModel.kt and KrogerSearch.kt's url half, reworked by Todd's change (1.0.8): a master
// list plus the person's own stores. Everything added lands on the master list ("All"); items are pushed to a store's
// cart (GroceryItem.store), one, several or all at once, and can go back or move. Each store has its own checklist,
// sorted by the path learned from the order things get checked off there (domain/grocery/store_book.dart).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../domain/cloud_contracts.dart';
import '../../domain/grocery/grocery.dart';
import '../../domain/grocery/meijer_search.dart';
import '../../domain/grocery/store_book.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/misc.dart';
import '../../domain/model/models.dart';
import '../../domain/parse/parsing.dart';
import '../../services/cloud_services.dart';
import 'restock.dart';

/// Kroger is deferred (no developer account yet, so no cart API): the list only offers a plain "Search at Kroger"
/// link per item. The query is the same cleaned product phrase Meijer gets (MeijerSearch.query: no amounts, units,
/// prep words), percent-encoded with %20 for spaces.
abstract final class KrogerSearch {
  static const String searchUrl = 'https://www.kroger.com/search?query=';

  static String url(String query) => searchUrl + javaUrlEncode(query.kotlinTrim()).replaceAll('+', '%20');

  static String urlForItem(GroceryItem item) => url(MeijerSearch.query(item));
}

/// The stores, their learned paths and the names typed before, kept on the phone in one small file (memory only
/// without a files folder). The list itself syncs as before; each item carries the store it was pushed to.
class StoreBookFile {
  StoreBookFile({this.file});

  final File? file;
  final ValueNotifier<StoreBook> book = ValueNotifier<StoreBook>(const StoreBook());
  final ValueNotifier<List<String>> history = ValueNotifier<List<String>>(const <String>[]);

  /// Todd's barcode pantry: a scanned item goes to the store it was last pushed to, unless this is on (scans stay on
  /// the master list). On this phone only, like the rest of this file.
  final ValueNotifier<bool> scansToMaster = ValueNotifier<bool>(false);
  bool _read = false;
  static const int maxHistory = 200;

  static File? fileIn(Directory? dir) =>
      dir == null ? null : File('${dir.path}${Platform.pathSeparator}grocery-stores.json');

  Future<void> load() async {
    if (_read) return;
    _read = true;
    final File? f = file;
    if (f == null) return;
    try {
      if (!await f.exists()) return;
      final Object? j = jsonDecode(await f.readAsString());
      if (j is Map) {
        book.value = StoreBook.fromJson(j['book']);
        final Object? h = j['history'];
        if (h is List) history.value = List<String>.unmodifiable(h.whereType<String>());
        scansToMaster.value = j['scansToMaster'] == true;
      }
    } on Object {
      // a broken file starts fresh
    }
  }

  Future<void> _save() async {
    final File? f = file;
    if (f == null) return;
    try {
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode(<String, Object?>{
        'book': book.value.toJson(),
        'history': history.value,
        if (scansToMaster.value) 'scansToMaster': true,
      }));
    } on Object {
      // kept for this run
    }
  }

  Future<void> update(StoreBook Function(StoreBook) change) async {
    await load();
    final StoreBook next = change(book.value);
    if (identical(next, book.value)) return;
    book.value = next;
    await _save();
  }

  Future<void> setScansToMaster(bool on) async {
    await load();
    if (scansToMaster.value == on) return;
    scansToMaster.value = on;
    await _save();
  }

  /// Remembers a name typed into the add box (newest first, each once).
  Future<void> typed(String name) async {
    await load();
    final String n = name.trim();
    if (n.isEmpty) return;
    final String low = n.toLowerCase();
    history.value = List<String>.unmodifiable(
        <String>[n, ...history.value.where((String h) => h.toLowerCase() != low)].take(maxHistory));
    await _save();
  }

  /// Up to [limit] earlier names starting with (or containing) what is typed.
  List<String> suggestions(String typed, {int limit = 4}) {
    final String t = typed.trim().toLowerCase();
    if (t.length < 2) return const <String>[];
    final List<String> starts = <String>[], has = <String>[];
    for (final String h in history.value) {
      final String l = h.toLowerCase();
      if (l == t) continue;
      if (l.startsWith(t)) {
        starts.add(h);
      } else if (l.contains(t)) {
        has.add(h);
      }
    }
    return <String>[...starts, ...has].take(limit).toList();
  }
}

/// One list row, display text worked out once.
@immutable
class GroceryRow {
  const GroceryRow(this.item, this.text, this.detail, {this.suggested});

  final GroceryItem item;
  final String text;
  final String? detail;

  /// Where it went last time (shown on the push chip of an item still on the master list).
  final String? suggested;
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
    this.onAll = const <GroceryItem>[],
    this.store = GroceryStorePreference.kroger,
    this.stores = const <String>[],
    this.counts = const <String, int>{},
    this.view,
    this.storeRows = const <GroceryRow>[],
    this.sort = StoreSort.path,
    this.learned = false,
    this.collapsed = const <AisleCategory>{},
    this.selected = const <String>{},
    this.showChecked = true,
  });

  final bool loaded;
  final UnitSystem system;

  /// Unchecked items to buy, by aisle in enum order: the master list. Todd's change (1.0.14): only items in no store
  /// (or in a store this phone does not know yet); an item added to a store lives in that store's list alone.
  final List<(AisleCategory, List<GroceryRow>)> groups;
  final List<GroceryRow> checked;
  final List<GroceryRow> skipped;
  final bool showSkipped;

  /// Unchecked items for share / cart: All and every store.
  final List<GroceryItem> toBuy;

  /// Todd's change (1.0.14): the unchecked items the master list (All) shows.
  final List<GroceryItem> onAll;

  /// Where "Search at ..." goes for an item in a store that is neither Kroger nor Meijer (settings storePreference).
  final GroceryStorePreference store;

  /// The person's stores, in their order, and how many unchecked items each holds.
  final List<String> stores;
  final Map<String, int> counts;

  /// Null = the master list; else the store whose checklist shows.
  final String? view;

  /// The shown store's unchecked items, in its order.
  final List<GroceryRow> storeRows;
  final StoreSort sort;

  /// The shown store has learned a path (at least one trip or drag).
  final bool learned;
  final Set<AisleCategory> collapsed;

  /// Ids picked for "Add N to store" (empty = not selecting). Todd's change (1.0.13): on All the checkbox selects.
  final Set<String> selected;
  final bool showChecked;

  /// Nothing anywhere (All, any store, the pantry-covered ones). All alone can be empty when everything is in stores.
  bool get isEmpty => toBuy.isEmpty && checked.isEmpty && skipped.isEmpty;
  bool get selecting => selected.isNotEmpty;

  /// Unchecked items not in any store yet.
  int get unpushed => onAll.length;
}

class GroceryController {
  GroceryController(this._cloud, this._stores, {int Function()? now})
      : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch) {
    _subs.add(_cloud.data.grocery.observe().listen((List<GroceryItem> v) {
      _items = v;
      // A store named on a synced item joins this phone's stores.
      final Iterable<String?> names = v.map((GroceryItem it) => it.store);
      if (names.any((String? n) => n != null && _stores.book.value.find(n) == null)) {
        unawaited(_stores.update((StoreBook b) => b.withNames(names)));
      }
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
    _stores.book.addListener(_emit);
    unawaited(_stores.load().then((_) => _stores.update((StoreBook b) => b.settle(_now()))));
  }

  final CloudServices _cloud;
  final StoreBookFile _stores;
  final int Function() _now;
  final List<StreamSubscription<Object?>> _subs = <StreamSubscription<Object?>>[];
  final ValueNotifier<GroceryUiState> state = ValueNotifier<GroceryUiState>(const GroceryUiState());

  List<GroceryItem>? _items;
  List<PantryItem>? _pantry;
  UnitSystem? _system;
  GroceryStorePreference? _store;
  bool _showSkipped = false;
  bool _showChecked = true;
  String? _view;
  Set<AisleCategory> _collapsed = const <AisleCategory>{};
  Set<String> _selected = const <String>{};
  bool _disposed = false;

  StoreBook get book => _stores.book.value;
  StoreBookFile get stores => _stores;

  void _emit() {
    final List<GroceryItem>? items = _items;
    final List<PantryItem>? pantry = _pantry;
    final UnitSystem? system = _system;
    final GroceryStorePreference? store = _store;
    if (_disposed || items == null || pantry == null || system == null || store == null) return;
    final StoreBook b = book;
    // What to buy and what the pantry covers. An item pushed to a store is wanted: the pantry never hides it.
    final (List<GroceryItem> toBuy0, List<GroceryItem> skipped0) = GroceryMerger.skipPantry(items, pantry);
    final List<GroceryItem> toBuy = <GroceryItem>[...toBuy0, ...skipped0.where((GroceryItem it) => it.store != null)];
    final List<GroceryItem> skipped = <GroceryItem>[for (final GroceryItem it in skipped0) if (it.store == null) it];
    GroceryRow row(GroceryItem item) => GroceryRow(
          item,
          GroceryMerger.display(item, system),
          item.pantryNote ?? (item.fromRecipes.isNotEmpty ? item.fromRecipes.join(', ') : null),
          suggested: item.store == null ? b.suggest(item) : null,
        );
    final List<GroceryItem> open = <GroceryItem>[
      for (final GroceryItem it in toBuy)
        if (!it.checked) it,
    ];
    final String? view = b.find(_view);
    if (view == null) _view = null;
    final List<GroceryItem> inStore = view == null
        ? const <GroceryItem>[]
        : b.ordered(view, <GroceryItem>[for (final GroceryItem it in open) if (b.find(it.store) == view) it]);
    // Todd's change (1.0.14): "When adding to store, remove from master list." A store name this phone does not know
    // (made on another phone, not here yet) keeps the item on All, so nothing can drop out of sight.
    final List<GroceryItem> onAll = <GroceryItem>[for (final GroceryItem it in open) if (b.find(it.store) == null) it];
    final Set<String> ids = <String>{for (final GroceryItem it in open) it.id};
    _selected = _selected.where(ids.contains).toSet();
    state.value = GroceryUiState(
      loaded: true,
      system: system,
      groups: <(AisleCategory, List<GroceryRow>)>[
        for (final AisleCategory a in AisleCategory.values)
          if (onAll.where((GroceryItem it) => it.category == a).toList() case final List<GroceryItem> l when l.isNotEmpty)
            (a, l.map(row).toList()),
      ],
      // Todd's change (1.0.13): bought is checked in a store's list only; bought items leave All (same items, one flag).
      checked: <GroceryRow>[
        for (final GroceryItem it in toBuy)
          if (it.checked && view != null && b.find(it.store) == view) row(it),
      ],
      skipped: skipped.map(row).toList(),
      showSkipped: _showSkipped,
      toBuy: open,
      onAll: onAll,
      store: store,
      stores: b.stores,
      counts: <String, int>{
        for (final String s in b.stores) s: open.where((GroceryItem it) => b.find(it.store) == s).length,
      },
      view: view,
      storeRows: inStore.map(row).toList(),
      sort: view == null ? StoreSort.path : b.sortOf(view),
      learned: view != null && b.pathOf(view).learned,
      collapsed: _collapsed,
      selected: _selected,
      showChecked: _showChecked,
    );
  }

  void toggleSkipped() {
    _showSkipped = !_showSkipped;
    _emit();
  }

  void toggleChecked() {
    _showChecked = !_showChecked;
    _emit();
  }

  void toggleAisle(AisleCategory a) {
    _collapsed = _collapsed.contains(a) ? (Set<AisleCategory>.of(_collapsed)..remove(a)) : <AisleCategory>{..._collapsed, a};
    _emit();
  }

  /// Null = the master list.
  void show(String? store) {
    _view = store;
    _selected = const <String>{};
    _emit();
  }

  void select(GroceryItem item) {
    _selected = _selected.contains(item.id) ? (Set<String>.of(_selected)..remove(item.id)) : <String>{..._selected, item.id};
    _emit();
  }

  void clearSelection() {
    _selected = const <String>{};
    _emit();
  }

  void _run(Future<void> Function() block) => unawaited(block().then((_) {}, onError: (Object _) {}));

  void setStore(GroceryStorePreference store) => _run(() => _cloud.data.settings.setStorePreference(store));

  /// The row's Remove: takes one item off the list.
  void remove(GroceryItem item) => _run(() => _cloud.data.grocery.remove(item.id));

  /// Todd's change (1.0.14): "Be able to remove from lists." Takes them off the list outright: not bought, so no
  /// aisle learning; it syncs like any other change. Clears the selection.
  Future<void> removeAll(List<GroceryItem> items) async {
    _selected = const <String>{};
    for (final GroceryItem it in items) {
      await _cloud.data.grocery.remove(it.id);
    }
    _emit();
  }

  /// Todd's change (1.0.25): "Add clear all to grocery list". What Clear all takes off: on All, every item that is
  /// in no store this phone knows (to buy, bought or covered by the pantry); in a store's list, every item in that
  /// store. Items in other stores are never touched.
  List<GroceryItem> clearAllTargets() {
    final List<GroceryItem> items = _items ?? const <GroceryItem>[];
    final StoreBook b = book;
    final String? view = b.find(_view);
    return <GroceryItem>[for (final GroceryItem it in items) if (b.find(it.store) == view) it];
  }

  /// "Add anyway" on an item skipped because the pantry has it: manual items are never skipped.
  void addAnyway(GroceryItem item) => _run(() => _cloud.data.grocery.setManual(item.id));

  /// Kroger search for one item (plain link; Kroger cart is deferred).
  String krogerUrl(GroceryItem item) => KrogerSearch.urlForItem(item);

  /// Meijer search for one item ("Roma tomatoes, 2 lb" -> ...search.html?text=roma%20tomatoes).
  String meijerUrl(GroceryItem item) => MeijerSearch.urlForItem(item);

  /// Checks [item] off (or back). In a store's list a check-off also teaches that store's path.
  void setChecked(GroceryItem item, bool checked) {
    final String? s = book.find(item.store) ?? book.find(_view);
    if (checked && s != null && _view != null) {
      unawaited(_stores.update((StoreBook b) => b.checkedOff(s, item, _now())));
    }
    _run(() => _cloud.data.grocery.setChecked(item.id, checked));
    // Todd's change (1.0.44): bought = full in the pantry; checking it back on puts the pantry back.
    _run(() async {
      if (checked) {
        final PantryRestock? r = await restockFromGrocery(_cloud, item);
        if (r != null) _restocked[item.id] = r;
      } else if (_restocked.remove(item.id) case final PantryRestock r) {
        await undoRestock(_cloud, r);
      }
    });
  }

  /// What each check-off this session did to the pantry (by grocery item id), for the check-back.
  final Map<String, PantryRestock> _restocked = <String, PantryRestock>{};

  /// "2 lb chicken thighs" -> Chicken thighs, 2 lb. Added to the master list (and to the store being shown).
  void addManual(String text) {
    final String raw = text.kotlinTrim();
    if (raw.isEmpty) return;
    final GroceryItem item = itemFromText(raw, store: book.find(_view));
    unawaited(_stores.typed(item.name));
    _run(() => _cloud.data.grocery.addItems(<GroceryItem>[item]));
  }

  /// Pushes [items] to [store] (null = back to the master list only).
  Future<void> push(List<GroceryItem> items, String? store) async {
    if (items.isEmpty) return;
    final String? s = store == null ? null : book.find(store);
    if (store != null && s == null) return;
    if (s != null) await _stores.update((StoreBook b) => b.pushed(items, s));
    await _cloud.data.grocery.setStore(<String>[for (final GroceryItem it in items) it.id], s);
    _selected = const <String>{};
    _emit();
  }

  /// Puts the list back exactly as it was (Undo).
  Future<void> restore(List<GroceryItem> before) => _cloud.data.grocery.replaceAll(before);

  Future<List<GroceryItem>> snapshot() => _cloud.data.grocery.all();

  Future<bool> addStore(String name) async {
    final String? c = StoreBook.clean(name);
    if (c == null || book.find(c) != null) return false;
    await _stores.update((StoreBook b) => b.add(c));
    return book.find(c) != null;
  }

  Future<bool> renameStore(String from, String to) async {
    final String? old = book.find(from);
    final String? c = StoreBook.clean(to);
    if (old == null || c == null) return false;
    final StoreBook before = book;
    await _stores.update((StoreBook b) => b.rename(old, c));
    if (identical(before, book)) return false;
    final List<GroceryItem> all = await _cloud.data.grocery.all();
    await _cloud.data.grocery.setStore(<String>[for (final GroceryItem it in all) if (before.find(it.store) == old) it.id], c);
    if (_view == old) _view = c;
    _emit();
    return true;
  }

  void moveStore(String name, int by) => unawaited(_stores.update((StoreBook b) => b.move(name, by)));

  /// Takes a store away; its items go back to the master list.
  Future<void> deleteStore(String name) async {
    final String? s = book.find(name);
    if (s == null) return;
    final List<GroceryItem> all = await _cloud.data.grocery.all();
    await _cloud.data.grocery.setStore(<String>[for (final GroceryItem it in all) if (book.find(it.store) == s) it.id], null);
    await _stores.update((StoreBook b) => b.remove(s));
    if (_view == s) _view = null;
    _emit();
  }

  void sortBy(StoreSort sort) {
    final String? s = book.find(_view);
    if (s != null) unawaited(_stores.update((StoreBook b) => b.sortBy(s, sort)));
  }

  /// A drag in the shown store's list: [from] -> [to] (onReorderItem: [to] already counts the row taken out).
  void reorder(int from, int to) {
    final String? s = book.find(_view);
    final List<GroceryRow> rows = state.value.storeRows;
    if (s == null || from < 0 || from >= rows.length) return;
    final List<GroceryItem> shown = <GroceryItem>[for (final GroceryRow r in rows) r.item];
    final GroceryItem moved = shown.removeAt(from);
    final int at = to.clamp(0, shown.length);
    shown.insert(at, moved);
    final String? before = at > 0 ? shown[at - 1].key : null;
    final String? after = at < shown.length - 1 ? shown[at + 1].key : null;
    unawaited(_stores.update((StoreBook b) =>
        b.sortOf(s) == StoreSort.path ? b.placed(s, moved, before, after, shown) : b.sortBy(s, StoreSort.path).placed(s, moved, before, after, shown)));
  }

  void clearChecked() => _run(() => _cloud.data.grocery.clearChecked());

  /// Plain text of what is left to buy, for SMS / share (the shown store's only, in a store).
  String shareText() {
    final GroceryUiState s = state.value;
    return GroceryMerger.shareText(
        s.view == null ? s.toBuy : <GroceryItem>[for (final GroceryRow r in s.storeRows) r.item], s.system);
  }

  void dispose() {
    _disposed = true;
    _stores.book.removeListener(_emit);
    for (final StreamSubscription<Object?> s in _subs) {
      unawaited(s.cancel());
    }
    state.dispose();
  }
}

/// "2 lb chicken thighs" -> name "Chicken thighs", amount 2, unit lb. Text the parser can't read stays as typed.
GroceryItem itemFromText(String raw, {String? store}) {
  final String text = raw.kotlinTrim();
  Ingredient? ing;
  try {
    ing = IngredientParser.parse(text);
  } on Object {
    ing = null;
  }
  final String parsedName = (ing?.name ?? '').kotlinTrim();
  final bool useParsed = ing != null && ing.amount != null && parsedName.isNotEmpty;
  final String name0 = useParsed ? parsedName : text;
  final String name = name0.isEmpty ? text : name0[0].toUpperCase() + name0.substring(1);
  return GroceryItem(
    Ids.newId(),
    GroceryMerger.keyOf(name),
    name,
    amount: useParsed ? ing.amount : null,
    unit: useParsed ? ing.unit : null,
    unitText: useParsed ? ing.unitText : null,
    category: AisleCategorizer.categorize(name),
    manual: true,
    store: store,
  );
}
