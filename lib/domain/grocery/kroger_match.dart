// Todd's feedback (1.0.7): "Can shop the list send the whole list to Kroger cart with best guess, let you remove what
// you don't want and the search individually". The pure part: turning a grocery line into a Kroger product search
// and picking the best guess from what the search returns. No network here (services/kroger/ does that).
import 'package:meta/meta.dart';

/// One product as the Kroger Products API describes it (only what the matcher and the screen need).
@immutable
final class KrogerProduct {
  const KrogerProduct({
    required this.productId,
    required this.upc,
    required this.description,
    this.brand,
    this.size,
    this.price,
    this.imageUrl,
    this.inStock = true,
    this.aisle,
  });

  final String productId;
  final String upc;
  final String description;
  final String? brand;

  /// "15 oz", "1 gal"
  final String? size;

  /// Regular price in dollars at the chosen store, if the search had a location.
  final double? price;
  final String? imageUrl;
  final bool inStock;

  /// App 1.0.45: where it sits in the chosen store ("Aisle 12"), when the search had a location and Kroger says.
  final String? aisle;

  /// From one `data[]` entry of GET /v1/products (fields Kroger documents; anything missing is left out).
  static KrogerProduct? fromJson(Map<String, Object?> j) {
    final Object? id = j['productId'];
    final Object? upc = j['upc'];
    final Object? desc = j['description'];
    if (id is! String || upc is! String || desc is! String) return null;
    String? size;
    double? price;
    bool inStock = true;
    final Object? items = j['items'];
    if (items is List && items.isNotEmpty && items.first is Map) {
      final Map<Object?, Object?> it = items.first as Map<Object?, Object?>;
      final Object? s = it['size'];
      if (s is String && s.trim().isNotEmpty) size = s.trim();
      final Object? p = it['price'];
      if (p is Map) {
        final Object? promo = p['promo'];
        final Object? regular = p['regular'];
        final num? v = (promo is num && promo > 0) ? promo : (regular is num ? regular : null);
        price = v?.toDouble();
      }
      final Object? inv = it['inventory'];
      if (inv is Map && inv['stockLevel'] == 'TEMPORARILY_OUT_OF_STOCK') inStock = false;
    }
    String? image;
    final Object? images = j['images'];
    if (images is List) {
      for (final Object? im in images) {
        if (im is Map && im['perspective'] == 'front' && im['sizes'] is List) {
          for (final Object? s in im['sizes'] as List<Object?>) {
            if (s is Map && (s['size'] == 'medium' || s['size'] == 'large') && s['url'] is String) {
              image = s['url'] as String;
              break;
            }
          }
        }
        if (image != null) break;
      }
    }
    final Object? brand = j['brand'];
    String? aisle;
    final Object? aisles = j['aisleLocations'];
    if (aisles is List && aisles.isNotEmpty && aisles.first is Map) {
      final Map<Object?, Object?> a = aisles.first as Map<Object?, Object?>;
      final Object? d = a['description'];
      final Object? n = a['number'];
      if (d is String && d.trim().isNotEmpty) {
        aisle = d.trim();
      } else if (n is String && n.trim().isNotEmpty) {
        aisle = 'Aisle ${n.trim()}';
      }
    }
    return KrogerProduct(
      aisle: aisle,
      productId: id,
      upc: upc,
      description: desc,
      brand: brand is String && brand.trim().isNotEmpty ? brand.trim() : null,
      size: size,
      price: price,
      imageUrl: image,
      inStock: inStock,
    );
  }
}

abstract final class KrogerMatch {
  static const Set<String> _drop = <String>{
    'fresh', 'freshly', 'chopped', 'diced', 'minced', 'sliced', 'large', 'small', 'medium', 'ripe', 'boneless',
    'skinless', 'to', 'taste', 'of', 'and', 'or', 'a', 'an', 'the', 'for', 'about', 'optional', 'divided', 'packed',
    'softened', 'melted', 'room', 'temperature', 'cold', 'warm', 'finely', 'roughly', 'peeled', 'ground',
    // units
    'lb', 'pound', 'oz', 'ounce', 'cup', 'tbsp', 'tablespoon', 'tsp', 'teaspoon', 'g', 'kg', 'ml', 'l', 'clove', 'pinch',
    'dash', 'pkg', 'package', 'can', 'jar', 'quart', 'pint', 'gallon',
  };

  static List<String> _words(String s) => s
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9 ]'), ' ')
      .split(RegExp(r'\s+'))
      .where((String w) => w.isNotEmpty)
      .map(_singular)
      .toList();

  static String _singular(String w) {
    if (w.length > 4 && w.endsWith('ies')) return '${w.substring(0, w.length - 3)}y';
    if (w.length > 4 && (w.endsWith('oes') || w.endsWith('ches') || w.endsWith('shes'))) {
      return w.substring(0, w.length - 2);
    }
    if (w.length > 3 && w.endsWith('s') && !w.endsWith('ss')) return w.substring(0, w.length - 1);
    return w;
  }

  /// The search words for a grocery line's name: preparation words dropped, at most four words, so "2 ripe Hass
  /// avocados, diced" asks for "hass avocado".
  static String searchTerm(String name) {
    final List<String> w = _words(name.split(',').first).where((String it) => !_drop.contains(it)).toList();
    final List<String> kept = w.where((String it) => int.tryParse(it) == null).toList();
    return (kept.length > 4 ? kept.sublist(kept.length - 4) : kept).join(' ');
  }

  /// How well [p] answers [term], 0..1: the share of the term's words in the product's description (the last word,
  /// usually the noun, counts double), a little less when out of stock.
  static double score(String term, KrogerProduct p) {
    final List<String> t = _words(term);
    if (t.isEmpty) return 0;
    final Set<String> d = _words('${p.brand ?? ''} ${p.description}').toSet();
    double got = 0, total = 0;
    for (int i = 0; i < t.length; i++) {
      final double weight = i == t.length - 1 ? 2 : 1;
      total += weight;
      if (d.contains(t[i])) got += weight;
    }
    double s = got / total;
    if (!p.inStock) s *= 0.5;
    return s;
  }

  /// The best guess, or null when nothing shares the main word (better to say "no match" than to cart cat food for
  /// "tuna"... well, mostly). Ties keep Kroger's own order (its relevance).
  static KrogerProduct? best(String term, List<KrogerProduct> results, {double minimum = 0.5}) {
    KrogerProduct? top;
    double topScore = -1;
    for (final KrogerProduct p in results) {
      final double s = score(term, p);
      if (s > topScore) {
        top = p;
        topScore = s;
      }
    }
    return topScore >= minimum ? top : null;
  }
}
