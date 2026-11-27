// Todd's change (1.0.20): safer grocery merging (feedback k1Iiw3uLiDQEtbX0165L). Sums within one unit family read
// in the cleanest unit; different families never merge; a bought line is never re-opened or added to.
import 'package:coquina/domain/grocery/grocery.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:test/test.dart';

GroceryItem _item(String id, String key, double? amount, {MeasureUnit? unit, double? max, bool checked = false}) =>
    GroceryItem(id, key, key, amount: amount == null ? null : Amount(amount, max), unit: unit, checked: checked);

GroceryItem _one(List<GroceryItem> merged) {
  expect(merged, hasLength(1));
  return merged.single;
}

void main() {
  List<GroceryItem> merge(GroceryItem a, GroceryItem b) => GroceryMerger.merge(<GroceryItem>[a], <GroceryItem>[b]);

  group('within a family the sum reads in the cleanest unit', () {
    test('3 tsp is 1 tbsp', () {
      final GroceryItem m = _one(merge(_item('a', 'cumin', 1, unit: MeasureUnit.tsp), _item('b', 'cumin', 2, unit: MeasureUnit.tsp)));
      expect(m.unit, MeasureUnit.tbsp);
      expect(m.amount!.min, closeTo(1, 1e-9));
      expect(GroceryMerger.display(m), 'cumin, 1 tbsp');
    });

    test('4 tbsp is ¼ cup; 2 tbsp stays 2 tbsp', () {
      final GroceryItem m = _one(merge(_item('a', 'oil', 3, unit: MeasureUnit.tbsp), _item('b', 'oil', 1, unit: MeasureUnit.tbsp)));
      expect(m.unit, MeasureUnit.cup);
      expect(m.amount!.min, closeTo(0.25, 1e-9));
      final GroceryItem two = _one(merge(_item('a', 'oil', 1, unit: MeasureUnit.tbsp), _item('b', 'oil', 1, unit: MeasureUnit.tbsp)));
      expect(two.unit, MeasureUnit.tbsp);
      expect(two.amount!.min, closeTo(2, 1e-9));
    });

    test('tbsp + tsp that is not even stays in tsp; 1 cup + 2 tbsp is still 1⅛ cups', () {
      final GroceryItem m = _one(merge(_item('a', 'salt', 1, unit: MeasureUnit.tbsp), _item('b', 'salt', 1, unit: MeasureUnit.tsp)));
      expect(m.unit, MeasureUnit.tsp);
      expect(m.amount!.min, closeTo(4, 1e-9));
      final GroceryItem milk = _one(merge(_item('a', 'milk', 1, unit: MeasureUnit.cup), _item('b', 'milk', 2, unit: MeasureUnit.tbsp)));
      expect(milk.unit, MeasureUnit.cup);
      expect(milk.amount!.min, closeTo(1.125, 1e-9));
    });

    test('nothing even: the Kotlin rule (the larger unit)', () {
      final GroceryItem m = _one(merge(_item('a', 'milk', 1, unit: MeasureUnit.cup), _item('b', 'milk', 1, unit: MeasureUnit.tsp)));
      expect(m.unit, MeasureUnit.cup);
      expect(m.amount!.min, closeTo(1 + 1 / 48, 1e-6));
    });

    test('16 oz is 1 lb; 8 oz + 4 oz stays 12 oz; 1 lb + 8 oz is 1½ lb', () {
      final GroceryItem lb = _one(merge(_item('a', 'beef', 8, unit: MeasureUnit.oz), _item('b', 'beef', 8, unit: MeasureUnit.oz)));
      expect((lb.unit, lb.amount!.min), (MeasureUnit.lb, 1.0));
      final GroceryItem oz = _one(merge(_item('a', 'beef', 8, unit: MeasureUnit.oz), _item('b', 'beef', 4, unit: MeasureUnit.oz)));
      expect((oz.unit, oz.amount!.min), (MeasureUnit.oz, 12.0));
      final GroceryItem mix = _one(merge(_item('a', 'beef', 1, unit: MeasureUnit.lb), _item('b', 'beef', 8, unit: MeasureUnit.oz)));
      expect(mix.unit, MeasureUnit.lb);
      expect(mix.amount!.min, closeTo(1.5, 1e-9));
    });

    test('g/kg and ml/l', () {
      final GroceryItem kg = _one(merge(_item('a', 'flour', 500, unit: MeasureUnit.g), _item('b', 'flour', 1, unit: MeasureUnit.kg)));
      expect(kg.unit, MeasureUnit.kg);
      expect(kg.amount!.min, closeTo(1.5, 1e-9));
      final GroceryItem g = _one(merge(_item('a', 'flour', 200, unit: MeasureUnit.g), _item('b', 'flour', 150, unit: MeasureUnit.g)));
      expect((g.unit, g.amount!.min), (MeasureUnit.g, 350.0));
      final GroceryItem l = _one(merge(_item('a', 'stock', 750, unit: MeasureUnit.ml), _item('b', 'stock', 250, unit: MeasureUnit.ml)));
      expect(l.unit, MeasureUnit.l);
      expect(l.amount!.min, closeTo(1, 1e-9));
    });

    test('ranges: both ends must come out even', () {
      final GroceryItem m =
          _one(merge(_item('a', 'oil', 1, unit: MeasureUnit.tbsp, max: 2), _item('b', 'oil', 3, unit: MeasureUnit.tsp)));
      expect(m.unit, MeasureUnit.tbsp);
      expect(m.amount!.min, closeTo(2, 1e-9));
      expect(m.amount!.max, closeTo(3, 1e-9));
    });
  });

  test('different families never merge', () {
    expect(merge(_item('a', 'butter', 1, unit: MeasureUnit.cup), _item('b', 'butter', 100, unit: MeasureUnit.g)), hasLength(2));
    expect(merge(_item('a', 'butter', 1, unit: MeasureUnit.tbsp), _item('b', 'butter', 2, unit: MeasureUnit.oz)), hasLength(2));
  });

  group('bought lines', () {
    test('a new need never goes into a bought line: its own unchecked line, only the new amount', () {
      final GroceryItem bought = _item('a', 'cumin', 1, unit: MeasureUnit.tsp, checked: true);
      final List<GroceryItem> merged = merge(bought, _item('b', 'cumin', 2, unit: MeasureUnit.tsp));
      expect(merged, hasLength(2));
      expect(merged[0], bought); // untouched: still bought, same amount
      expect(merged[1].checked, isFalse);
      expect(merged[1].amount!.min, 2);
    });

    test('a second need goes into the new open line, not the bought one', () {
      final GroceryItem bought = _item('a', 'egg', 2, checked: true);
      final List<GroceryItem> merged =
          GroceryMerger.merge(<GroceryItem>[bought], <GroceryItem>[_item('b', 'egg', 1), _item('c', 'egg', 3)]);
      expect(merged, hasLength(2));
      expect(merged[0], bought);
      expect(merged[1].checked, isFalse);
      expect(merged[1].amount!.min, 4);
    });

    test('an incoming line that is already bought is never summed into an open line', () {
      final GroceryItem open = _item('a', 'egg', 2);
      final GroceryItem boughtIn = _item('b', 'egg', 6, checked: true);
      final List<GroceryItem> merged = merge(open, boughtIn);
      expect(merged, <GroceryItem>[open, boughtIn]);
    });
  });
}
