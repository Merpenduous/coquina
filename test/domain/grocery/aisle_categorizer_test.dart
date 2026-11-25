// Port of domain/src/test/.../grocery/AisleCategorizerTest.kt (1 test).
import 'package:coquina/domain/grocery/grocery.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:test/test.dart';

const Map<String, AisleCategory> _cases = <String, AisleCategory>{
  'Roma tomatoes': AisleCategory.produce, 'yellow onion': AisleCategory.produce, 'garlic': AisleCategory.produce,
  'lemons': AisleCategory.produce, 'fresh basil leaves': AisleCategory.produce,
  'red bell pepper': AisleCategory.produce, 'russet potatoes': AisleCategory.produce,
  'fresh berries': AisleCategory.produce, 'baby spinach': AisleCategory.produce, 'lemon juice': AisleCategory.produce,
  'celery': AisleCategory.produce,
  'whole milk': AisleCategory.dairyEggs, 'heavy cream': AisleCategory.dairyEggs,
  'unsalted butter': AisleCategory.dairyEggs, 'sharp cheddar cheese': AisleCategory.dairyEggs,
  'large eggs': AisleCategory.dairyEggs, 'buttermilk': AisleCategory.dairyEggs, 'sour cream': AisleCategory.dairyEggs,
  'plain yogurt': AisleCategory.dairyEggs, 'cream cheese': AisleCategory.dairyEggs,
  'boneless chicken thighs': AisleCategory.meatSeafood, 'ground beef': AisleCategory.meatSeafood,
  'bacon': AisleCategory.meatSeafood, 'salmon fillets': AisleCategory.meatSeafood,
  'shrimp': AisleCategory.meatSeafood, 'Italian sausage': AisleCategory.meatSeafood,
  'all-purpose flour': AisleCategory.baking, 'brown sugar': AisleCategory.baking, 'baking soda': AisleCategory.baking,
  'baking powder': AisleCategory.baking, 'active dry yeast': AisleCategory.baking,
  'vanilla extract': AisleCategory.baking, 'semisweet chocolate chips': AisleCategory.baking,
  'rolled oats': AisleCategory.baking, 'cornstarch': AisleCategory.baking, 'cocoa powder': AisleCategory.baking,
  'kosher salt': AisleCategory.spices, 'black pepper': AisleCategory.spices, 'ground cumin': AisleCategory.spices,
  'smoked paprika': AisleCategory.spices, 'ground cinnamon': AisleCategory.spices,
  'dried oregano': AisleCategory.spices, 'chili powder': AisleCategory.spices,
  'red pepper flakes': AisleCategory.spices, 'garlic powder': AisleCategory.spices, 'nutmeg': AisleCategory.spices,
  'crushed tomatoes': AisleCategory.cannedJarred, 'black beans': AisleCategory.cannedJarred,
  'chicken broth': AisleCategory.cannedJarred, 'vegetable stock': AisleCategory.cannedJarred,
  'tomato paste': AisleCategory.cannedJarred, 'coconut milk': AisleCategory.cannedJarred,
  'spaghetti': AisleCategory.pastaGrains, 'long-grain rice': AisleCategory.pastaGrains,
  'egg noodles': AisleCategory.pastaGrains, 'quinoa': AisleCategory.pastaGrains,
  'panko bread crumbs': AisleCategory.pastaGrains,
  'extra-virgin olive oil': AisleCategory.condiments, 'vegetable oil': AisleCategory.condiments,
  'apple cider vinegar': AisleCategory.condiments, 'soy sauce': AisleCategory.condiments,
  'Dijon mustard': AisleCategory.condiments, 'mayonnaise': AisleCategory.condiments,
  'honey': AisleCategory.condiments, 'ketchup': AisleCategory.condiments, 'peanut butter': AisleCategory.condiments,
  'crusty bread': AisleCategory.bakery, 'hamburger buns': AisleCategory.bakery, 'flour tortillas': AisleCategory.bakery,
  'frozen peas': AisleCategory.frozen, 'frozen spinach': AisleCategory.frozen,
  'dry white wine': AisleCategory.beverages, 'beer': AisleCategory.beverages, 'orange juice': AisleCategory.beverages,
  'brewed coffee': AisleCategory.beverages,
  'water': AisleCategory.other, '': AisleCategory.other,
};

void main() {
  test('categorizes', () {
    _cases.forEach((String name, AisleCategory expected) {
      expect(AisleCategorizer.categorize(name), expected, reason: name);
    });
  });
}
