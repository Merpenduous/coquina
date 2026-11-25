// Port of domain/src/test/.../pantry/SpiceRackMoreOptionsTest.kt (7 tests).
//
// 0.2.3 spice rack "More options": less-common lists, variants, blends, categories and deterministic ids.
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/pantry/pantry.dart';
import 'package:test/test.dart';

void main() {
  final List<RackSection> rack = SpiceStarter.rackSections;
  RackSection section(String key) => rack.singleWhere((RackSection it) => it.key == key);

  test('fourSectionsInOrderWithBlendsNew', () {
    expect(rack.map((RackSection it) => it.key).toList(), <String>['herbs', 'spices', 'basics', 'blends']);
    expect(rack.map((RackSection it) => it.title).toList(), <String>['Herbs', 'Spices', 'Basics', 'Blends']);
    // The common pills are unchanged from 0.2.2.
    expect(section('herbs').common, SpiceStarter.herbs);
    expect(section('spices').common, SpiceStarter.spices);
    expect(section('basics').common, SpiceStarter.basics);
    expect(rack.every((RackSection it) => it.more.isNotEmpty), isTrue);
  });

  test('moreListsHoldTheLessCommonItems', () {
    expect(
      section('herbs').more.toSet().containsAll(<String>[
        'Tarragon', 'Chervil', 'Marjoram', 'Lovage', 'Savory', 'Lemongrass', 'Curry leaves', 'Fenugreek leaves',
      ]),
      isTrue,
    );
    expect(
      section('spices').more.toSet().containsAll(<String>[
        'Sumac', "Za'atar", 'Star anise', 'Green cardamom', 'Black cardamom', 'Asafoetida', 'Ajwain', 'Mace',
        'Fenugreek seed', 'Annatto', 'Long pepper',
      ]),
      isTrue,
    );
    final List<String> blends = <String>[...section('blends').common, ...section('blends').more];
    expect(
      blends.toSet().containsAll(<String>[
        'Garam masala', 'Ras el hanout', 'Baharat', 'Berbere', 'Chinese five-spice', 'Herbes de Provence', 'Furikake',
        'Shichimi togarashi',
      ]),
      isTrue,
    );
  });

  test('variantsMapPaprikaPepperAndChili', () {
    expect(SpiceStarter.variantsOf('Paprika'), <String>['Sweet paprika', 'Smoked paprika', 'Hot paprika']);
    expect(SpiceStarter.variantsOf('pepper'), <String>['Black pepper', 'White pepper', 'Pink peppercorns']);
    expect(SpiceStarter.variantsOf(' Chili '), <String>['Chili flakes', 'Chili powder', 'Chipotle powder', 'Ancho chili powder']);
    expect(SpiceStarter.variantsOf('Basil'), isEmpty);
    expect(section('spices').variants.map((StarterVariant it) => it.base).toList(), <String>['Paprika', 'Chili']);
    expect(section('basics').variants.map((StarterVariant it) => it.base).toList(), <String>['Pepper']);
  });

  test('extrasLeaveOutVariantKindsAlreadyAmongTheCommonPills', () {
    final RackSection spices = section('spices');
    expect(spices.extras.contains('Smoked paprika'), isFalse, reason: 'Smoked paprika is a common pill');
    expect(spices.extras.contains('Chili powder'), isFalse, reason: 'Chili powder is a common pill');
    expect(spices.extras.contains('Hot paprika'), isTrue);
    expect(spices.extras.contains('Chipotle powder'), isTrue);
    expect(section('basics').extras.contains('Black pepper'), isFalse);
    expect(section('basics').extras.contains('White pepper'), isTrue);
    // No name is offered twice within a section, and nothing common is also an extra.
    for (final RackSection s in rack) {
      expect(s.allNames.map((String it) => it.kotlinLowercase()).toSet().length, s.allNames.length);
      expect(s.extras.any((String e) => s.common.any((String it) => it.equalsIgnoreCase(e))), isFalse);
    }
  });

  test('extrasFileUnderTheirSection', () {
    expect(SpiceStarter.categoryOf('Tarragon'), PantryCategory.herbs);
    expect(SpiceStarter.categoryOf('sumac'), PantryCategory.spices);
    expect(SpiceStarter.categoryOf('Hot paprika'), PantryCategory.spices);
    expect(SpiceStarter.categoryOf('White pepper'), PantryCategory.basics);
    expect(SpiceStarter.categoryOf('Black pepper'), PantryCategory.basics);
    // Blends live under Spices in the pantry (no new stored category value).
    expect(SpiceStarter.categoryOf('Ras el hanout'), PantryCategory.spices);
    expect(SpiceStarter.categoryOf('Garam masala'), PantryCategory.spices);
  });

  test('extrasGetDeterministicStarterIds', () {
    final List<PantryItem> items =
        SpiceStarter.toPantryItems(<String>["Za'atar", 'Ras el hanout', 'Hot paprika', 'Pink peppercorns'], 5);
    expect(
      items.map((PantryItem it) => it.id).toList(),
      <String>['starter-za-atar', 'starter-ras-el-hanout', 'starter-hot-paprika', 'starter-pink-peppercorns'],
    );
    expect(
      SpiceStarter.toPantryItems(<String>["za'atar ", 'RAS EL HANOUT', 'hot  paprika', 'Pink Peppercorns'], 9)
          .map((PantryItem it) => it.id)
          .toList(),
      items.map((PantryItem it) => it.id).toList(),
    );
  });

  test('allNamesCoversEveryStepWithoutDuplicates', () {
    final List<String> all = SpiceStarter.allNames;
    expect(all.toSet().length, all.length);
    expect(all.toSet().containsAll(SpiceStarter.preselected), isTrue);
    expect(all.toSet().containsAll(<String>[...SpiceStarter.staples, ...SpiceStarter.fridge]), isTrue);
  });
}
