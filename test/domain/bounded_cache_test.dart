// Tests for lib/domain/bounded_cache.dart. `rememberedNamesAreBounded` is the cache half of the Kotlin
// PantrySpeedTest.rememberedNames_areBounded (its GroceryMerger.keys half belongs to the grocery port); the rest pins the
// access-ordered LinkedHashMap behaviour BoundedCache.kt relies on.
import 'package:coquina/domain/bounded_cache.dart';
import 'package:test/test.dart';

void main() {
  // PantrySpeedTest.rememberedNames_areBounded (cache part), same inputs and expectations.
  test('rememberedNamesAreBounded', () {
    final BoundedCache<String> cache = BoundedCache<String>(10, maxKeyLength: 5);
    for (int i = 0; i < 100; i++) {
      cache.get('k$i', (String it) => it);
    }
    expect(cache.size, 10);
    cache.get('much too long', (_) => 'v');
    expect(cache.size, 10);
    expect(cache.get('k99', (_) => 'worked out again'), 'k99');
  });

  test('a hit is not worked out again; a miss and a too-long key are, every time', () {
    final BoundedCache<String> cache = BoundedCache<String>(4, maxKeyLength: 3);
    int calls = 0;
    String up(String s) {
      calls++;
      return s.toUpperCase();
    }

    expect(cache.get('ab', up), 'AB');
    expect(cache.get('ab', up), 'AB');
    expect(calls, 1);
    expect(cache.computeCount, 1);
    expect(cache.get('abcd', up), 'ABCD');
    expect(cache.get('abcd', up), 'ABCD');
    expect(calls, 3);
    expect(cache.computeCount, 3);
    expect(cache.size, 1);
    expect(cache.lookup('abcd'), isNull);
  });

  test('evicts the least recently USED entry, and reading an entry counts as using it', () {
    final BoundedCache<int> cache = BoundedCache<int>(3);
    cache.get('a', (_) => 1);
    cache.get('b', (_) => 2);
    cache.get('c', (_) => 3);
    expect(cache.lookup('a'), 1); // a is now the most recent; b is the eldest
    cache.get('d', (_) => 4);
    expect(cache.size, 3);
    expect(cache.lookup('b'), isNull);
    expect(<int?>[cache.lookup('a'), cache.lookup('c'), cache.lookup('d')], <int?>[1, 3, 4]);
  });

  test('storing a key that is already there replaces its value, moves it last and evicts nothing', () {
    final BoundedCache<int> cache = BoundedCache<int>(2);
    cache.store('a', 1);
    cache.store('b', 2);
    cache.store('a', 10); // a becomes the most recent
    expect(cache.size, 2);
    cache.store('c', 3); // evicts b, the eldest
    expect(cache.lookup('b'), isNull);
    expect(cache.lookup('a'), 10);
    expect(cache.lookup('c'), 3);
    expect(cache.computeCount, 4);
  });

  test('max 0 keeps nothing; clear empties it but keeps the count', () {
    final BoundedCache<int> none = BoundedCache<int>(0);
    expect(none.get('a', (_) => 1), 1);
    expect(none.size, 0);
    final BoundedCache<int> cache = BoundedCache<int>(5);
    cache.get('a', (_) => 1);
    cache.get('b', (_) => 2);
    cache.clear();
    expect(cache.size, 0);
    expect(cache.lookup('a'), isNull);
    expect(cache.computeCount, 2);
  });

  test('stays bounded and fast over many distinct keys', () {
    final BoundedCache<String> cache = BoundedCache<String>(8192);
    final Stopwatch watch = Stopwatch()..start();
    for (int i = 0; i < 200000; i++) {
      cache.get('thing $i', (String s) => s);
      cache.get('thing ${i ~/ 2}', (String s) => s);
    }
    expect(cache.size, 8192);
    expect(watch.elapsed, lessThan(const Duration(seconds: 10))); // a generous benchmark, not a parity check
  });
}
