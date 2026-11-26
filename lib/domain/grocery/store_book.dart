// Todd's change (1.0.8): "For the grocery list let people add stores and put items in those carts... Everything goes to
// a master list and then you push to a store." The person's own stores (Meijer, Costco, Aldi...), in their order, with
// what was pushed where last time (to suggest it again) and each store's learned walking order (AislePath).
//
// A store is known by its name (case and spaces ignored). Items carry that name (GroceryItem.store), so a list synced
// to another phone brings its stores with it: a name the book doesn't know yet is added by [withNames].
import 'package:meta/meta.dart';

import '../model/models.dart';
import 'aisle_path.dart';

/// How a store's list is ordered.
enum StoreSort {
  path('path', 'Your usual path'),
  az('az', 'A-Z'),
  aisle('aisle', 'By aisle');

  const StoreSort(this.wire, this.label);

  final String wire;
  final String label;

  static StoreSort fromWire(Object? w) => values.firstWhere((StoreSort s) => s.wire == w, orElse: () => StoreSort.path);
}

/// A store chain the app can do more with: search links today, and a cart API for Kroger later (behind a flag).
enum StoreChain {
  kroger('Kroger'),
  meijer('Meijer'),
  other('');

  const StoreChain(this.label);

  final String label;

  static StoreChain of(String storeName) {
    final String n = StoreBook.norm(storeName);
    if (n.contains('kroger')) return kroger;
    if (n.contains('meijer')) return meijer;
    return other;
  }
}

@immutable
final class StoreBook {
  const StoreBook({
    this.stores = const <String>[],
    this.lastStore = const <String, String>{},
    this.paths = const <String, AislePath>{},
    this.sorts = const <String, StoreSort>{},
    this.pending = const <String, List<CheckOff>>{},
  });

  static const int maxName = 40;
  static const int maxStores = 20;

  /// Names, in the person's order.
  final List<String> stores;

  /// Item merge key -> the store it was last pushed to.
  final Map<String, String> lastStore;

  /// Normalized store name -> learned path.
  final Map<String, AislePath> paths;
  final Map<String, StoreSort> sorts;

  /// Check-offs of a trip not yet learned (normalized store name -> events).
  final Map<String, List<CheckOff>> pending;

  static String norm(String name) => name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  /// A clean store name, or null when it is empty or too long.
  static String? clean(String name) {
    final String t = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.isEmpty || t.length > maxName) return null;
    return t;
  }

  String? find(String? name) {
    if (name == null) return null;
    final String n = norm(name);
    for (final String s in stores) {
      if (norm(s) == n) return s;
    }
    return null;
  }

  StoreBook _copy({
    List<String>? stores,
    Map<String, String>? lastStore,
    Map<String, AislePath>? paths,
    Map<String, StoreSort>? sorts,
    Map<String, List<CheckOff>>? pending,
  }) =>
      StoreBook(
        stores: stores ?? this.stores,
        lastStore: lastStore ?? this.lastStore,
        paths: paths ?? this.paths,
        sorts: sorts ?? this.sorts,
        pending: pending ?? this.pending,
      );

  /// Adds [name] (at the end); unchanged when it is already there, empty, too long, or there are too many.
  StoreBook add(String name) {
    final String? c = clean(name);
    if (c == null || find(c) != null || stores.length >= maxStores) return this;
    return _copy(stores: <String>[...stores, c]);
  }

  /// Adds every store named on the list that the book doesn't know (another phone pushed to it).
  StoreBook withNames(Iterable<String?> names) {
    StoreBook b = this;
    for (final String? n in names) {
      if (n != null) b = b.add(n);
    }
    return b;
  }

  StoreBook rename(String from, String to) {
    final String? old = find(from);
    final String? c = clean(to);
    if (old == null || c == null) return this;
    final String? clash = find(c);
    if (clash != null && clash != old) return this;
    final String o = norm(old), n = norm(c);
    return _copy(
      stores: <String>[for (final String s in stores) s == old ? c : s],
      lastStore: <String, String>{for (final MapEntry<String, String> e in lastStore.entries) e.key: e.value == old ? c : e.value},
      paths: <String, AislePath>{for (final MapEntry<String, AislePath> e in paths.entries) e.key == o ? n : e.key: e.value},
      sorts: <String, StoreSort>{for (final MapEntry<String, StoreSort> e in sorts.entries) e.key == o ? n : e.key: e.value},
      pending: <String, List<CheckOff>>{
        for (final MapEntry<String, List<CheckOff>> e in pending.entries) e.key == o ? n : e.key: e.value,
      },
    );
  }

  /// Moves [name] by [by] places (negative = earlier).
  StoreBook move(String name, int by) {
    final String? s = find(name);
    if (s == null) return this;
    final List<String> l = List<String>.of(stores);
    final int i = l.indexOf(s);
    final int j = (i + by).clamp(0, l.length - 1);
    l
      ..removeAt(i)
      ..insert(j, s);
    return _copy(stores: l);
  }

  /// Takes [name] away (its items go back to the master list: the caller clears their store).
  StoreBook remove(String name) {
    final String? s = find(name);
    if (s == null) return this;
    final String n = norm(s);
    return _copy(
      stores: <String>[for (final String x in stores) if (x != s) x],
      lastStore: <String, String>{for (final MapEntry<String, String> e in lastStore.entries) if (e.value != s) e.key: e.value},
      paths: Map<String, AislePath>.of(paths)..remove(n),
      sorts: Map<String, StoreSort>.of(sorts)..remove(n),
      pending: Map<String, List<CheckOff>>.of(pending)..remove(n),
    );
  }

  /// Remembers where these items went, so next time that store is suggested first.
  StoreBook pushed(Iterable<GroceryItem> items, String store) {
    final String? s = find(store);
    if (s == null) return this;
    return _copy(lastStore: <String, String>{...lastStore, for (final GroceryItem g in items) g.key: s});
  }

  /// The store to suggest for [item]: where this item went last time, if that store still exists.
  String? suggest(GroceryItem item) => find(lastStore[item.key]);

  AislePath pathOf(String store) => paths[norm(store)] ?? const AislePath();
  StoreSort sortOf(String store) => sorts[norm(store)] ?? StoreSort.path;

  StoreBook sortBy(String store, StoreSort sort) => _copy(sorts: <String, StoreSort>{...sorts, norm(store): sort});

  /// One check-off in [store]'s list at [at]: trips that ended (a gap over [AislePath.tripGap]) are learned now.
  StoreBook checkedOff(String store, GroceryItem item, int at) {
    final String n = norm(store);
    final List<CheckOff> events = <CheckOff>[...pending[n] ?? const <CheckOff>[], CheckOff(item.key, item.category, at)];
    return _settle(n, events, at);
  }

  /// Learns every finished trip (also called when the list is opened, so an old trip doesn't wait forever).
  StoreBook settle(int now) {
    StoreBook b = this;
    for (final String n in pending.keys.toList()) {
      b = b._settle(n, pending[n]!, now);
    }
    return b;
  }

  StoreBook _settle(String n, List<CheckOff> events, int now) {
    final List<List<CheckOff>> trips = AislePath.tripsOf(events);
    AislePath path = paths[n] ?? const AislePath();
    final List<CheckOff> open = <CheckOff>[];
    for (int i = 0; i < trips.length; i++) {
      final bool last = i == trips.length - 1;
      if (last && now - trips[i].last.at <= AislePath.tripGap.inMilliseconds) {
        open.addAll(trips[i]);
      } else {
        path = path.learnTrip(trips[i]);
      }
    }
    return _copy(
      paths: <String, AislePath>{...paths, n: path},
      pending: <String, List<CheckOff>>{...pending, n: open}..removeWhere((String _, List<CheckOff> v) => v.isEmpty),
    );
  }

  /// A drag in [store]'s list.
  StoreBook placed(String store, GroceryItem item, String? before, String? after, List<GroceryItem> shown) {
    final String n = norm(store);
    return _copy(paths: <String, AislePath>{
      ...paths,
      n: pathOf(store).placed(item.key, item.category, before, after, shown),
    });
  }

  /// [items] in [store]'s order.
  List<GroceryItem> ordered(String store, List<GroceryItem> items) => switch (sortOf(store)) {
        StoreSort.path => pathOf(store).order(items),
        StoreSort.az => List<GroceryItem>.of(items)
          ..sort((GroceryItem a, GroceryItem b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
        StoreSort.aisle => List<GroceryItem>.of(items)
          ..sort((GroceryItem a, GroceryItem b) {
            final int c = a.category.index.compareTo(b.category.index);
            return c != 0 ? c : a.name.toLowerCase().compareTo(b.name.toLowerCase());
          }),
      };

  Map<String, Object?> toJson() => <String, Object?>{
        'v': 1,
        'stores': stores,
        'lastStore': lastStore,
        'paths': <String, Object?>{for (final MapEntry<String, AislePath> e in paths.entries) e.key: e.value.toJson()},
        'sorts': <String, Object?>{for (final MapEntry<String, StoreSort> e in sorts.entries) e.key: e.value.wire},
        'pending': <String, Object?>{
          for (final MapEntry<String, List<CheckOff>> e in pending.entries)
            e.key: <Object?>[for (final CheckOff c in e.value) c.toJson()],
        },
      };

  static StoreBook fromJson(Object? j) {
    if (j is! Map) return const StoreBook();
    StoreBook b = const StoreBook();
    final Object? s = j['stores'];
    if (s is List) b = b.withNames(s.whereType<String>());
    final Object? last = j['lastStore'];
    final Object? p = j['paths'];
    final Object? so = j['sorts'];
    final Object? pe = j['pending'];
    return b._copy(
      lastStore: <String, String>{
        if (last is Map)
          for (final MapEntry<Object?, Object?> e in last.entries)
            if (e.key is String && e.value is String) e.key! as String: e.value! as String,
      },
      paths: <String, AislePath>{
        if (p is Map)
          for (final MapEntry<Object?, Object?> e in p.entries)
            if (e.key is String) e.key! as String: AislePath.fromJson(e.value),
      },
      sorts: <String, StoreSort>{
        if (so is Map)
          for (final MapEntry<Object?, Object?> e in so.entries)
            if (e.key is String) e.key! as String: StoreSort.fromWire(e.value),
      },
      pending: <String, List<CheckOff>>{
        if (pe is Map)
          for (final MapEntry<Object?, Object?> e in pe.entries)
            if (e.key is String && e.value is List)
              e.key! as String: <CheckOff>[
                for (final Object? c in e.value! as List<Object?>)
                  if (CheckOff.fromJson(c) != null) CheckOff.fromJson(c)!,
              ],
      },
    );
  }
}
