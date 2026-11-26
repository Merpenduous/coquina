// Todd's change (1.0.8): "Make it learn, by store, which items you check off the list and potentially sort by that over
// time (infer aisle)". Learned on the phone from the order things are checked off in one store's list; no AI.
//
// One trip = the check-offs in a store with no gap over [tripGap]. Each counts at its place in the trip (0 = first,
// 1 = last). A run of quick taps at the end (at least [burstMin] check-offs each within [burstGap] of the one before:
// ticking everything after getting home) teaches nothing. Every item keeps a running average of where it comes; so does
// its aisle category, which places items never seen in this store. Dragging an item in the list sets its place
// outright (the person knows best) and counts as several trips.
import 'package:meta/meta.dart';

import '../model/models.dart';

/// One check-off: the item's merge key, its aisle and when (epoch ms).
@immutable
final class CheckOff {
  const CheckOff(this.key, this.category, this.at);

  final String key;
  final AisleCategory category;
  final int at;

  Map<String, Object?> toJson() => <String, Object?>{'k': key, 'c': category.wire, 't': at};

  static CheckOff? fromJson(Object? j) {
    if (j is! Map) return null;
    final Object? k = j['k'], c = j['c'], t = j['t'];
    if (k is! String || t is! int) return null;
    return CheckOff(k, (c is String ? AisleCategory.fromWire(c) : null) ?? AisleCategory.other, t);
  }
}

/// A learned place: the average position 0..1 and how much it has been seen (weight).
@immutable
final class Place {
  const Place(this.at, this.weight);

  final double at;
  final double weight;

  Place learn(double seen, double w) => Place((at * weight + seen * w) / (weight + w), weight + w);

  List<Object?> toJson() => <Object?>[double.parse(at.toStringAsFixed(4)), double.parse(weight.toStringAsFixed(2))];

  static Place? fromJson(Object? j) {
    if (j is! List || j.length != 2) return null;
    final Object? a = j[0], w = j[1];
    if (a is! num || w is! num) return null;
    return Place(a.toDouble().clamp(0, 1), w.toDouble().clamp(0, 1000));
  }
}

/// One store's learned path.
@immutable
final class AislePath {
  const AislePath({this.items = const <String, Place>{}, this.categories = const <String, Place>{}, this.trips = 0});

  static const Duration tripGap = Duration(hours: 2);
  static const Duration burstGap = Duration(seconds: 4);
  static const int burstMin = 3;

  /// How much one drag counts, in trips.
  static const double dragWeight = 3;

  final Map<String, Place> items;
  final Map<String, Place> categories;
  final int trips;

  bool get learned => trips > 0 || items.isNotEmpty;

  /// The trips in [events] (oldest first), split at gaps over [tripGap].
  static List<List<CheckOff>> tripsOf(List<CheckOff> events) {
    final List<CheckOff> sorted = List<CheckOff>.of(events)..sort((CheckOff a, CheckOff b) => a.at.compareTo(b.at));
    final List<List<CheckOff>> out = <List<CheckOff>>[];
    for (final CheckOff e in sorted) {
      if (out.isEmpty || e.at - out.last.last.at > tripGap.inMilliseconds) {
        out.add(<CheckOff>[e]);
      } else {
        out.last.add(e);
      }
    }
    return out;
  }

  /// [trip] without the quick run of taps at its end (and each item once, at its first check-off).
  static List<CheckOff> meaningful(List<CheckOff> trip) {
    int end = trip.length;
    int run = 1;
    for (int i = trip.length - 1; i > 0; i--) {
      if (trip[i].at - trip[i - 1].at <= burstGap.inMilliseconds) {
        run++;
      } else {
        break;
      }
    }
    if (run >= burstMin) end = trip.length - run;
    final Set<String> seen = <String>{};
    return <CheckOff>[
      for (final CheckOff e in trip.sublist(0, end))
        if (seen.add(e.key)) e,
    ];
  }

  /// Learns one finished trip.
  AislePath learnTrip(List<CheckOff> trip) {
    final List<CheckOff> m = meaningful(trip);
    if (m.length < 2) return this;
    final Map<String, Place> it = Map<String, Place>.of(items);
    final Map<String, Place> cat = Map<String, Place>.of(categories);
    for (int i = 0; i < m.length; i++) {
      final double at = i / (m.length - 1);
      it[m[i].key] = (it[m[i].key] ?? Place(at, 0)).learn(at, 1);
      cat[m[i].category.wire] = (cat[m[i].category.wire] ?? Place(at, 0)).learn(at, 1);
    }
    return AislePath(items: it, categories: cat, trips: trips + 1);
  }

  /// The person dragged [key] between [before] and [after] (keys of the rows now around it; null at an end) in a list
  /// shown in [shown] order.
  AislePath placed(String key, AisleCategory category, String? before, String? after, List<GroceryItem> shown) {
    final double lo = before == null ? 0 : placeOf(_find(shown, before));
    final double hi = after == null ? 1 : placeOf(_find(shown, after));
    final double at = before == null
        ? (hi - 0.02).clamp(0, 1).toDouble()
        : after == null
            ? (lo + 0.02).clamp(0, 1).toDouble()
            : (lo + hi) / 2;
    final Map<String, Place> it = Map<String, Place>.of(items);
    it[key] = Place(at, (it[key]?.weight ?? 0) + dragWeight);
    final Map<String, Place> cat = Map<String, Place>.of(categories);
    cat[category.wire] = (cat[category.wire] ?? Place(at, 0)).learn(at, 1);
    return AislePath(items: it, categories: cat, trips: trips);
  }

  static GroceryItem? _find(List<GroceryItem> list, String key) {
    for (final GroceryItem g in list) {
      if (g.key == key) return g;
    }
    return null;
  }

  /// Where [item] goes: its own place; else its category's; else the category's place in the store's usual order.
  double placeOf(GroceryItem? item) {
    if (item == null) return 0.5;
    final Place? own = items[item.key];
    if (own != null) return own.at;
    final Place? cat = categories[item.category.wire];
    if (cat != null) return cat.at;
    return AisleCategory.values.indexOf(item.category) / (AisleCategory.values.length - 1);
  }

  /// [list] in the order you usually walk this store (ties by name).
  List<GroceryItem> order(List<GroceryItem> list) {
    final List<(double, int, GroceryItem)> keyed = <(double, int, GroceryItem)>[
      for (int i = 0; i < list.length; i++) (placeOf(list[i]), i, list[i]),
    ];
    keyed.sort(((double, int, GroceryItem) a, (double, int, GroceryItem) b) {
      final int c = a.$1.compareTo(b.$1);
      if (c != 0) return c;
      final int n = a.$3.name.toLowerCase().compareTo(b.$3.name.toLowerCase());
      return n != 0 ? n : a.$2.compareTo(b.$2);
    });
    return <GroceryItem>[for (final (double, int, GroceryItem) k in keyed) k.$3];
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'items': <String, Object?>{for (final MapEntry<String, Place> e in items.entries) e.key: e.value.toJson()},
        'categories': <String, Object?>{for (final MapEntry<String, Place> e in categories.entries) e.key: e.value.toJson()},
        'trips': trips,
      };

  static AislePath fromJson(Object? j) {
    if (j is! Map) return const AislePath();
    Map<String, Place> places(Object? m) => <String, Place>{
          if (m is Map)
            for (final MapEntry<Object?, Object?> e in m.entries)
              if (e.key is String && Place.fromJson(e.value) != null) e.key! as String: Place.fromJson(e.value)!,
        };
    final Object? t = j['trips'];
    return AislePath(items: places(j['items']), categories: places(j['categories']), trips: t is int ? t : 0);
  }
}
