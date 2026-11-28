// Todd's change (1.0.37): Print a cookbook as a PDF (services/export/cookbook_pdf.dart).
import 'dart:io';
import 'dart:typed_data';

import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/services/export/cookbook_pdf.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  final CookbookFonts fonts = CookbookFonts(
    title: File('assets/fonts/anton_regular.ttf').readAsBytesSync(),
    body: File('assets/fonts/nunito_sans_regular.ttf').readAsBytesSync(),
    bold: File('assets/fonts/nunito_sans_bold.ttf').readAsBytesSync(),
  );
  final DateTime now = DateTime(2026, 11, 28);

  Recipe recipe(String id, String title, {bool favorite = false, List<String> tags = const <String>[], String? photo}) =>
      Recipe(id, title,
          favorite: favorite,
          tags: tags,
          photo: photo,
          servings: 4,
          prepMinutes: 15,
          cookMinutes: 75,
          description: 'A family favourite.',
          notes: 'Better the next day.',
          sourceName: 'Grandma',
          ingredients: <Ingredient>[
            IngredientParser.parse('½ cup crème fraîche'),
            IngredientParser.parse('2 jalapeños, seeded'),
            const Ingredient('1 tsp salt', section: 'For the sauce'),
          ],
          steps: <Step>[
            const Step('Heat the oven to 350°F.'),
            Step(List<String>.filled(400, 'Stir gently and keep going.').join(' ')), // longer than a page
            const Step('Serve.', section: 'To finish'),
          ]);

  test('makesAPdf_withAccentsFractionsAPhotoAndAStepLongerThanAPage', () async {
    final Directory tmp = Directory.systemTemp.createTempSync('cookbook');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final File photo = File('${tmp.path}/p.jpg')
      ..writeAsBytesSync(img.encodeJpg(img.Image(width: 2400, height: 1600)));
    final List<Recipe> box = <Recipe>[
      recipe('a', 'Zucchini bread', photo: photo.path),
      recipe('b', 'apple pie', favorite: true, tags: <String>['Dessert']),
      recipe('c', ''),
    ];
    final String path = await CookbookPdf.write(
      recipes: CookbookPdf.pick(box, const CookbookOptions(title: 'The Smith Family Cookbook')),
      options: const CookbookOptions(title: 'The Smith Family Cookbook'),
      fonts: fonts,
      dir: tmp,
      now: now,
      inPlace: true,
    );
    expect(path, endsWith('The-Smith-Family-Cookbook.pdf'));
    final Uint8List bytes = File(path).readAsBytesSync();
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    // The 2400 px photo went in shrunk: the whole book stays small.
    expect(bytes.length, lessThan(2 * 1024 * 1024));
  });

  test('pick_allFavoritesOrATag_inTitleOrder_myBoxOnly', () {
    final List<Recipe> box = <Recipe>[
      recipe('1', 'Soup', tags: <String>['Winter']),
      recipe('2', 'apple pie', favorite: true, tags: <String>['dessert']),
      Recipe('3', 'Their cake', boxId: 'group-1', favorite: true),
    ];
    List<String> ids(CookbookOptions o) => <String>[for (final Recipe r in CookbookPdf.pick(box, o)) r.id];
    expect(ids(const CookbookOptions(title: 'x')), <String>['2', '1']);
    expect(ids(const CookbookOptions(title: 'x', pick: CookbookPick.favorites)), <String>['2']);
    expect(ids(const CookbookOptions(title: 'x', pick: CookbookPick.tag, tag: 'WINTER ')), <String>['1']);
  });

  test('theContentsPage_knowsWhereEachRecipeStarts', () async {
    // Title page 1, contents page 2, then a recipe per page; the long step pushes the next recipe on.
    final Map<int, int> starts = CookbookPdf.startPages(
        <Recipe>[recipe('a', 'A'), recipe('b', 'B')], const CookbookOptions(title: 'x', photos: false), fonts, now);
    expect(starts[0], 3);
    expect(starts[1]! > 3, isTrue);
  });

  test('fileName_isSafe', () {
    expect(CookbookPdf.fileName('Mom\'s / best: recipes!'), 'Moms-best-recipes.pdf');
    expect(CookbookPdf.fileName('  '), 'Cookbook.pdf');
  });

  test('anEmptyBook_stillMakesAPdf', () async {
    final Uint8List bytes =
        await CookbookPdf.build(recipes: const <Recipe>[], options: const CookbookOptions(title: ''), fonts: fonts, now: now);
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
  });
}
