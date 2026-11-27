// Parity sweep for grocery.dart and meijer_search.dart against the real Kotlin Grocery.kt and MeijerSearch.kt (not a
// port of a Kotlin test class).
//
// grocery_parity.json was written on 2026-11-24 by a Java harness that called GroceryMerger (keyOf, singular,
// fromRecipe, merge, display, shareText, skipPantry), AisleCategorizer.categorize and MeijerSearch (queryFor, url) in
// the domain classes compiled read-only with kotlinc 2.4.21 (kotlin-stdlib 2.4.21), run on JDK 21.0.13. The strings are
// the same 3,482 as parsing_parity.json (test lines, real-world lines, Unicode case/space/NFD variants). Grocery items
// were generated at random (fixed seed): names that share keys, every unit, free units in assorted spellings, ranges,
// checked/manual rows, notes and sources; results are compared through Kotlin's data-class `toString()`, which prints
// doubles with `Double.toString()` (bit-exact). fromRecipe ids are random UUIDs in both, so they are blanked.
//
// skipPantry also runs the pantry package (PantryIndex). Run a larger file by pointing the GROCERY_PARITY_FILE
// environment variable at it.
import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:coquina/domain/grocery/grocery.dart';
import 'package:coquina/domain/grocery/meijer_search.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:test/test.dart';

const DeepCollectionEquality _deep = DeepCollectionEquality();

bool _isError(Object? expected) => expected is Map<String, Object?> && expected.containsKey('error');

Object? _guard(Object? Function() f) {
  try {
    return f();
  } on Object catch (e) {
    return <String, Object?>{'error': e.runtimeType.toString()};
  }
}

List<String> _strs(Object? v) => (v! as List<Object?>).cast<String>();

GroceryItem _item(Object? json) => GroceryItem.fromJson(json! as Map<String, Object?>);

List<GroceryItem> _items(Object? json) => (json! as List<Object?>).map(_item).toList();

List<String> _toStrings(List<GroceryItem> xs) => xs.map((GroceryItem it) => it.toString()).toList();

List<String> _noIds(List<GroceryItem> xs) => xs.map((GroceryItem it) => it.copyWith(id: '').toString()).toList();

void main() {
  final String path = Platform.environment['GROCERY_PARITY_FILE'] ?? 'test/domain/grocery/grocery_parity.json';
  final Map<String, Object?> data = jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
  List<Map<String, Object?>> rows(String key) => (data[key]! as List<Object?>).cast<Map<String, Object?>>();

  void check(String key, String? Function(Map<String, Object?> row) mismatch) {
    final List<Map<String, Object?>> all = rows(key);
    expect(all, isNotEmpty);
    final List<String> bad = <String>[];
    for (final Map<String, Object?> row in all) {
      final String? m = mismatch(row);
      if (m != null) bad.add(m);
    }
    expect(bad.take(25).toList(), isEmpty, reason: '$key: ${bad.length} of ${all.length} differ from Kotlin');
  }

  /// [field] of every row of [key], against [actual] of that row.
  void checkField(String key, String field, Object? Function(Map<String, Object?> row) actual) {
    check(key, (Map<String, Object?> row) {
      final Object? expected = row[field];
      final Object? got = _guard(() => actual(row));
      if (_isError(expected) ? _isError(got) : !_isError(got) && _deep.equals(expected, got)) return null;
      final Map<String, Object?> input = Map<String, Object?>.of(row)..remove(field);
      return '$key.$field(${jsonEncode(input)}): Kotlin ${jsonEncode(expected)}, Dart ${jsonEncode(got)}';
    });
  }

  String s(Map<String, Object?> row) => row['s']! as String;

  test('GroceryMerger.keyOf and singular match Kotlin', () {
    checkField('strings', 'keyOf', (Map<String, Object?> r) => GroceryMerger.keyOf(s(r)));
    checkField('strings', 'singular', (Map<String, Object?> r) => GroceryMerger.singular(s(r)));
  });

  test('AisleCategorizer.categorize matches Kotlin', () {
    checkField('strings', 'categorize', (Map<String, Object?> r) => AisleCategorizer.categorize(s(r)).wire);
  });

  test('MeijerSearch.queryFor and url match Kotlin', () {
    // Deliberate deviation (meijer_search.dart): a no-break space is read as a space first, which Kotlin's copy-slipped
    // `replace(' ', ' ')` meant to do. queryFor rows holding U+00A0 must give what the same text with plain spaces
    // gives; every other row must equal Kotlin.
    bool nbsp(Map<String, Object?> r) => s(r).contains(' ');
    String plain(Map<String, Object?> r) => s(r).replaceAll(' ', ' ');
    // Todd's change (1.0.2): a line the parser now reads as sized containers ("1 x 400g tin chopped tomatoes" ->
    // "chopped tomatoes") is skipped: Kotlin searched for "x 400g tin chopped tomatoes".
    checkField('strings', 'queryFor',
        (Map<String, Object?> r) => IngredientParser.changedFromKotlin(s(r))
            ? r['queryFor']
            : nbsp(r) ? (MeijerSearch.queryFor(s(r)) == MeijerSearch.queryFor(plain(r)) ? r['queryFor'] : 'NBSP rule broken') : MeijerSearch.queryFor(s(r)));
    // url() encodes the item text as typed (it does not go through queryFor), so it still equals Kotlin everywhere.
    checkField('strings', 'url', (Map<String, Object?> r) => MeijerSearch.url(s(r)));
    expect(<Object?>[for (final Map<String, Object?> r in rows('strings')) if (nbsp(r)) r].length, greaterThan(0),
        reason: 'the sweep should still hold no-break-space rows');
  });

  test('GroceryMerger.fromRecipe of a bare name matches Kotlin (display name, key, aisle, water skipped)', () {
    // Kotlin wrote [name, key, category] per item: everything else of such an item is fixed (no amount, from "R").
    checkField('strings', 'fromName', (Map<String, Object?> r) {
      final Recipe recipe = Recipe('R', 'R', ingredients: <Ingredient>[Ingredient(s(r), name: s(r))]);
      return <Object?>[
        for (final GroceryItem it in GroceryMerger.fromRecipe(recipe))
          if (it.amount == null && it.unit == null && it.unitText == null && it.fromRecipes.length == 1)
            <Object?>[it.name, it.key, it.category.wire]
          else
            'unexpected item $it',
      ];
    });
  });

  test('GroceryMerger.fromRecipe of parsed lines matches Kotlin', () {
    checkField('recipes', 'items', (Map<String, Object?> r) {
      final List<Ingredient> ings = _strs(r['lines']).map(IngredientParser.parse).toList();
      final String title = r['title']! as String;
      final Recipe recipe = Recipe(title, title, ingredients: ings);
      return _noIds(GroceryMerger.fromRecipe(recipe, (r['factor']! as num).toDouble(), r['source'] as String?));
    });
  });

  test('GroceryMerger.merge matches Kotlin', () {
    // Todd's change (1.0.20), deliberate deviation: an incoming row that is already checked (bought) is added as it is,
    // where Kotlin summed it into an open line. A row that differs from Kotlin passes only when it has such a row,
    // every such row is in the result unchanged, and the rest is exactly the merge without them.
    int deviations = 0;
    checkField('merges', 'merged', (Map<String, Object?> r) {
      final List<GroceryItem> existing = _items(r['existing']);
      final List<GroceryItem> incoming = _items(r['incoming']);
      final List<String> got = _toStrings(GroceryMerger.merge(existing, incoming));
      if (_deep.equals(got, r['merged'])) return got;
      final List<GroceryItem> bought = incoming.where((GroceryItem it) => it.checked).toList();
      if (bought.isEmpty) return got;
      final List<String> boughtText = _toStrings(bought);
      final List<String> rest = <String>[...got];
      for (final String b in boughtText) {
        if (!rest.remove(b)) return got;
      }
      final List<String> without =
          _toStrings(GroceryMerger.merge(existing, incoming.where((GroceryItem it) => !it.checked).toList()));
      if (!_deep.equals(rest, without)) return got;
      deviations++;
      return r['merged'];
    });
    if (!Platform.environment.containsKey('GROCERY_PARITY_FILE')) {
      expect(deviations, 3, reason: 'the 2026-11-24 sweep has 3 such rows');
    }
  });

  test('GroceryMerger.display matches Kotlin', () {
    checkField('displays', 'us', (Map<String, Object?> r) => GroceryMerger.display(_item(r['item'])));
    checkField('displays', 'metric',
        (Map<String, Object?> r) => GroceryMerger.display(_item(r['item']), UnitSystem.metric));
  });

  test('GroceryMerger.shareText matches Kotlin', () {
    checkField('shares', 'us', (Map<String, Object?> r) => GroceryMerger.shareText(_items(r['items'])));
    checkField('shares', 'metric',
        (Map<String, Object?> r) => GroceryMerger.shareText(_items(r['items']), UnitSystem.metric));
  });

  test('GroceryMerger.skipPantry matches Kotlin', () {
    List<PantryItem> pantry(Map<String, Object?> r) => <PantryItem>[
          for (final Map<String, Object?> p in (r['pantry']! as List<Object?>).cast<Map<String, Object?>>())
            PantryItem(p['id']! as String, p['name']! as String, level: PantryLevel.fromWire(p['level']! as String)!),
        ];
    checkField('skips', 'toBuy',
        (Map<String, Object?> r) => _toStrings(GroceryMerger.skipPantry(_items(r['items']), pantry(r)).$1));
    checkField('skips', 'skipped',
        (Map<String, Object?> r) => _toStrings(GroceryMerger.skipPantry(_items(r['items']), pantry(r)).$2));
  });

  test('the sweep covers the cases it claims', () {
    expect(rows('strings').length, greaterThan(3000));
    expect(rows('merges').length, greaterThan(50));
    expect(rows('displays').length, greaterThan(100));
    expect(rows('skips').length, greaterThan(30));
    expect(rows('recipes').length, greaterThan(30));
  });
}
