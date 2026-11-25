// Port of domain/fakes/Fakes.kt. (FakeAuthService and FakeSyncService moved to cloud_fakes.dart in milestone 2.)
import '../contracts.dart';
import '../kotlin_compat.dart';

/// Stand-in for Kroger's Cart/Products APIs (they need a server-side client secret). Prices are made up.
class FakeKroger implements GroceryStoreService {
  @override
  final String storeName = 'Kroger (demo)';

  /// `items.size * 289` in Kotlin Int arithmetic.
  @override
  Future<int?> estimateTotalCents(List<String> items) async => items.isEmpty ? null : toInt32(items.length * 289);

  @override
  Future<String?> aisleFor(String itemName) async => null;

  @override
  Future<bool> sendToCart(List<String> items) async => false;
}
