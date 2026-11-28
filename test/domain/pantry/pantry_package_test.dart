// Todd's barcode pantry (2026-11-28): exact package amounts from a scan, kept as "500 g pack" first in the note, and
// cooking takes exactly what a recipe used from such an item.
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/pantry/pantry.dart';
import 'package:coquina/domain/pantry/pantry_draw.dart';
import 'package:coquina/domain/pantry/pantry_package.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:test/test.dart';

Recipe _recipe(List<String> lines) => Recipe('r', 'R', ingredients: lines.map(IngredientParser.parse).toList());

void main() {
  test("Open Food Facts' numbers only: weight or volume, never a guess", () {
    expect(PantryPackage.fromOpenFoodFacts(500, 'g'), const PantryPackage(500, MeasureUnit.g));
    expect(PantryPackage.fromOpenFoodFacts('1.5', 'L'), const PantryPackage(1.5, MeasureUnit.l));
    expect(PantryPackage.fromOpenFoodFacts(75, 'cl'), const PantryPackage(750, MeasureUnit.ml));
    expect(PantryPackage.fromOpenFoodFacts(16, 'oz'), const PantryPackage(16, MeasureUnit.oz));
    expect(PantryPackage.fromOpenFoodFacts(12, 'fl oz'), const PantryPackage(12, MeasureUnit.flOz));
    expect(PantryPackage.fromOpenFoodFacts(6, 'pieces'), isNull);
    expect(PantryPackage.fromOpenFoodFacts(null, 'g'), isNull);
    expect(PantryPackage.fromOpenFoodFacts('about 500', 'g'), isNull);
    expect(PantryPackage.fromOpenFoodFacts(0, 'g'), isNull);
    expect(PantryPackage.fromOpenFoodFacts(500, null), isNull);
  });

  test('the note: written first, read back, replaced on a new scan, the rest kept', () {
    const PantryPackage p = PantryPackage(500, MeasureUnit.g);
    expect(p.label, '500 g pack');
    expect(const PantryPackage(1.5, MeasureUnit.l).label, '1.5 L pack');
    expect(p.noteWith(null), '500 g pack');
    expect(p.noteWith('top shelf'), '500 g pack · top shelf');
    expect(p.noteWith('1 kg pack · top shelf'), '500 g pack · top shelf');
    expect(PantryPackage.inNote('500 g pack · top shelf'), p);
    expect(PantryPackage.inNote('1.5 l pack'), const PantryPackage(1.5, MeasureUnit.l));
    expect(PantryPackage.inNote('16 oz pack'), const PantryPackage(16, MeasureUnit.oz));
    expect(PantryPackage.inNote('About 8 left'), isNull);
    expect(PantryPackage.inNote('Use by Thu'), isNull);
    expect(PantryPackage.inNote('2 boxes pack'), isNull);
    expect(PantryPackage.inNote(null), isNull);
  });

  test('share used: same kind compares exactly (scaled); a count or weight-vs-volume does not', () {
    const PantryPackage pasta = PantryPackage(500, MeasureUnit.g);
    expect(pasta.shareUsedBy(IngredientParser.parse('200 g spaghetti')), closeTo(0.4, 1e-9));
    expect(pasta.shareUsedBy(IngredientParser.parse('200 g spaghetti'), factor: 2), closeTo(0.8, 1e-9));
    expect(pasta.shareUsedBy(IngredientParser.parse('1 lb spaghetti')), closeTo(453.592 / 500, 1e-9));
    expect(pasta.shareUsedBy(IngredientParser.parse('2 cups spaghetti')), isNull);
    expect(pasta.shareUsedBy(IngredientParser.parse('spaghetti')), isNull);
    expect(const PantryPackage(1, MeasureUnit.l).shareUsedBy(IngredientParser.parse('1 cup milk')), closeTo(0.236588, 1e-9));
  });

  test('cooking takes exactly what the recipe used from a scanned item, uncapped, any category', () {
    final PantryItem pasta = PantryItem('p', 'Spaghetti', category: PantryCategory.pantry, note: '500 g pack');
    final PantryItem milk = PantryItem('m', 'Milk', category: PantryCategory.fridge, note: '1 l pack · organic');
    final List<PantryUse> uses =
        PantryDraw.draw(_recipe(<String>['400 g spaghetti', '1 cup milk']), <PantryItem>[pasta, milk], 7);
    final Map<String, PantryItem> after = <String, PantryItem>{for (final PantryUse u in uses) u.after.id: u.after};
    expect(after['p']!.fraction, closeTo(0.2, 1e-3), reason: '400 of 500 g, more than the 0.34 cap');
    expect(after['p']!.level, PantryLevel.ofFraction(0.2));
    expect(after['m']!.fraction, closeTo(1 - 0.236588, 1e-3)); // the gauge keeps 3 places
    expect(after['p']!.usesSinceRestock, 1);

    // The same recipe twice empties it (never below 0).
    final PantryItem twice = PantryDraw.draw(_recipe(<String>['400 g spaghetti']), <PantryItem>[after['p']!], 8).single.after;
    expect(twice.fraction, 0.0);
  });

  test('no package in the note: the draw is exactly as before (a fridge item keeps its manual gauge)', () {
    final PantryItem milk = PantryItem('m', 'Milk', category: PantryCategory.fridge, note: 'About half');
    final PantryItem after = PantryDraw.draw(_recipe(<String>['1 cup milk']), <PantryItem>[milk], 7).single.after;
    expect(after.fraction, 1.0);
    expect(after.usesSinceRestock, 1);
    expect(PantryLogic.isAssumed('Milk'), isFalse);
  });

  test('typed in the Package size box; removing it keeps the rest of the note', () {
    expect(PantryPackage.typed('500 g'), const PantryPackage(500, MeasureUnit.g));
    expect(PantryPackage.typed('500g'), const PantryPackage(500, MeasureUnit.g));
    expect(PantryPackage.typed('1,5 l'), const PantryPackage(1.5, MeasureUnit.l));
    expect(PantryPackage.typed(' 16 oz pack '), const PantryPackage(16, MeasureUnit.oz));
    expect(PantryPackage.typed('33 cl'), const PantryPackage(330, MeasureUnit.ml));
    expect(PantryPackage.typed('a bag'), isNull);
    expect(PantryPackage.typed('6 eggs'), isNull);
    expect(PantryPackage.typed(''), isNull);
    expect(const PantryPackage(500, MeasureUnit.g).amountText, '500 g');
    expect(PantryPackage.noteWithout('500 g pack · top shelf'), 'top shelf');
    expect(PantryPackage.noteWithout('500 g pack'), isNull);
    expect(PantryPackage.noteWithout('top shelf'), 'top shelf');
  });
}
