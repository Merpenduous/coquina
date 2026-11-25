// Port of domain/pantry/PantryIndex.kt.
//
// Kotlin collects candidates in a HashSet of identity-hashed entries, so their order is arbitrary there; no answer
// depends on it (matching() sorts by pantry order, bestLevel() takes the minimum, comparisons counts the set).
import 'package:meta/meta.dart';

import '../contracts.dart' show PantryMark;
import '../kotlin_compat.dart';
import '../model/models.dart';
import 'pantry.dart' show PantryLogic, PantryLogicName;

final class _Entry {
  _Entry(this.order, this.item, this.name);

  final int order;
  final PantryItem item;
  final PantryLogicName name;
}

/// One pantry, ready to be asked about many ingredient names (0.2.11). Same answers as [PantryLogic.matches] against
/// every item, but each pantry name is read once and an ingredient is only compared with items sharing a word with it.
/// Build it once per pantry list and throw it away.
class PantryIndex {
  PantryIndex(List<PantryItem> pantry) : _entries = _entriesOf(pantry) {
    for (final _Entry e in _entries) {
      (_byFirstWord[e.name.words.first] ??= <_Entry>[]).add(e);
      for (final String w in e.name.words.toSet()) {
        (_byWord[w] ??= <_Entry>[]).add(e);
      }
    }
  }

  static List<_Entry> _entriesOf(List<PantryItem> pantry) => <_Entry>[
        for (int i = 0; i < pantry.length; i++) _Entry(i, pantry[i], PantryLogic.nameOf(pantry[i].name)),
      ].where((_Entry it) => it.name.words.isNotEmpty).toList();

  final List<_Entry> _entries;
  final Map<String, List<_Entry>> _byFirstWord = <String, List<_Entry>>{};
  final Map<String, List<_Entry>> _byWord = <String, List<_Entry>>{};
  final Map<String, PantryMark> _marks = <String, PantryMark>{};

  int _comparisons = 0;

  /// Pairs of names compared; tests use it to prove the index, not the pantry size, decides the work. Kotlin
  /// `internal var comparisons: Long` with a private setter.
  @visibleForTesting
  int get comparisons => _comparisons;

  static const int _maxMarks = 16384;

  void _forEachMatch(String ingredientName, void Function(_Entry) action) {
    final PantryLogicName name = PantryLogic.nameOf(ingredientName);
    if (name.words.isEmpty) return;
    final String first = name.words.first;
    // A match means one word list sits inside the other: either the item's first word is one of ours, or our first
    // word is one of the item's.
    final Set<_Entry> candidates = <_Entry>{};
    for (final String w in name.words) {
      final List<_Entry>? byFirst = _byFirstWord[w];
      if (byFirst != null) candidates.addAll(byFirst);
    }
    final List<_Entry>? byWord = _byWord[first];
    if (byWord != null) candidates.addAll(byWord);
    for (final _Entry e in candidates) {
      _comparisons++;
      if (PantryLogic.matchNames(e.name, name)) action(e);
    }
  }

  /// Every item [ingredientName] matches, in pantry order.
  List<PantryItem> matching(String ingredientName) {
    final List<_Entry> found = <_Entry>[];
    _forEachMatch(ingredientName, found.add);
    return List<PantryItem>.unmodifiable(sortedBy(found, (_Entry it) => it.order).map((_Entry it) => it.item));
  }

  /// The fullest level among the matching items, or null when nothing matches.
  PantryLevel? _bestLevel(String ingredientName) {
    PantryLevel? best;
    _forEachMatch(ingredientName, (_Entry e) {
      final PantryLevel? b = best;
      if (b == null || e.item.level.index < b.index) best = e.item.level;
    });
    return best;
  }

  /// See [PantryLogic.mark]; each distinct name is worked out once.
  PantryMark mark(String name) {
    final PantryMark? known = _marks[name];
    if (known != null) return known;
    final PantryMark mark;
    if (name.kotlinIsBlank) {
      mark = PantryMark.unknown;
    } else if (PantryLogic.isAssumed(name)) {
      mark = PantryMark.haveIt;
    } else {
      mark = switch (_bestLevel(name)) {
        PantryLevel.full || PantryLevel.half => PantryMark.haveIt,
        PantryLevel.low => PantryMark.low,
        PantryLevel.out || null => PantryMark.need,
      };
    }
    if (_marks.length < _maxMarks) _marks[name] = mark;
    return mark;
  }
}
