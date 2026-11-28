// 1.0.35 (a tester's idea): scan a package's barcode and the product goes on the grocery list.
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/features/grocery/barcode_scan_screen.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/grocery/barcode_lookup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Lookup implements BarcodeLookup {
  _Lookup(this.names);

  final Map<String, String> names;

  @override
  Future<String?> nameOf(String barcode) async => names[barcode];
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
        return http.Response('{"status":1,"product":{"product_name":"Spaghetti","brands":"Barilla"}}', 200);
      }
      if (r.url.path.contains('012345678905')) return http.Response('{"status":0}', 200);
      throw http.ClientException('offline');
    });
    final OpenFoodFactsLookup lookup = OpenFoodFactsLookup(client: client);
    expect(await lookup.nameOf('5000159484695'), 'Barilla Spaghetti');
    expect(await lookup.nameOf('012345678905'), isNull);
    expect(await lookup.nameOf('96385074'), isNull);
    expect(await lookup.nameOf('not a code'), isNull);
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
}
