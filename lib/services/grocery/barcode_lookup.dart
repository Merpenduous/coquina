// Todd's idea (2026-11-27, built 1.0.35): "I like on my current grocery app being able to scan the barcode on a current
// item so that specific item gets added to the list." The scanned code is looked up on Open Food Facts (free, no key,
// open data); only the barcode leaves the phone, with a generic app User-Agent. Not found or offline: the item goes on
// as "Item <code>" for the person to rename.
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

abstract interface class BarcodeLookup {
  /// The product's name ("Barilla Spaghetti"), or null when unknown or unreachable.
  Future<String?> nameOf(String barcode);
}

/// Product barcodes only: EAN-8, UPC-A (12), EAN-13, GTIN-14.
bool isProductBarcode(String code) => RegExp(r'^\d{8}$|^\d{12,14}$').hasMatch(code.trim());

/// The list line for a looked-up product: "Barilla Spaghetti" (brand first when it is not already in the name).
String productLine(String? name, String? brand) {
  final String n = (name ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  final String b = (brand ?? '').split(',').first.trim();
  if (n.isEmpty) return b;
  if (b.isEmpty || n.toLowerCase().contains(b.toLowerCase())) return n;
  return '$b $n';
}

class OpenFoodFactsLookup implements BarcodeLookup {
  OpenFoodFactsLookup({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  @override
  Future<String?> nameOf(String barcode) async {
    final String code = barcode.trim();
    if (!isProductBarcode(code)) return null;
    try {
      final http.Response r = await _client.get(
        Uri.https('world.openfoodfacts.org', '/api/v2/product/$code.json',
            <String, String>{'fields': 'product_name,brands'}),
        headers: <String, String>{'User-Agent': 'Coquina/1.0 (recipe app)'},
      ).timeout(const Duration(seconds: 8));
      if (r.statusCode != 200) return null;
      final Object? j = jsonDecode(r.body);
      if (j is! Map || j['status'] != 1) return null;
      final Object? p = j['product'];
      if (p is! Map) return null;
      final Object? name = p['product_name'];
      final Object? brand = p['brands'];
      final String line = productLine(name is String ? name : null, brand is String ? brand : null);
      return line.isEmpty ? null : line;
    } on Object {
      return null; // offline, timeout, bad JSON: the caller adds "Item <code>"
    }
  }
}
