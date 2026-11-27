// Todd's change (1.0.22): the phone's own cheap pre-check before any Adapt use. Conservative: only obvious no-gos are
// flagged. Plain Dart (runs under `dart test test/domain`).
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/domain/tidy/adapt_precheck.dart';
import 'package:test/test.dart';

Recipe r(String title, [List<String> ingredients = const <String>['1 onion']]) => Recipe(
      'r',
      title,
      ingredients: <Ingredient>[for (final String i in ingredients) IngredientParser.parse(i)],
      steps: const <Step>[Step('Cook.')],
    );

void main() {
  test('no dairy: a dish named for cheese, cream or custard is flagged', () {
    for (final String t in <String>['New York Cheesecake', 'Fettuccine Alfredo', 'Mac and cheese', 'Vanilla Custard',
      'Crème Brûlée', 'Panna cotta', 'Swiss Cheese Fondue', 'Homemade Ice Cream', 'Butter cookies']) {
      expect(AdaptPreCheck.flag(r(t), const <String>['No dairy']), 'No dairy', reason: t);
    }
    expect(AdaptPreCheck.flag(r('Cheesecake'), const <String>['no milk']), 'no milk');
    expect(AdaptPreCheck.flag(r('Cheesecake'), const <String>['Less spicy', 'Dairy-free please']), 'Dairy-free please');
  });

  test('no dairy: a recipe whose ingredients are mostly dairy is flagged even without a telling title', () {
    final Recipe sauce = r('Grandma\'s sauce', <String>['2 cups heavy cream', '1 cup parmesan', '4 tbsp butter', 'salt']);
    expect(AdaptPreCheck.flag(sauce, const <String>['No dairy']), 'No dairy');
    final Recipe soup = r('Tomato Soup', <String>['2 cans tomatoes', '1 cup cream', '1 onion', 'salt']);
    expect(AdaptPreCheck.flag(soup, const <String>['No dairy']), isNull, reason: 'one dairy line is a swap, not a no-go');
  });

  test('no eggs: meringue, custard, soufflé, quiche, egg dishes', () {
    for (final String t in <String>['Lemon Meringue Pie', 'Cheese Soufflé', 'Quiche Lorraine', 'Spanish Frittata',
      'Deviled Eggs', 'Egg salad', 'Pavlova', 'Flan']) {
      expect(AdaptPreCheck.flag(r(t), const <String>['No eggs']), 'No eggs', reason: t);
    }
    expect(AdaptPreCheck.flag(r('Banana bread'), const <String>['No eggs']), isNull);
  });

  test('vegetarian swap: only when a meat IS the dish', () {
    for (final String t in <String>['Grilled Ribeye Steak', 'Smoked Brisket', 'Baby back ribs', 'Classic Meatloaf',
      'Pulled pork sandwiches', 'Roast chicken', 'Buffalo chicken wings', 'Pot roast']) {
      expect(AdaptPreCheck.flag(r(t), const <String>['Vegetarian swap']), 'Vegetarian swap', reason: t);
    }
    for (final String t in <String>['Beef Chili', 'Chicken noodle soup', 'Lasagna', 'Tacos', 'Shepherd\'s pie']) {
      expect(AdaptPreCheck.flag(r(t), const <String>['Vegetarian swap']), isNull, reason: t);
    }
  });

  test('swaps, other preferences and ordinary dishes are never flagged', () {
    expect(AdaptPreCheck.flag(r('Beef stew'), const <String>['Use chicken instead of beef']), isNull);
    expect(AdaptPreCheck.flag(r('Cheesecake'), const <String>['Less sugar', 'No nuts']), isNull);
    expect(AdaptPreCheck.flag(r('Steak'), const <String>['Less spicy']), isNull);
    expect(AdaptPreCheck.flag(r('Steak'), const <String>[]), isNull);
    expect(AdaptPreCheck.flag(r('Egg-fried rice'), const <String>['Less salt']), isNull);
  });
}
