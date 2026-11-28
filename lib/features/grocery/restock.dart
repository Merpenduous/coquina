// Todd's change (1.0.44, feedback 50G7uMGbGmzB2tTJq9QA): "When you mark something as bought from the store, add it to
// the pantry as full." Checking an item off on the list fills the pantry item that is the same thing (as Tidy pantry
// matches names), or adds it full; checking it back on puts the pantry back as it was.
import '../../domain/misc.dart';
import '../../domain/model/models.dart';
import '../../domain/pantry/pantry.dart';
import '../../domain/pantry/pantry_draw.dart' show PantryMatcher;
import '../../services/cloud_services.dart';
import '../pantry/pantry_controller.dart' show pantryDuplicateOf;

/// What a check-off changed in the pantry, so a check-back can undo it: [before] is the item as it was, or null when
/// the check-off added [id] new.
typedef PantryRestock = ({String id, PantryItem? before});

/// Fills (or adds) the pantry item for [item]. Null when the line has no usable name.
Future<PantryRestock?> restockFromGrocery(CloudServices cloud, GroceryItem item) async {
  final String name = item.name.trim();
  if (name.isEmpty) return null;
  final List<PantryItem> pantry = await cloud.data.pantry.all();
  final PantryCategory category = SpiceStarter.categoryOf(name);
  final PantryItem? same = pantryDuplicateOf(pantry, name, category) ?? PantryMatcher.bestFor(name, pantry);
  if (same != null) {
    await cloud.data.pantry.upsert(<PantryItem>[same.withLevel(PantryLevel.full).copyWith(usesSinceRestock: 0)]);
    return (id: same.id, before: same);
  }
  final String id = Ids.newId();
  await cloud.data.pantry.upsert(<PantryItem>[PantryItem(id, name, category: category, level: PantryLevel.full)]);
  return (id: id, before: null);
}

/// Puts the pantry back as it was before [restock].
Future<void> undoRestock(CloudServices cloud, PantryRestock restock) async {
  final PantryItem? before = restock.before;
  if (before == null) {
    await cloud.data.pantry.delete(restock.id);
  } else {
    await cloud.data.pantry.upsert(<PantryItem>[before]);
  }
}
