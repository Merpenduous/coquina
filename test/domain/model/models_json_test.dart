// Round-trip tests for every @Serializable model in Models.kt (not a port of a Kotlin test class). The expected JSON
// strings were written by the real Kotlin classes (Models.kt compiled with the serialization plugin 2.4.21,
// kotlinx-serialization-json 1.13.0, JDK 21) on 2026-11-24 with Room's and sync's Json settings.
import 'dart:convert';

import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/course.dart';
import 'package:coquina/domain/model/meal_slot.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:test/test.dart';

Map<String, Object?> _parse(String text) => jsonDecode(text) as Map<String, Object?>;

/// Encodes [value] both ways, checks the exact Kotlin text, and decodes both texts back to [value].
void _roundTrip<T>(
  T value,
  Map<String, Object?> Function(T, bool encodeDefaults) toJson,
  T Function(Map<String, Object?>) fromJson, {
  required String room,
  required String full,
}) {
  final String roomText = kotlinJsonEncode(toJson(value, false));
  final String fullText = kotlinJsonEncode(toJson(value, true));
  expect(roomText, room, reason: 'Room JSON (encodeDefaults = false)');
  expect(fullText, full, reason: 'sync field map (encodeDefaults = true)');
  expect(fromJson(_parse(roomText)), value, reason: 'decode Room JSON');
  expect(fromJson(_parse(fullText)), value, reason: 'decode sync JSON');
}

Matcher get _fails => throwsA(isA<SerializationException>());

void main() {
  group('Amount', () {
    Map<String, Object?> enc(Amount a, bool d) => a.toJson(encodeDefaults: d);

    test('round trips', () {
      _roundTrip(const Amount(1.0), enc, Amount.fromJson, room: '{"min":1.0}', full: '{"min":1.0,"max":null}');
      _roundTrip(const Amount(1.0E7, 0.0001), enc, Amount.fromJson,
          room: '{"min":1.0E7,"max":1.0E-4}', full: '{"min":1.0E7,"max":1.0E-4}');
      _roundTrip(const Amount(-0.0, 2.5), enc, Amount.fromJson,
          room: '{"min":-0.0,"max":2.5}', full: '{"min":-0.0,"max":2.5}');
    });

    test('decodes ints and quoted numbers as doubles; min is required', () {
      expect(Amount.fromJson(_parse('{"min":2,"max":3}')), const Amount(2.0, 3.0));
      expect(Amount.fromJson(_parse('{"min":"2.5"}')), const Amount(2.5));
      expect(() => Amount.fromJson(_parse('{"max":3.0}')), _fails);
    });

    test('behaviour and equality like the data class', () {
      expect(const Amount(1.0, 1.0).isRange, isFalse);
      expect(const Amount(1.0, 2.0).isRange, isTrue);
      expect(const Amount(1.0).isRange, isFalse);
      expect(const Amount(1.5, 2.0).times(3.0), const Amount(4.5, 6.0));
      expect(const Amount(0.0) == const Amount(-0.0), isFalse);
      expect(const Amount(double.nan) == const Amount(double.nan), isTrue);
      expect(const Amount(1.0E7).toString(), 'Amount(min=1.0E7, max=null)');
      expect(const Amount(1.0, 2.0).copyWith(max: null), const Amount(1.0));
    });
  });

  group('Ingredient', () {
    Map<String, Object?> enc(Ingredient i, bool d) => i.toJson(encodeDefaults: d);

    test('round trips; name equal to raw is a default', () {
      _roundTrip(const Ingredient('2 eggs'), enc, Ingredient.fromJson,
          room: '{"raw":"2 eggs"}',
          full: '{"raw":"2 eggs","amount":null,"unit":null,"unitText":null,"name":"2 eggs","note":null,"section":null}');
      _roundTrip(
        const Ingredient('1 1/2 cups flour, sifted',
            amount: Amount(1.5), unit: MeasureUnit.cup, name: 'flour', note: 'sifted', section: 'For the cake'),
        enc,
        Ingredient.fromJson,
        room: '{"raw":"1 1/2 cups flour, sifted","amount":{"min":1.5},"unit":"CUP","name":"flour","note":"sifted",'
            '"section":"For the cake"}',
        full: '{"raw":"1 1/2 cups flour, sifted","amount":{"min":1.5,"max":null},"unit":"CUP","unitText":null,'
            '"name":"flour","note":"sifted","section":"For the cake"}',
      );
      _roundTrip(
        const Ingredient('3 cloves garlic', amount: Amount(3.0, 4.0), unitText: 'cloves', name: 'garlic'),
        enc,
        Ingredient.fromJson,
        room: '{"raw":"3 cloves garlic","amount":{"min":3.0,"max":4.0},"unitText":"cloves","name":"garlic"}',
        full: '{"raw":"3 cloves garlic","amount":{"min":3.0,"max":4.0},"unit":null,"unitText":"cloves","name":"garlic",'
            '"note":null,"section":null}',
      );
    });

    test('missing name means raw; null name, unknown or lower-case units fail', () {
      final Ingredient i = Ingredient.fromJson(_parse('{"raw":"2 eggs"}'));
      expect(i.name, '2 eggs');
      expect(i.toString(), 'Ingredient(raw=2 eggs, amount=null, unit=null, unitText=null, name=2 eggs, note=null, section=null)');
      expect(() => Ingredient.fromJson(_parse('{"raw":"2 eggs","name":null}')), _fails);
      expect(() => Ingredient.fromJson(_parse('{"raw":"x","unit":"PINCH"}')), _fails);
      expect(() => Ingredient.fromJson(_parse('{"raw":"x","unit":"cup"}')), _fails);
    });

    test('copyWith keeps name when raw changes, and can null a field', () {
      const Ingredient i = Ingredient('1 cup milk', name: 'milk', note: 'warm');
      expect(i.copyWith(raw: '2 cups milk').name, 'milk');
      expect(i.copyWith(note: null).note, isNull);
      expect(i.copyWith().note, 'warm');
    });
  });

  group('Step', () {
    Map<String, Object?> enc(Step s, bool d) => s.toJson(encodeDefaults: d);

    test('round trips', () {
      _roundTrip(const Step('Mix.'), enc, Step.fromJson,
          room: '{"text":"Mix."}',
          full: '{"text":"Mix.","section":null,"ingredientRefs":[],"detail":null,"highlights":[]}');
      const Step s = Step('Bake 10 to 12 min.',
          section: 'Bake', ingredientRefs: <int>[0, 2], detail: 'flour, oats', highlights: <String>['10 to 12 min']);
      const String both = '{"text":"Bake 10 to 12 min.","section":"Bake","ingredientRefs":[0,2],"detail":"flour, oats",'
          '"highlights":["10 to 12 min"]}';
      _roundTrip(s, enc, Step.fromJson, room: both, full: both);
    });

    test('ingredientRefs must be ints', () {
      expect(() => Step.fromJson(_parse('{"text":"x","ingredientRefs":[1.5]}')), _fails);
      expect(() => Step.fromJson(_parse('{"text":"x","ingredientRefs":null}')), _fails);
    });
  });

  group('Recipe', () {
    Map<String, Object?> enc(Recipe r, bool d) => r.toJson(encodeDefaults: d);

    const String defaultsTail = '"courses":[],"favorite":false,"rating":null,"notes":"","boxId":"my-box","cookedCount":0,'
        '"createdAt":0,"updatedAt":0}';

    test('round trips with every default', () {
      _roundTrip(
        const Recipe('r1', 'Soup'),
        enc,
        Recipe.fromJson,
        room: '{"id":"r1","title":"Soup"}',
        full: '{"id":"r1","title":"Soup","description":"","photo":null,"photoRef":null,"prepMinutes":null,'
            '"cookMinutes":null,"totalMinutes":null,"servings":null,"yieldText":null,"sourceUrl":null,"sourceName":null,'
            '"ingredients":[],"steps":[],"simplifiedSteps":null,"tags":[],$defaultsTail',
      );
    });

    test('round trips with every field set (courses written normalized)', () {
      const Recipe r = Recipe(
        'r2',
        'Frittata',
        description: 'Eggs "and" greens\n',
        photo: 'https://x.test/p.jpg',
        photoRef: 'users/u/recipes/r2/abc.jpg',
        prepMinutes: 10,
        cookMinutes: 20,
        servings: 4,
        yieldText: 'Makes 8 wedges',
        sourceUrl: 'https://x.test/f',
        sourceName: 'X',
        ingredients: <Ingredient>[Ingredient('6 eggs', amount: Amount(6.0), name: 'eggs')],
        steps: <Step>[Step('Whisk.', ingredientRefs: <int>[0])],
        simplifiedSteps: <Step>[Step('Whisk and bake.', detail: 'eggs')],
        tags: <String>['Breakfast', 'Quick'],
        courses: <Course>[Course.breakfast, Course.lunch],
        favorite: true,
        rating: 5,
        notes: 'Good',
        boxId: 'group-1',
        cookedCount: 3,
        createdAt: 1700000000000,
        updatedAt: 1700000000001,
      );
      _roundTrip(
        r,
        enc,
        Recipe.fromJson,
        room: r'{"id":"r2","title":"Frittata","description":"Eggs \"and\" greens\n","photo":"https://x.test/p.jpg",'
            '"photoRef":"users/u/recipes/r2/abc.jpg","prepMinutes":10,"cookMinutes":20,"servings":4,'
            '"yieldText":"Makes 8 wedges","sourceUrl":"https://x.test/f","sourceName":"X",'
            '"ingredients":[{"raw":"6 eggs","amount":{"min":6.0},"name":"eggs"}],'
            '"steps":[{"text":"Whisk.","ingredientRefs":[0]}],"simplifiedSteps":[{"text":"Whisk and bake.","detail":"eggs"}],'
            '"tags":["Breakfast","Quick"],"courses":["BREAKFAST","LUNCH"],"favorite":true,"rating":5,"notes":"Good",'
            '"boxId":"group-1","cookedCount":3,"createdAt":1700000000000,"updatedAt":1700000000001}',
        full: r'{"id":"r2","title":"Frittata","description":"Eggs \"and\" greens\n","photo":"https://x.test/p.jpg",'
            '"photoRef":"users/u/recipes/r2/abc.jpg","prepMinutes":10,"cookMinutes":20,"totalMinutes":null,"servings":4,'
            '"yieldText":"Makes 8 wedges","sourceUrl":"https://x.test/f","sourceName":"X",'
            '"ingredients":[{"raw":"6 eggs","amount":{"min":6.0,"max":null},"unit":null,"unitText":null,"name":"eggs",'
            '"note":null,"section":null}],'
            '"steps":[{"text":"Whisk.","section":null,"ingredientRefs":[0],"detail":null,"highlights":[]}],'
            '"simplifiedSteps":[{"text":"Whisk and bake.","section":null,"ingredientRefs":[],"detail":"eggs",'
            '"highlights":[]}],'
            '"tags":["Breakfast","Quick"],"courses":["BREAKFAST","LUNCH"],"favorite":true,"rating":5,"notes":"Good",'
            '"boxId":"group-1","cookedCount":3,"createdAt":1700000000000,"updatedAt":1700000000001}',
      );
      // Unnormalized courses are written normalized (and so read back normalized).
      final Recipe messy = r.copyWith(courses: <Course>[Course.lunch, Course.breakfast, Course.lunch]);
      expect(kotlinJsonEncode(messy.toJson()), contains('"courses":["BREAKFAST","LUNCH"]'));
    });

    test('an empty simplifiedSteps is not the default (null is)', () {
      _roundTrip(
        const Recipe('r3', 'Empty simplified', simplifiedSteps: <Step>[]),
        enc,
        Recipe.fromJson,
        room: '{"id":"r3","title":"Empty simplified","simplifiedSteps":[]}',
        full: '{"id":"r3","title":"Empty simplified","description":"","photo":null,"photoRef":null,"prepMinutes":null,'
            '"cookMinutes":null,"totalMinutes":null,"servings":null,"yieldText":null,"sourceUrl":null,"sourceName":null,'
            '"ingredients":[],"steps":[],"simplifiedSteps":[],"tags":[],$defaultsTail',
      );
    });

    test('decoding: numbers typed strictly, nulls refused in non-null fields, unknown keys ignored', () {
      expect(() => Recipe.fromJson(_parse('{"id":"r","title":"t","servings":4.0}')), _fails);
      expect(Recipe.fromJson(_parse('{"id":"r","title":"t","servings":"4"}')).servings, 4);
      expect(() => Recipe.fromJson(_parse('{"id":"r","title":"t","tags":null}')), _fails);
      expect(() => Recipe.fromJson(_parse('{"id":"r","title":"t","favorite":null}')), _fails);
      expect(() => Recipe.fromJson(_parse('{"id":"r","title":"t","courses":null}')), _fails);
      expect(() => Recipe.fromJson(_parse('{"id":"r","title":"t","courses":["LUNCH",3]}')), _fails);
      expect(() => Recipe.fromJson(_parse('{"id":"r","title":"t","courses":["LUNCH",null]}')), _fails);
      expect(() => Recipe.fromJson(_parse('{"id":"r"}')), _fails);
      expect(() => Recipe.fromJson(_parse('{"id":"r","title":"t","cookedCount":3000000000}')), _fails);
      expect(Recipe.fromJson(_parse('{"id":"r","title":"t","createdAt":3000000000000}')).createdAt, 3000000000000);
      expect(() => Recipe.fromJson(_parse('{"id":"r","title":"t","tags":["a",1]}')), _fails);
      expect(Recipe.fromJson(_parse('{"id":"r","title":"t","isDeleted":true,"_ts":{"title":5}}')), const Recipe('r', 't'));
    });

    test('effectiveTotalMinutes, copyWith and toString like the data class', () {
      expect(const Recipe('a', 'a').effectiveTotalMinutes, isNull);
      expect(const Recipe('a', 'a', prepMinutes: 5).effectiveTotalMinutes, 5);
      expect(const Recipe('a', 'a', prepMinutes: 5, cookMinutes: 7).effectiveTotalMinutes, 12);
      expect(const Recipe('a', 'a', prepMinutes: 5, totalMinutes: 3).effectiveTotalMinutes, 3);
      expect(const Recipe('a', 'a', photo: 'p').copyWith(photo: null).photo, isNull);
      expect(const Recipe('a', 'a', photo: 'p').copyWith(title: 'b').photo, 'p');
      expect(
        const Recipe('r1', 'Soup',
                ingredients: <Ingredient>[Ingredient('1 cup x', amount: Amount(1.0), unit: MeasureUnit.cup)],
                courses: <Course>[Course.snacks])
            .toString(),
        'Recipe(id=r1, title=Soup, description=, photo=null, photoRef=null, prepMinutes=null, cookMinutes=null, '
        'totalMinutes=null, servings=null, yieldText=null, sourceUrl=null, sourceName=null, ingredients=[Ingredient(raw=1 '
        'cup x, amount=Amount(min=1.0, max=null), unit=CUP, unitText=null, name=1 cup x, note=null, section=null)], '
        'steps=[], simplifiedSteps=null, tags=[], courses=[SNACKS], favorite=false, rating=null, notes=, boxId=my-box, '
        'cookedCount=0, createdAt=0, updatedAt=0)',
      );
      final List<String> tags = <String>['x'];
      expect(const Recipe('a', 'a', tags: <String>['x']).hashCode, Recipe('a', 'a', tags: tags).hashCode);
      expect(const Recipe('a', 'a', tags: <String>['x']), Recipe('a', 'a', tags: tags));
    });
  });

  group('Box', () {
    test('round trips; every field is required', () {
      _roundTrip(const Box('b1', 'Family', true), (Box b, bool d) => b.toJson(encodeDefaults: d), Box.fromJson,
          room: '{"id":"b1","name":"Family","isGroup":true}', full: '{"id":"b1","name":"Family","isGroup":true}');
      expect(() => Box.fromJson(_parse('{"id":"b","name":"n"}')), _fails);
      expect(const Box('b', 'n', false).toString(), 'Box(id=b, name=n, isGroup=false)');
    });
  });

  group('PantryItem', () {
    Map<String, Object?> enc(PantryItem p, bool d) => p.toJson(encodeDefaults: d);

    test('round trips; fraction equal to level.topFraction is a default', () {
      _roundTrip(PantryItem('p1', 'Salt'), enc, PantryItem.fromJson,
          room: '{"id":"p1","name":"Salt"}',
          full: '{"id":"p1","name":"Salt","category":"OTHER","level":"FULL","note":null,"usesSinceRestock":0,"updatedAt":0,'
              '"fraction":1.0}');
      _roundTrip(
        PantryItem('p2', 'Flour',
            category: PantryCategory.baking, level: PantryLevel.half, note: 'About half', usesSinceRestock: 2, updatedAt: 99),
        enc,
        PantryItem.fromJson,
        room: '{"id":"p2","name":"Flour","category":"BAKING","level":"HALF","note":"About half","usesSinceRestock":2,'
            '"updatedAt":99}',
        full: '{"id":"p2","name":"Flour","category":"BAKING","level":"HALF","note":"About half","usesSinceRestock":2,'
            '"updatedAt":99,"fraction":0.66}',
      );
      _roundTrip(
        PantryItem('p3', 'Milk', category: PantryCategory.fridge, level: PantryLevel.low, fraction: 0.25),
        enc,
        PantryItem.fromJson,
        room: '{"id":"p3","name":"Milk","category":"FRIDGE","level":"LOW","fraction":0.25}',
        full: '{"id":"p3","name":"Milk","category":"FRIDGE","level":"LOW","note":null,"usesSinceRestock":0,"updatedAt":0,'
            '"fraction":0.25}',
      );
      _roundTrip(PantryItem('p4', 'Oil', level: PantryLevel.out, fraction: 0.0), enc, PantryItem.fromJson,
          room: '{"id":"p4","name":"Oil","level":"OUT"}',
          full: '{"id":"p4","name":"Oil","category":"OTHER","level":"OUT","note":null,"usesSinceRestock":0,"updatedAt":0,'
              '"fraction":0.0}');
      // The plugin compares a Double default with Double.compare: -0.0 is not the OUT default 0.0, so Kotlin writes it.
      expect(PantryItem('p5', 'Oil', level: PantryLevel.out, fraction: -0.0).toJson(encodeDefaults: false),
          containsPair('fraction', -0.0));
    });

    test('a missing fraction is the decoded level\'s top value; an int fraction reads as a double', () {
      expect(PantryItem.fromJson(_parse('{"id":"p","name":"Salt","level":"LOW"}')).fraction, 0.33);
      final PantryItem f = PantryItem.fromJson(_parse('{"id":"p","name":"Salt","fraction":0.5}'));
      expect(f.level, PantryLevel.full);
      expect(f.fraction, 0.5);
      final PantryItem i = PantryItem.fromJson(_parse('{"id":"p","name":"Salt","fraction":1}'));
      expect(i.fraction, isA<double>());
      expect(i, PantryItem('p', 'Salt'));
      expect(() => PantryItem.fromJson(_parse('{"id":"p","name":"Salt","level":"EMPTY"}')), _fails);
    });

    test('reconciled, withFraction, withLevel and toString', () {
      expect(PantryItem('p', 'Salt', level: PantryLevel.low, fraction: 0.9).reconciled().toString(),
          'PantryItem(id=p, name=Salt, category=OTHER, level=LOW, note=null, usesSinceRestock=0, updatedAt=0, fraction=0.33)');
      expect(PantryItem('p', 'Salt', fraction: 1.2).reconciled().fraction, 1.0);
      final PantryItem drawn = PantryItem('p', 'Salt').withFraction(0.30000000004);
      expect(drawn.level, PantryLevel.low);
      expect(drawn.fraction, 0.3);
      final PantryItem half = PantryItem('p', 'Salt').withLevel(PantryLevel.half);
      expect(half.fraction, 0.66);
      expect(PantryItem('p', 'Salt').copyWith(level: PantryLevel.out).fraction, 1.0, reason: 'copy keeps a stale fraction');
      final PantryItem same = PantryItem('p', 'Salt', fraction: 0.5);
      expect(identical(same.reconciled(), same), isFalse);
      expect(same.reconciled(), same.copyWith(fraction: 1.0), reason: '0.5 is not in FULL, so level wins');
    });

    test('PantryFraction.clamp rounds half up to 3 places', () {
      final List<double> got = <double>[
        for (final double v in <double>[double.nan, -0.5, 0.0, 0.3335, 0.6665, 0.0005, 0.0015, 1.5, 0.12345])
          PantryFraction.clamp(v),
      ];
      expect(got, <double>[1.0, 0.0, 0.0, 0.334, 0.667, 0.001, 0.002, 1.0, 0.123]);
    });
  });

  group('PantryLevel and the enums', () {
    test('next, topFraction, ofBars, ofFraction', () {
      expect(PantryLevel.values.map((PantryLevel l) => '${l.next()}/${kotlinDoubleToString(l.topFraction)}').toList(),
          <String>['HALF/1.0', 'LOW/0.66', 'OUT/0.33', 'FULL/0.0']);
      expect(<int>[4, 3, 2, 1, 0, -1].map(PantryLevel.ofBars).toList(),
          <PantryLevel>[PantryLevel.full, PantryLevel.full, PantryLevel.half, PantryLevel.low, PantryLevel.out, PantryLevel.out]);
      expect(
        <double>[0.67, 0.6666666666666666, 0.6666666666666667, 0.34, 0.3333333333333333, 0.001, 0.0, -1.0]
            .map(PantryLevel.ofFraction)
            .toList(),
        <PantryLevel>[
          PantryLevel.full,
          PantryLevel.half,
          PantryLevel.full,
          PantryLevel.half,
          PantryLevel.low,
          PantryLevel.low,
          PantryLevel.out,
          PantryLevel.out,
        ],
      );
    });

    test('every serialized enum carries its exact Kotlin name', () {
      expect(MeasureUnit.values.map((MeasureUnit e) => e.wire).join(','),
          'TSP,TBSP,CUP,FL_OZ,PINT,QUART,GALLON,ML,L,OZ,LB,G,KG,INCH,CM');
      expect(UnitKind.values.map((UnitKind e) => e.wire).join(','), 'VOLUME,WEIGHT,LENGTH');
      expect(UnitSystem.values.map((UnitSystem e) => e.wire).join(','), 'US,METRIC');
      expect(PantryLevel.values.map((PantryLevel e) => e.wire).join(','), 'FULL,HALF,LOW,OUT');
      expect(PantryCategory.values.map((PantryCategory e) => e.wire).join(','),
          'HERBS,SPICES,BASICS,BAKING,PANTRY,FRIDGE,FREEZER,PRODUCE,OTHER');
      expect(PlanKind.values.map((PlanKind e) => e.wire).join(','), 'RECIPE,LEFTOVERS,NOTE');
      expect(AisleCategory.values.map((AisleCategory e) => e.wire).join(','),
          'PRODUCE,BAKERY,MEAT_SEAFOOD,DAIRY_EGGS,BAKING,SPICES,CANNED_JARRED,PASTA_GRAINS,CONDIMENTS,SNACKS,FROZEN,BEVERAGES,OTHER');
      expect(Course.values.map((Course e) => e.wire).join(','), 'BREAKFAST,LUNCH,DINNER,SNACKS');
      expect(MealSlot.values.map((MealSlot e) => e.wire).join(','), 'BREAKFAST,LUNCH,DINNER,SNACK');
      for (final MeasureUnit u in MeasureUnit.values) {
        expect(MeasureUnit.fromWire(u.wire), u);
      }
      expect(MeasureUnit.fromWire('cup'), isNull);
      expect(MeasureUnit.flOz.kind, UnitKind.volume);
      expect(MeasureUnit.g.us, isFalse);
      expect(AisleCategory.pastaGrains.label, 'Pasta, rice & grains');
      expect(PantryCategory.pantry.label, 'Pantry staples');
      expect(Course.fromWire('SNACKS'), Course.snacks);
      expect(Course.fromWire('snacks'), isNull);
      expect(MealSlot.fromWire('SNACK'), MealSlot.snack);
      expect(MealSlot.fromName('Snacks'), MealSlot.snack);
      expect(MealSlot.fromCourse(Course.snacks), MealSlot.snack);
      expect(MealSlot.defaultSlot, MealSlot.dinner);
      expect(myBox, 'my-box');
    });
  });

  group('PlanEntry', () {
    Map<String, Object?> enc(PlanEntry e, bool d) => e.toJson(encodeDefaults: d);

    test('round trips; an unset course is written as an explicit null in the sync map', () {
      _roundTrip(const PlanEntry('e1', 20000, PlanKind.note, 'Pizza night'), enc, PlanEntry.fromJson,
          room: '{"id":"e1","epochDay":20000,"kind":"NOTE","title":"Pizza night"}',
          full: '{"id":"e1","epochDay":20000,"kind":"NOTE","title":"Pizza night","recipeId":null,"servings":null,'
              '"note":null,"makesExtra":false,"course":null}');
      const String both = '{"id":"e2","epochDay":-3,"kind":"RECIPE","title":"Soup","recipeId":"r1","servings":6,'
          '"note":"double it","makesExtra":true,"course":"SNACK"}';
      _roundTrip(
        const PlanEntry('e2', -3, PlanKind.recipe, 'Soup',
            recipeId: 'r1', servings: 6, note: 'double it', makesExtra: true, course: MealSlot.snack),
        enc,
        PlanEntry.fromJson,
        room: both,
        full: both,
      );
    });

    test('kind is required and epochDay must be an integer', () {
      expect(() => PlanEntry.fromJson(_parse('{"id":"p","epochDay":1,"title":"x"}')), _fails);
      expect(() => PlanEntry.fromJson(_parse('{"id":"p","epochDay":1.5,"kind":"NOTE","title":"x"}')), _fails);
      expect(const PlanEntry('e', 1, PlanKind.recipe, 'Soup', course: MealSlot.snack).toString(),
          'PlanEntry(id=e, epochDay=1, kind=RECIPE, title=Soup, recipeId=null, servings=null, note=null, makesExtra=false, '
          'course=SNACK)');
    });
  });

  group('GroceryItem', () {
    Map<String, Object?> enc(GroceryItem g, bool d) => g.toJson(encodeDefaults: d);

    test('round trips', () {
      _roundTrip(const GroceryItem('g1', 'egg', 'Eggs'), enc, GroceryItem.fromJson,
          room: '{"id":"g1","key":"egg","name":"Eggs"}',
          full: '{"id":"g1","key":"egg","name":"Eggs","amount":null,"unit":null,"unitText":null,"category":"OTHER",'
              '"fromRecipes":[],"checked":false,"manual":false,"pantryNote":null,"sources":[]}');
      _roundTrip(
        const GroceryItem('g2', 'roma tomato', 'Roma tomatoes',
            amount: Amount(4.5, 6.0),
            unit: MeasureUnit.lb,
            category: AisleCategory.produce,
            fromRecipes: <String>['Salsa', 'Soup'],
            checked: true,
            manual: true,
            pantryNote: 'From your pantry: low',
            sources: <String>['plan:e2', 'recipe:r1']),
        enc,
        GroceryItem.fromJson,
        room: '{"id":"g2","key":"roma tomato","name":"Roma tomatoes","amount":{"min":4.5,"max":6.0},"unit":"LB",'
            '"category":"PRODUCE","fromRecipes":["Salsa","Soup"],"checked":true,"manual":true,'
            '"pantryNote":"From your pantry: low","sources":["plan:e2","recipe:r1"]}',
        full: '{"id":"g2","key":"roma tomato","name":"Roma tomatoes","amount":{"min":4.5,"max":6.0},"unit":"LB",'
            '"unitText":null,"category":"PRODUCE","fromRecipes":["Salsa","Soup"],"checked":true,"manual":true,'
            '"pantryNote":"From your pantry: low","sources":["plan:e2","recipe:r1"]}',
      );
    });

    test('sync-only extras are ignored; toString like the data class', () {
      expect(GroceryItem.fromJson(_parse('{"id":"g","key":"k","name":"n","sortOrder":3,"isDeleted":false}')),
          const GroceryItem('g', 'k', 'n'));
      expect(const GroceryItem('g', 'k', 'n', amount: Amount(1.0E7)).toString(),
          'GroceryItem(id=g, key=k, name=n, amount=Amount(min=1.0E7, max=null), unit=null, unitText=null, category=OTHER, '
          'fromRecipes=[], checked=false, manual=false, pantryNote=null, sources=[])');
    });
  });

  group('CookLog', () {
    Map<String, Object?> enc(CookLog c, bool d) => c.toJson(encodeDefaults: d);

    test('round trips; a null rating is accepted', () {
      _roundTrip(const CookLog('c1', 'r1', 1700000000000), enc, CookLog.fromJson,
          room: '{"id":"c1","recipeId":"r1","cookedAt":1700000000000}',
          full: '{"id":"c1","recipeId":"r1","cookedAt":1700000000000,"rating":null,"note":null,"photo":null}');
      const String both =
          '{"id":"c2","recipeId":"r1","cookedAt":1700000000000,"rating":4,"note":"Great","photo":"/data/p.jpg"}';
      _roundTrip(const CookLog('c2', 'r1', 1700000000000, rating: 4, note: 'Great', photo: '/data/p.jpg'), enc,
          CookLog.fromJson,
          room: both, full: both);
      expect(CookLog.fromJson(_parse('{"id":"c","recipeId":"r","cookedAt":5,"rating":null}')), const CookLog('c', 'r', 5));
      expect(const CookLog('c', 'r', 5).toString(), 'CookLog(id=c, recipeId=r, cookedAt=5, rating=null, note=null, photo=null)');
    });
  });
}
