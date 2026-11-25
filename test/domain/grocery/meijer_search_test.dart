// Port of domain/src/test/.../grocery/MeijerSearchTest.kt (26 tests). Kotlin's `url(item)` overload is
// `MeijerSearch.urlForItem(item)`.
import 'package:coquina/domain/grocery/grocery.dart';
import 'package:coquina/domain/grocery/meijer_search.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:test/test.dart';

String _q(String text) => MeijerSearch.queryFor(text);

GroceryItem _item(String name, {String? key}) => GroceryItem('i', key ?? GroceryMerger.keyOf(name), name);

void main() {
  test('plainName', () => expect(_q('Roma tomatoes'), 'roma tomatoes'));
  test('sizeAndRipeness', () => expect(_q('ripe Roma tomatoes'), 'roma tomatoes'));
  test('amountAndUnit', () => expect(_q('2 lb Roma tomatoes, diced'), 'roma tomatoes'));
  test('mixedFraction', () => expect(_q('1 1/2 cups all-purpose flour, sifted'), 'all-purpose flour'));
  test('unicodeFraction', () => expect(_q('½ tsp kosher salt'), 'kosher salt'));
  test('range', () => expect(_q('2-3 cloves garlic, minced'), 'garlic'));
  test('parenthesesAndCan', () => expect(_q('1 (14 oz) can diced tomatoes'), 'diced tomatoes'));
  test('parenthesesMidName', () => expect(_q('chicken thighs (bone-in, skin-on)'), 'chicken thighs'));
  test('toTaste', () => expect(_q('Salt to taste'), 'salt'));
  test('forServing', () => expect(_q('Parmesan, for serving'), 'parmesan'));
  test('countedEggs', () => expect(_q('2 large eggs, beaten'), 'eggs'));
  test('keepsProductWords', () => expect(_q('1/2 cup unsalted butter, softened'), 'unsalted butter'));
  test('keepsGround', () => expect(_q('1 lb ground beef'), 'ground beef'));
  test('prepBeforeNoun', () => expect(_q('1 medium onion, finely chopped'), 'onion'));
  test('leadingPrepWords', () => expect(_q('freshly chopped cilantro'), 'cilantro'));
  test('juiceOf', () => expect(_q('Juice of 1 lemon'), 'lemon'));
  test('pluralsKept', () => expect(_q('2 cups strawberries, halved'), 'strawberries'));
  test('decimalAndMetric', () => expect(_q('250 ml whole milk'), 'whole milk'));
  test('optionalTail', () => expect(_q('1/4 tsp red pepper flakes (optional)'), 'red pepper flakes'));
  test('roomTemperature', () => expect(_q('8 oz cream cheese, at room temperature'), 'cream cheese'));
  test('slicedAlmondsIsAProduct', () => expect(_q('1/3 cup sliced almonds'), 'sliced almonds'));

  test('itemFallsBackToKeyWhenNameIsAllPrep', () {
    expect(MeijerSearch.query(_item('Chopped', key: 'chopped')), 'chopped');
  });

  test('itemQueryUsesName', () {
    expect(MeijerSearch.query(_item('Roma tomatoes')), 'roma tomatoes');
  });

  test('urlEncodesSpacesAsPercent20', () {
    expect(MeijerSearch.url('roma tomatoes'), 'https://www.meijer.com/shopping/search.html?text=roma%20tomatoes');
  });

  test('urlEncodesSpecialCharacters', () {
    expect(
      MeijerSearch.url('half & half jalapeño'),
      'https://www.meijer.com/shopping/search.html?text=half%20%26%20half%20jalape%C3%B1o',
    );
  });

  test('urlForItem', () {
    expect(
      MeijerSearch.urlForItem(_item('Roma tomatoes')),
      'https://www.meijer.com/shopping/search.html?text=roma%20tomatoes',
    );
  });

  group('Dart:', () {
    // Deliberate deviation (see meijer_search.dart): Kotlin's no-op `replace(' ', ' ')` lost its no-break space, so the
    // real Kotlin MeijerSearch on JDK 21 answered 'juice and zest of 2 limes' for the first line. Dart normalises first.
    test('no-break spaces become spaces before the phrase rules (fixes the Kotlin copy slip)', () {
      expect(_q('Juice\u00A0and\u00A0zest\u00A0of\u00A02\u00A0limes'), 'limes');
      expect(_q('Juice and zest of 2 limes'), 'limes');
      expect(_q('salt\u00A0to\u00A0taste'), _q('salt to taste'));
    });
  });
}
