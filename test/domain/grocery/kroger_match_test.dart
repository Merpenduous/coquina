// Todd's feedback (1.0.9): Kroger cart best guesses (pure part; no network, no credentials).
import 'package:coquina/domain/grocery/kroger_match.dart';
import 'package:test/test.dart';

KrogerProduct p(String id, String desc, {String? brand, bool inStock = true}) =>
    KrogerProduct(productId: id, upc: 'u$id', description: desc, brand: brand, inStock: inStock);

void main() {
  test('the search term drops amounts, preparation and filler words', () {
    expect(KrogerMatch.searchTerm('2 ripe Hass avocados, diced'), 'hass avocado');
    expect(KrogerMatch.searchTerm('Roma tomatoes'), 'roma tomato');
    expect(KrogerMatch.searchTerm('1 lb boneless skinless chicken breasts'), 'chicken breast');
    expect(KrogerMatch.searchTerm('Kosher salt'), 'kosher salt');
  });

  test('the best guess shares the main word; nothing sensible gives null', () {
    final List<KrogerProduct> r = <KrogerProduct>[
      p('1', 'Avocado Oil'),
      p('2', 'Hass Avocados', brand: 'Fresh'),
      p('3', 'Guacamole Seasoning'),
    ];
    expect(KrogerMatch.best('hass avocado', r)!.productId, '2');
    expect(KrogerMatch.best('saffron', r), isNull);
    expect(KrogerMatch.best('', r), isNull);
  });

  test('out of stock counts for less; ties keep Kroger\'s order', () {
    final List<KrogerProduct> r = <KrogerProduct>[p('1', 'Whole Milk', inStock: false), p('2', 'Whole Milk Gallon')];
    expect(KrogerMatch.best('whole milk', r)!.productId, '2');
    expect(KrogerMatch.best('milk', <KrogerProduct>[p('a', 'Milk 2%'), p('b', 'Milk Whole')])!.productId, 'a');
  });

  test('reads a Products API entry, with price, size, stock and the front image', () {
    final KrogerProduct? k = KrogerProduct.fromJson(<String, Object?>{
      'productId': '0001111041700',
      'upc': '0001111041700',
      'brand': 'Kroger',
      'description': 'Kroger 2% Reduced Fat Milk',
      'images': <Object?>[
        <String, Object?>{
          'perspective': 'front',
          'sizes': <Object?>[
            <String, Object?>{'size': 'thumbnail', 'url': 'https://x/t.jpg'},
            <String, Object?>{'size': 'medium', 'url': 'https://x/m.jpg'},
          ],
        },
      ],
      'items': <Object?>[
        <String, Object?>{
          'size': '1 gal',
          'price': <String, Object?>{'regular': 3.49, 'promo': 2.99},
          'inventory': <String, Object?>{'stockLevel': 'HIGH'},
        },
      ],
    });
    expect(k!.size, '1 gal');
    expect(k.price, 2.99);
    expect(k.imageUrl, 'https://x/m.jpg');
    expect(k.inStock, isTrue);
    expect(KrogerProduct.fromJson(const <String, Object?>{'description': 'no ids'}), isNull);
  });
}
