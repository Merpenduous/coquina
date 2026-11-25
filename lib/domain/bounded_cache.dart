// Port of domain/BoundedCache.kt (Kotlin `internal`; used by the grocery and pantry packages).
//
// Kotlin uses an access-ordered LinkedHashMap with removeEldestEntry. Dart's LinkedHashMap has no access order, and
// evicting its first key after many removals scans the removed slots, so this keeps the same order in a linked list
// plus a hash index: every operation is O(1). A Dart isolate is single-threaded, so there is no lock.
import 'dart:collection';

final class _Entry<V extends Object> extends LinkedListEntry<_Entry<V>> {
  _Entry(this.key, this.value);

  final String key;
  V value;
}

/// A least-recently-used memo of text -> something worked out from that text. Never holds more than `max` entries,
/// and never keeps a text longer than `maxKeyLength` (pasted page junk), so it cannot grow with the box.
///
/// Kotlin `BoundedCache<V>(max = 10, maxKeyLength = 5)` is Dart `BoundedCache<V>(10, maxKeyLength: 5)`.
final class BoundedCache<V extends Object> {
  BoundedCache(this.max, {this.maxKeyLength = 200});

  /// The most entries kept (Kotlin `private val max`; read-only here).
  final int max;

  /// The longest key kept (Kotlin `private val maxKeyLength`; read-only here).
  final int maxKeyLength;
  final HashMap<String, _Entry<V>> _index = HashMap<String, _Entry<V>>();

  /// Least recently used first.
  final LinkedList<_Entry<V>> _order = LinkedList<_Entry<V>>();
  int _computed = 0;

  /// How many times a value had to be worked out; tests use it to prove work is linear.
  int get computeCount => _computed;

  int get size => _index.length;

  /// The remembered value for [key], or [compute]'s answer (remembered when the key is short enough).
  V get(String key, V Function(String) compute) {
    final V? hit = lookup(key);
    if (hit != null) return hit;
    final V value = compute(key);
    store(key, value);
    return value;
  }

  /// Kotlin `@PublishedApi internal fun lookup`: a hit becomes the most recently used entry.
  V? lookup(String key) {
    final _Entry<V>? e = _index[key];
    if (e == null) return null;
    e.unlink();
    _order.add(e);
    return e.value;
  }

  /// Kotlin `@PublishedApi internal fun store`: counts one computation, and remembers the value unless [key] is longer
  /// than `maxKeyLength`. A new key past `max` entries evicts the least recently used one (only a new key does, as
  /// with LinkedHashMap.removeEldestEntry).
  void store(String key, V value) {
    _computed++;
    if (key.length > maxKeyLength) return;
    final _Entry<V>? e = _index[key];
    if (e != null) {
      e.value = value;
      e.unlink();
      _order.add(e);
      return;
    }
    final _Entry<V> added = _Entry<V>(key, value);
    _index[key] = added;
    _order.add(added);
    if (_index.length > max) {
      final _Entry<V> eldest = _order.first;
      eldest.unlink();
      _index.remove(eldest.key);
    }
  }

  void clear() {
    _index.clear();
    _order.clear();
  }
}
