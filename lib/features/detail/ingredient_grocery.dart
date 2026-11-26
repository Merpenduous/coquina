// One recipe ingredient as grocery lines: what a long press on an ingredient puts on the list.
import '../../domain/grocery/grocery.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/misc.dart';
import '../../domain/model/models.dart';

/// Todd's change (1.0.2), shared since 1.0.18 (the recipe page's ingredient list and Cook mode's step text): ingredient
/// [index] of [recipe] at [factor], as grocery lines to merge into the list. Not tagged with the recipe's source, so
/// "Add to shopping list" still adds the whole recipe afterwards. Empty when there is nothing to add.
List<GroceryItem> groceryItemsForIngredient(Recipe recipe, int index, double factor) {
  if (index < 0 || index >= recipe.ingredients.length) return const <GroceryItem>[];
  final Ingredient ing = recipe.ingredients[index];
  final List<GroceryItem> items = GroceryMerger.fromRecipe(recipe.copyWith(ingredients: <Ingredient>[ing]), factor);
  if (items.isNotEmpty || !ing.name.kotlinIsNotBlank) return items;
  // fromRecipe leaves out what every kitchen is assumed to have (salt, water); asked for by name, it goes on.
  return <GroceryItem>[
    GroceryItem(
      Ids.newId(),
      GroceryMerger.keyOf(ing.name),
      ing.name.kotlinTrim(),
      category: AisleCategorizer.categorize(ing.name),
      fromRecipes: <String>[recipe.title],
      manual: true,
    ),
  ];
}

/// The snackbar line after a long press added [ing] (same words on the recipe page and in Cook mode).
String addedIngredientMessage(Ingredient ing) => 'Added ${ing.name.kotlinTrim()} to your list';
