// Port of domain/tidy/PantryTidy.kt: "Tidy pantry" (on the phone, free), which merges pantry rows that are the same
// thing.
//
// keyOf runs java.text.Normalizer NFD (compat [normalizeNfd], unorm_dart) on the lower-cased name and then drops
// every `\p{M}` run, so "Jalapeño" and "jalapeno" meet. `\p{M}`, `\p{L}` and `\p{N}` use Dart's Unicode tables, which
// are newer than JDK 21's (15.0): a mark, letter or digit assigned later could count differently.
import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../grocery/grocery.dart' show GroceryMerger;
import '../kotlin_compat.dart';
import '../model/models.dart';
import '../pantry/pantry.dart' show SpiceStarter;

/// Pantry rows that are the same thing. [items] as they are now; [merged] is what stays (one of their ids).
@immutable
final class PantryMerge {
  const PantryMerge(this.items, this.merged);

  final List<PantryItem> items;
  final PantryItem merged;

  List<PantryItem> get removed => <PantryItem>[
        for (final PantryItem it in items)
          if (it.id != merged.id) it,
      ];

  String get key => sortedNatural(<String>[for (final PantryItem it in items) it.id]).join('|');

  PantryMerge copyWith({List<PantryItem>? items, PantryItem? merged}) =>
      PantryMerge(items ?? this.items, merged ?? this.merged);

  @override
  bool operator ==(Object other) =>
      other is PantryMerge && const ListEquality<PantryItem>().equals(other.items, items) && other.merged == merged;

  @override
  int get hashCode => Object.hash(const ListEquality<PantryItem>().hash(items), merged);

  @override
  String toString() => 'PantryMerge(items=${kotlinToString(items)}, merged=$merged)';
}

/// "Tidy pantry": on the phone, free. Only plurals, capitals, accents, punctuation and word order are ignored
/// ("Paprika (smoked)" = "smoked paprika"). Every word counts, so smoked and sweet paprika, ground and fresh ginger,
/// salted and unsalted butter never merge.
abstract final class PantryTidy {
  static final RegExp _marks = RegExp(r'\p{M}+', unicode: true);
  static final RegExp _notWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  /// Kotlin `internal`.
  @visibleForTesting
  static String keyOf(String name) {
    final List<String> words = <String>[
      for (final String it in normalizeNfd(name.kotlinLowercase())
          .replaceAll(_marks, '')
          .replaceAll("'", '')
          .replaceAll('\u2019', '')
          .kotlinSplit(_notWord))
        if (it.isNotEmpty) GroceryMerger.singular(it),
    ];
    return sortedNatural(words).join(' ');
  }

  /// Fresh, frozen and shelf versions of one word ("Ginger") are different things. OTHER says nothing.
  static int? _place(PantryCategory c) => switch (c) {
        PantryCategory.produce => 1,
        PantryCategory.fridge => 2,
        PantryCategory.freezer => 3,
        PantryCategory.other => null,
        _ => 0,
      };

  static List<PantryMerge> merges(List<PantryItem> items) {
    final Map<String, List<PantryItem>> byKey = <String, List<PantryItem>>{};
    for (final PantryItem it in items) {
      (byKey[keyOf(it.name)] ??= <PantryItem>[]).add(it);
    }
    final List<List<PantryItem>> sets = <List<PantryItem>>[];
    for (final MapEntry<String, List<PantryItem>> e in byKey.entries) {
      if (e.key.isEmpty) continue;
      final List<PantryItem> same = e.value;
      final List<int> places = <int>{
        for (final PantryItem it in same)
          if (_place(it.category) case final int p) p,
      }.toList();
      if (places.length <= 1) {
        sets.add(same);
      } else {
        // An OTHER row could be either: left alone.
        for (final int p in places) {
          sets.add(<PantryItem>[
            for (final PantryItem it in same)
              if (_place(it.category) == p) it,
          ]);
        }
      }
    }
    final List<PantryMerge> out = <PantryMerge>[
      for (final List<PantryItem> group in sets)
        if (group.length > 1) PantryMerge(List<PantryItem>.unmodifiable(group), _merge(group)),
    ];
    return List<PantryMerge>.unmodifiable(
        sortedBy<PantryMerge>(out, (PantryMerge it) => it.merged.name.kotlinLowercase()));
  }

  static PantryItem _merge(List<PantryItem> group) {
    final PantryItem fullest = sortedWith(
      <PantryItem>[for (final PantryItem it in group) it.reconciled()],
      compareByDescending<PantryItem>((PantryItem it) => it.fraction).thenBy((PantryItem it) => it.usesSinceRestock),
    ).first;
    // The starter's fixed id wins, so two phones end up on the same synced row.
    final PantryItem keep =
        group.firstWhereOrNull((PantryItem it) => it.id.startsWith(SpiceStarter.starterIdPrefix)) ?? fullest;
    final List<PantryItem> withKeep = <PantryItem>[keep, ...group];
    final List<String> notes = <String>{
      for (final PantryItem it in withKeep)
        if (it.note?.kotlinTrim() case final String n when n.isNotEmpty) n,
    }.toList();
    return keep
        .copyWith(
          category: withKeep.map((PantryItem it) => it.category).firstWhereOrNull((PantryCategory c) => c != PantryCategory.other) ??
              keep.category,
          note: notes.isEmpty ? null : notes.join(' \u00B7 '),
          usesSinceRestock: fullest.usesSinceRestock,
        )
        .withFraction(fullest.fraction);
  }
}
