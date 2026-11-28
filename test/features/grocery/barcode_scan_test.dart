// 1.0.35 (a tester's idea): scan a package's barcode and the product goes on the grocery list.
import 'package:coquina/domain/grocery/store_book.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/pantry/pantry_package.dart';
import 'package:coquina/features/grocery/grocery_controller.dart' show StoreBookFile, itemFromText;
import 'package:coquina/features/grocery/restock.dart';
import 'package:coquina/features/grocery/barcode_scan_screen.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/grocery/barcode_lookup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Lookup implements BarcodeLookup {
  _Lookup(this.names, {this.packs = const <String, PantryPackage>{}});

  final Map<String, String> names;
  final Map<String, PantryPackage> packs;

  @override
  Future<BarcodeProduct?> lookup(String barcode) async =>
      names[barcode] == null ? null : BarcodeProduct(names[barcode]!, package: packs[barcode]);
}

void main() {
  test('product barcodes only, and the list line puts the brand first once', () {
    expect(isProductBarcode('5000159484695'), isTrue); // EAN-13
    expect(isProductBarcode('012345678905'), isTrue); // UPC-A
    expect(isProductBarcode('96385074'), isTrue); // EAN-8
    expect(isProductBarcode('https://x.y'), isFalse);
    expect(isProductBarcode('12345'), isFalse);
    expect(productLine('Spaghetti', 'Barilla'), 'Barilla Spaghetti');
    expect(productLine('Barilla Spaghetti n.5', 'Barilla, Barilla G. e R.'), 'Barilla Spaghetti n.5');
    expect(productLine('  Peanut   butter ', ''), 'Peanut butter');
    expect(productLine(null, 'Heinz'), 'Heinz');
  });

  test('Open Food Facts: found, not found, and offline', () async {
    final MockClient client = MockClient((http.Request r) async {
      expect(r.url.host, 'world.openfoodfacts.org');
      expect(r.headers['User-Agent'], startsWith('Coquina/'));
      if (r.url.path.contains('5000159484695')) {
        expect(r.url.queryParameters['fields'], contains('product_quantity_unit'));
        return http.Response(
            '{"status":1,"product":{"product_name":"Spaghetti","brands":"Barilla","product_quantity":"500",'
            '"product_quantity_unit":"g"}}',
            200);
      }
      if (r.url.path.contains('4006381333931')) {
        return http.Response('{"status":1,"product":{"product_name":"Olive oil","product_quantity":75,"product_quantity_unit":"cl"}}', 200);
      }
      if (r.url.path.contains('012345678905')) return http.Response('{"status":0}', 200);
      throw http.ClientException('offline');
    });
    final OpenFoodFactsLookup lookup = OpenFoodFactsLookup(client: client);
    final BarcodeProduct? pasta = await lookup.lookup('5000159484695');
    expect(pasta!.name, 'Barilla Spaghetti');
    expect(pasta.package, const PantryPackage(500, MeasureUnit.g));
    expect((await lookup.lookup('4006381333931'))!.package, const PantryPackage(750, MeasureUnit.ml), reason: 'cl -> ml');
    expect(await lookup.lookup('012345678905'), isNull);
    expect(await lookup.lookup('96385074'), isNull);
    expect(await lookup.lookup('not a code'), isNull);
  });

  test('a scan adds the product to the grocery list; an unknown one goes on as "Item <code>"', () async {
    final CloudServices cloud = CloudServices.inMemory();
    addTearDown(cloud.close);
    final _Lookup lookup = _Lookup(<String, String>{'5000159484695': 'Barilla Spaghetti'});
    expect(await addScanned(cloud, lookup, '5000159484695'), 'Barilla Spaghetti');
    expect(await addScanned(cloud, lookup, '96385074'), 'Item 96385074');
    final List<GroceryItem> items = await cloud.data.grocery.all();
    expect(items.map((GroceryItem i) => i.name).toSet(), <String>{'Barilla Spaghetti', 'Item 96385074'});
    expect(items.every((GroceryItem i) => i.manual), isTrue);
  });

  // Todd's change (1.0.40): the scanner on the Pantry tab.
  test('a scan from the Pantry adds the product full; the same thing again is marked full, not added twice', () async {
    final CloudServices cloud = CloudServices.inMemory();
    addTearDown(cloud.close);
    final _Lookup lookup = _Lookup(<String, String>{'5000159484695': 'Barilla Spaghetti'});
    expect(await addScannedToPantry(cloud, lookup, '5000159484695'), 'Barilla Spaghetti');
    final PantryItem first = (await cloud.data.pantry.all()).single;
    expect(first.level, PantryLevel.full);
    await cloud.data.pantry.upsert(<PantryItem>[first.copyWith(level: PantryLevel.low)]);
    expect(await addScannedToPantry(cloud, lookup, '5000159484695'), 'Barilla Spaghetti (full again)');
    final List<PantryItem> after = await cloud.data.pantry.all();
    expect(after.length, 1);
    expect(after.single.level, PantryLevel.full);
    expect(await cloud.data.grocery.all(), isEmpty, reason: 'nothing goes on the grocery list');
  });

  // Todd's barcode pantry: the exact package amount goes in the note; a scan again keeps the rest of the note.
  test('a pantry scan writes the exact package amount first in the note', () async {
    final CloudServices cloud = CloudServices.inMemory();
    addTearDown(cloud.close);
    final _Lookup lookup = _Lookup(<String, String>{'5000159484695': 'Barilla Spaghetti'},
        packs: <String, PantryPackage>{'5000159484695': const PantryPackage(500, MeasureUnit.g)});
    expect(await addScannedToPantry(cloud, lookup, '5000159484695'), 'Barilla Spaghetti (500 g pack)');
    final PantryItem first = (await cloud.data.pantry.all()).single;
    expect(first.note, '500 g pack');
    await cloud.data.pantry.upsert(<PantryItem>[first.withFraction(0.1).copyWith(note: 'top shelf')]);
    await addScannedToPantry(cloud, lookup, '5000159484695');
    final PantryItem again = (await cloud.data.pantry.all()).single;
    expect(again.note, '500 g pack · top shelf');
    expect(again.fraction, 1.0);
    expect(again.usesSinceRestock, 0);
  });

  test('a list scan goes to the store it was last moved to, unless scans go on the master list', () async {
    final CloudServices cloud = CloudServices.inMemory();
    addTearDown(cloud.close);
    final _Lookup lookup = _Lookup(<String, String>{'5000159484695': 'Barilla Spaghetti', '96385074': 'Heinz Ketchup'});
    final StoreBookFile stores = StoreBookFile();
    await stores.update((StoreBook b) => b.withNames(<String>['Meijer', 'Aldi']));
    await stores.update((StoreBook b) => b.pushed(<GroceryItem>[itemFromText('Barilla Spaghetti')], 'Aldi'));
    expect(await addScanned(cloud, lookup, '5000159484695', stores: stores), 'Barilla Spaghetti (to Aldi)');
    expect(await addScanned(cloud, lookup, '96385074', stores: stores), 'Heinz Ketchup', reason: 'never moved: master list');
    List<GroceryItem> items = await cloud.data.grocery.all();
    expect(<String, String?>{for (final GroceryItem i in items) i.name: i.store},
        <String, String?>{'Barilla Spaghetti': 'Aldi', 'Heinz Ketchup': null});

    await stores.setScansToMaster(true);
    await cloud.data.grocery.clearAll();
    expect(await addScanned(cloud, lookup, '5000159484695', stores: stores), 'Barilla Spaghetti');
    items = await cloud.data.grocery.all();
    expect(items.single.store, isNull);
  });

  // Todd's change (1.0.44, feedback vAIRXAvOdDjO73spu2f5): after a pantry scan, 5 bars say how much is there.
  test('a pantry scan gives the item id; picking bars sets how much is left (5 = full)', () async {
    final CloudServices cloud = CloudServices.inMemory();
    addTearDown(cloud.close);
    final _Lookup lookup = _Lookup(<String, String>{'5000159484695': 'Barilla Spaghetti'});
    final ({String line, String id, String name}) r = await scanIntoPantry(cloud, lookup, '5000159484695');
    expect(r.name, 'Barilla Spaghetti');
    await setScannedAmount(cloud, r.id, 2);
    expect((await cloud.data.pantry.all()).single.fraction, closeTo(0.4, 1e-9));
    await setScannedAmount(cloud, r.id, 5);
    expect((await cloud.data.pantry.all()).single.fraction, 1.0);
  });

  // Todd's change (1.0.44, feedback 50G7uMGbGmzB2tTJq9QA): bought on the list = full in the pantry; undo puts it back.
  test('checking an item off fills or adds its pantry item; the check-back undoes it', () async {
    final CloudServices cloud = CloudServices.inMemory();
    addTearDown(cloud.close);
    await cloud.data.pantry.upsert(<PantryItem>[PantryItem('p-eggs', 'Eggs', category: PantryCategory.fridge).withLevel(PantryLevel.low)]);
    final PantryRestock eggs = (await restockFromGrocery(cloud, itemFromText('1 dozen eggs')))!;
    expect(eggs.id, 'p-eggs');
    PantryItem e = (await cloud.data.pantry.all()).single;
    expect(e.level, PantryLevel.full);
    final PantryRestock milk = (await restockFromGrocery(cloud, itemFromText('Milk')))!;
    expect(milk.before, isNull);
    expect((await cloud.data.pantry.all()).map((PantryItem p) => p.name).toSet(), <String>{'Eggs', 'Milk'});
    await undoRestock(cloud, milk);
    await undoRestock(cloud, eggs);
    final List<PantryItem> after = await cloud.data.pantry.all();
    expect(after.map((PantryItem p) => p.name).toList(), <String>['Eggs']);
    e = after.single;
    expect(e.level, PantryLevel.low);
  });
}
