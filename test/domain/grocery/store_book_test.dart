// Todd's change (1.0.8): stores, pushing items to them, and learning each store's aisle order.
import 'package:coquina/domain/grocery/aisle_path.dart';
import 'package:coquina/domain/grocery/store_book.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:test/test.dart';

GroceryItem g(String key, [AisleCategory c = AisleCategory.other]) => GroceryItem('id-$key', key, key, category: c);

const int min = 60000;

void main() {
  group('stores', () {
    test('add, ignore duplicates and blanks, rename, move, remove', () {
      StoreBook b = const StoreBook().add('Meijer').add(' meijer ').add('').add('Costco').add('Aldi');
      expect(b.stores, <String>['Meijer', 'Costco', 'Aldi']);
      b = b.rename('costco', 'Costco Wholesale');
      expect(b.stores, <String>['Meijer', 'Costco Wholesale', 'Aldi']);
      expect(b.rename('Aldi', 'MEIJER').stores, b.stores, reason: 'no two stores with one name');
      b = b.move('Aldi', -5);
      expect(b.stores, <String>['Aldi', 'Meijer', 'Costco Wholesale']);
      b = b.remove('Meijer');
      expect(b.stores, <String>['Aldi', 'Costco Wholesale']);
      expect(StoreBook.clean('x' * 41), isNull);
    });

    test('a store named on a synced item joins the book', () {
      expect(const StoreBook().add('Aldi').withNames(<String?>['Target', null, 'aldi']).stores, <String>['Aldi', 'Target']);
    });

    test('remembers where an item went and suggests it next time; renames and removals follow', () {
      StoreBook b = const StoreBook().add('Costco').add('Aldi').pushed(<GroceryItem>[g('milk'), g('egg')], 'Costco');
      expect(b.suggest(g('milk')), 'Costco');
      expect(b.suggest(g('bread')), isNull);
      b = b.rename('Costco', 'Sams');
      expect(b.suggest(g('egg')), 'Sams');
      b = b.remove('Sams');
      expect(b.suggest(g('egg')), isNull);
    });

    test('the chain is read from the name', () {
      expect(StoreChain.of('Kroger on 5th'), StoreChain.kroger);
      expect(StoreChain.of('Meijer'), StoreChain.meijer);
      expect(StoreChain.of('Aldi'), StoreChain.other);
    });

    test('survives JSON, including paths, sorts and an open trip', () {
      final StoreBook b = const StoreBook()
          .add('Aldi')
          .pushed(<GroceryItem>[g('milk')], 'Aldi')
          .sortBy('Aldi', StoreSort.az)
          .checkedOff('Aldi', g('milk'), 0)
          .checkedOff('Aldi', g('egg'), min);
      final StoreBook back = StoreBook.fromJson(b.toJson());
      expect(back.stores, b.stores);
      expect(back.suggest(g('milk')), 'Aldi');
      expect(back.sortOf('Aldi'), StoreSort.az);
      expect(back.pending['aldi'], hasLength(2));
      expect(StoreBook.fromJson('nonsense').stores, isEmpty);
    });
  });

  group('aisle learning', () {
    test('a trip ends after two hours without a check-off, then teaches the order', () {
      StoreBook b = const StoreBook().add('Aldi');
      final List<String> walk = <String>['banana', 'bread', 'milk', 'ice cream'];
      for (int i = 0; i < walk.length; i++) {
        b = b.checkedOff('Aldi', g(walk[i]), i * 3 * min);
      }
      expect(b.pathOf('Aldi').trips, 0, reason: 'still shopping');
      b = b.settle(3 * 60 * min);
      expect(b.pathOf('Aldi').trips, 1);
      final List<GroceryItem> mixed = <GroceryItem>[g('ice cream'), g('milk'), g('banana'), g('bread')];
      expect(b.ordered('Aldi', mixed).map((GroceryItem it) => it.key), walk);
    });

    test('a quick run of taps at the end (ticking off at home) teaches nothing', () {
      final List<CheckOff> trip = <CheckOff>[
        const CheckOff('a', AisleCategory.produce, 0),
        CheckOff('b', AisleCategory.bakery, 5 * min),
        CheckOff('c', AisleCategory.dairyEggs, 10 * min),
        CheckOff('x', AisleCategory.frozen, 30 * min),
        CheckOff('y', AisleCategory.frozen, 30 * min + 1500),
        CheckOff('z', AisleCategory.frozen, 30 * min + 3000),
      ];
      expect(AislePath.meaningful(trip).map((CheckOff c) => c.key), <String>['a', 'b', 'c']);
      // Two quick taps are just shopping fast.
      expect(AislePath.meaningful(trip.sublist(0, 5)).map((CheckOff c) => c.key), <String>['a', 'b', 'c', 'x', 'y']);
    });

    test('a new item goes where its category was learned', () {
      final AislePath p = const AislePath().learnTrip(<CheckOff>[
        const CheckOff('banana', AisleCategory.produce, 0),
        CheckOff('milk', AisleCategory.dairyEggs, min),
        CheckOff('peas', AisleCategory.frozen, 2 * min),
      ]);
      final List<GroceryItem> order =
          p.order(<GroceryItem>[g('ice', AisleCategory.frozen), g('apple', AisleCategory.produce), g('yogurt', AisleCategory.dairyEggs)]);
      expect(order.map((GroceryItem it) => it.key), <String>['apple', 'yogurt', 'ice']);
    });

    test('more trips move the average; a drag sets the place firmly', () {
      AislePath p = const AislePath();
      p = p.learnTrip(<CheckOff>[const CheckOff('a', AisleCategory.other, 0), CheckOff('b', AisleCategory.other, min)]);
      p = p.learnTrip(<CheckOff>[const CheckOff('b', AisleCategory.other, 0), CheckOff('a', AisleCategory.other, min)]);
      expect(p.items['a']!.at, closeTo(0.5, 1e-9));
      final List<GroceryItem> shown = <GroceryItem>[g('a'), g('b'), g('c')];
      p = p.placed('c', AisleCategory.other, null, 'a', shown);
      expect(p.order(shown).first.key, 'c');
      expect(p.items['c']!.weight, AislePath.dragWeight);
    });

    test('A-Z and by aisle ignore the path', () {
      final StoreBook b = const StoreBook().add('Aldi').sortBy('Aldi', StoreSort.az);
      expect(b.ordered('Aldi', <GroceryItem>[g('pear'), g('apple')]).first.key, 'apple');
      final StoreBook a = b.sortBy('Aldi', StoreSort.aisle);
      expect(a.ordered('Aldi', <GroceryItem>[g('milk', AisleCategory.dairyEggs), g('kale', AisleCategory.produce)]).first.key,
          AisleCategory.produce.index < AisleCategory.dairyEggs.index ? 'kale' : 'milk');
    });
  });
}
