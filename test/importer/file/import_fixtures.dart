// Port of importer/src/test/.../file/ImportFixtures.kt: every file here is made up in code: invented dishes,
// flat-colour pictures. Nothing comes from any app or person.
//
// The JPEG is the exact bytes javax.imageio wrote for 0x3366AA on JDK 21 (Dart has no JPEG encoder), recorded by
// tools/parity/port-harnesses/importer-file into fixtures/recipekeeper/jpeg_3366aa.jpg. Zips are written the way
// java.util.zip.ZipOutputStream writes them ([javaZip]) and gzip the way GZIPOutputStream does ([gzip]);
// import_file_parity_test.dart checks the text fixtures against the Kotlin-built bytes.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' as archive;

import '../recipekeeper/recipe_keeper_fixture.dart';

abstract final class ImportFixtures {
  static final Uint8List jpeg = RecipeKeeperFixture.jpeg(0x3366AA);
  static final String jpeg64 = base64.encode(jpeg);

  /// Kotlin `zip(vararg files: Pair<String, ByteArray>)`.
  static Uint8List zip(List<(String, List<int>)> files) =>
      javaZip(<String, List<int>>{for (final (String, List<int>) f in files) f.$1: f.$2});

  /// `GZIPOutputStream`: header with OS 255 and no time, the deflated bytes, CRC-32 and size.
  static Uint8List gzip(List<int> b) {
    final BytesBuilder out = BytesBuilder(copy: false)
      ..add(<int>[0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 0xFF])
      ..add(ZLibEncoder(raw: true).convert(b));
    final int crc = archive.getCrc32(b);
    final int size = b.length & 0xFFFFFFFF;
    out.add(<int>[crc & 0xFF, (crc >> 8) & 0xFF, (crc >> 16) & 0xFF, (crc >> 24) & 0xFF]);
    out.add(<int>[size & 0xFF, (size >> 8) & 0xFF, (size >> 16) & 0xFF, (size >> 24) & 0xFF]);
    return out.takeBytes();
  }

  /// Kotlin `paprikaJson(name, photo = jpeg64, uid = "UID-" + name.replace(' ', '-'))`.
  static String paprikaJson(String name, [String? photo, String? uid]) {
    final String u = uid ?? 'UID-${name.replaceAll(' ', '-')}';
    final String p = photo ?? jpeg64;
    return '{"uid":"$u","name":"$name","description":"Made up.",\n'
        '        "ingredients":"1 1/2 cups ingredient one\\nFor the glaze:\\n2-3 tbsp ingredient two","directions":"Mix it.\\n\\nBake it.","servings":"4-6",\n'
        '        "prep_time":"10 mins","cook_time":"1 hr 5 min","total_time":"overnight","rating":4,"categories":["Dinner","Test Bakes"],\n'
        '        "notes":"Line one\\nLine two","difficulty":"Easy","source":"Test Notebook","source_url":"https://example.com/$u",\n'
        '        "image_url":"https://example.com/p.jpg","photo_data":"$p","photos":[]}';
  }

  static Uint8List paprika(List<String> names) => zip(<(String, List<int>)>[
        for (final String it in names) ('$it.paprikarecipe', gzip(utf8.encode(paprikaJson(it)))),
      ]);

  static const String recipeSage = '{"recipes":[{"@context":"http://schema.org","@type":"Recipe","identifier":"sage-1","name":"Test Dish A",\n'
      '        "description":"D","image":["https://example.com/a.jpg"],"prepTime":"PT10M","totalTime":"ages","recipeIngredient":["[Base]","1 c flour","[Top]","2 tbsp sugar"],\n'
      '        "recipeInstructions":[{"@type":"HowToSection","name":"Base"},{"@type":"HowToStep","text":"Mix."},{"@type":"HowToSection","name":"Top"},{"@type":"HowToStep","text":"Sprinkle."}],\n'
      '        "recipeYield":"4 servings","recipeCategory":["One","Two","Three","Four"],"creditText":"Test Aunt","isBasedOn":"https://example.com/src",\n'
      '        "comment":[{"@type":"Comment","name":"Author Notes","text":"My note"}],"aggregateRating":{"ratingValue":5,"bestRating":"5"}}]}';

  static final String jsonLd =
      '[{"@context":"https://schema.org","@type":["Recipe","Thing"],"name":"Test Soup","recipeIngredient":["1 onion"],"recipeInstructions":"1. Chop. 2. Boil.",\n'
      '        "aggregateRating":{"ratingValue":4.9},"image":{"@type":"ImageObject","url":"data:image/jpeg;base64,$jpeg64"},"author":{"name":"Test Cook"}},\n'
      '        {"@graph":[{"@type":"schema:Recipe","name":"Test Stew","recipeIngredient":["2 carrots"],"recipeInstructions":[{"@type":"HowToSection","name":"Start","itemListElement":[{"@type":"HowToStep","text":"Cook <b>well</b>."}]}]}]}]';

  static String tandoorRecipe(String name) =>
      '{"name":"$name","description":"d","keywords":[{"name":"Lunch"},{"name":"Test"}],"working_time":15,"waiting_time":30,"servings":2,\n'
      '        "servings_text":"","source_url":"https://example.com/t","steps":[{"name":"Dough","instruction":"Knead.","order":0,"ingredients":[\n'
      '        {"food":{"name":"flour"},"unit":{"name":"g"},"amount":"250.0000","note":"sifted","order":0,"is_header":false,"no_amount":false},\n'
      '        {"food":null,"unit":null,"amount":0,"note":"Filling","order":1,"is_header":true},\n'
      '        {"food":{"name":"salt"},"unit":null,"amount":0,"order":2,"no_amount":true}]}]}';

  static Uint8List tandoor() => zip(<(String, List<int>)>[
        ('1.zip', zip(<(String, List<int>)>[('recipe.json', utf8.encode(tandoorRecipe('Test Bread'))), ('image.jpg', jpeg)])),
        ('2.zip', zip(<(String, List<int>)>[('recipe.json', utf8.encode(tandoorRecipe('Test Roll')))])),
      ]);

  static const String mealieRecipe =
      '{"id":"0b0b0b0b-1111-2222-3333-444444444444","name":"Test Mealie Dish","slug":"test-mealie-dish","recipe_servings":4.0,"recipe_yield":"",\n'
      '        "prep_time":"15 minutes","recipe_category":[{"name":"Dinner"}],"tags":[{"name":"Test"}],"rating":3.0,"org_url":"https://example.com/m",\n'
      '        "recipe_ingredient":[{"title":"Sauce","display":"2 cups tomato"},{"quantity":1.5,"unit":{"name":"tsp"},"food":{"name":"salt"},"note":"fine","display":""}],\n'
      '        "recipe_instructions":[{"title":"Go","summary":"","text":"Stir."},{"title":"","text":"Serve."}],"notes":[{"title":"Tip","text":"Hot."}]}';

  static Uint8List mealieExport() => zip(<(String, List<int>)>[
        ('recipes/test-mealie-dish/test-mealie-dish.json', utf8.encode(mealieRecipe)),
        ('recipes/test-mealie-dish/images/original.jpg', jpeg),
      ]);

  static const String secret = 'never-read-me';

  static Uint8List mealieBackup() => zip(<(String, List<int>)>[
        (
          'database.json',
          utf8.encode('{"users":[{"id":1,"name":"$secret","password":"$secret"}],"alembic_version":[{"version_num":"x"}],\n'
              '            "recipes":[{"id":"0b0b0b0b111122223333444444444444","user_id":"$secret","name":"Backup Dish","slug":"backup-dish","recipe_servings":4,"group_id":"g1","household_id":"h1"},\n'
              '            {"id":"2","name":"Other House","group_id":"g1","household_id":"h2"}],\n'
              '            "recipes_ingredients":[{"recipe_id":"0b0b0b0b111122223333444444444444","position":1,"quantity":2,"unit_id":"u","food_id":"f","note":"diced"},\n'
              '            {"recipe_id":"0b0b0b0b111122223333444444444444","position":0,"title":"Top","quantity":1,"note":"pinch of salt","original_text":"1 pinch of salt"}],\n'
              '            "recipe_instructions":[{"recipe_id":"0b0b0b0b111122223333444444444444","position":0,"title":"","summary":"","text":"Cook."}],\n'
              '            "ingredient_foods":[{"id":"f","name":"onion"}],"ingredient_units":[{"id":"u","name":"cup"}],\n'
              '            "categories":[{"id":"c","name":"Cat"}],"recipes_to_categories":[{"recipe_id":"0b0b0b0b111122223333444444444444","category_id":"c"}],\n'
              '            "notes":[{"recipe_id":"0b0b0b0b111122223333444444444444","title":"","text":"N"}]}'),
        ),
        ('data/recipes/0b0b0b0b-1111-2222-3333-444444444444/images/original.jpg', jpeg),
        ('data/.secret', utf8.encode(secret)),
      ]);

  static String mealMaster([String title = 'Test Pot Pie']) => <String>[
        'MMMMM----- Recipe via Meal-Master (tm) v8.05',
        '',
        '      Title: $title',
        ' Categories: Test, Main dish',
        '      Yield: 6 Servings',
        '',
        '${'      2 c  Flour'.padRight(41)}      1 T  Sugar',
        '${'  1 1/2 ts Salt'.padRight(41)}      2    Eggs',
        '      1 lb Something with a long name',
        '           -that goes on',
        '',
        'MMMMM---------------------------FILLING-----------------------------',
        '      3    Apples',
        '',
        '  Mix the flour',
        '  and the salt.',
        '',
        '  Bake 40 minutes.',
        '',
        'MMMMM',
        '',
      ].join('\r\n');

  static String mxp([String title = 'Test Cobbler']) => <String>[
        '                     *  Exported from  MasterCook  *',
        '',
        '                           $title',
        '',
        'Recipe By     : Test Cook',
        'Serving Size  : 6    Preparation Time :0:30',
        'Categories    : Desserts                         Test Things',
        '',
        '  Amount  Measure       Ingredient -- Preparation Method',
        '--------  ------------  --------------------------------',
        '   2      cups          peaches -- sliced',
        '     1/2  teaspoon      salt',
        '                        ***TOPPING***',
        '   1      cup           oats',
        '                        Cinnamon',
        '',
        'Mix the fruit.',
        '',
        'Bake until done.',
        '',
        'Source:',
        '  "Test Book"',
        'T(Cook Time):',
        '  "0:45"',
        '',
        '                   - - - - - - - - - - - - - - - - - - ',
        '',
        'Per serving: 100 Calories',
        '',
        'NOTES : Keep it warm.',
        '',
        'Nutr. Assoc. : 0 0 0',
        '',
      ].join('\n');

  static const String mx2 = '<?xml version="1.0" standalone="yes" encoding="ISO-8859-1"?>\n<!DOCTYPE mx2 SYSTEM "mx2.dtd">\n'
      '<mx2 source="MasterCook"><Summ><Nam>Test Pan Cake</Nam></Summ>'
      '<RcpE name="Test Pan Cake" author="A & B"><Serv qty="8"/><PrpT elapsed="0:20"/><CatS><CatT>Cakes</CatT></CatS>'
      '<IngR name="butter" unit="cup" qty="1/2"><IPrp>melted</IPrp></IngR><IngR name="one 6" pan" unit="" qty="1"></IngR>'
      '<IngR name="===Icing===" unit="" qty=""/><IngR name="sugar" unit="cups" qty="2"/>'
      '<DirS><DirT>Beat\u0005 it.</DirT><DirT>Bake it.</DirT></DirS><Desc>Nice</Desc><Srce>Test Source</Srce>'
      '<AltS label="Internet Address" source="http://example.com/x"/><RatS><RatE name="Taste" value="8"/></RatS><Note>Keep.</Note></RcpE>'
      '<RcpE name="Second"><DirS><DirT>Go.</DirT></DirS></RcpE></mx2>';

  static String fdx({String? image, String extra = ''}) =>
      '<?xml version="1.0"?><fdx><Recipes><Recipe Name="Test Pie" Servings="8" PreparationTime="20 minutes" RecipeTypes="Pies,Test" '
      'Comments="Good" Source="Aunt" WebPage="https://example.com/pie" CookbookID="7"><RecipeIngredients><RecipeIngredient Quantity="2" Unit="cups" Ingredient="flour"/>'
      '<RecipeIngredient Quantity="" Unit="" Ingredient="salt"/></RecipeIngredients><RecipeNutrition 1Bad-Name="x" ="y"/>'
      '<RecipeProcedures><RecipeProcedure><ProcedureText>Roll.</ProcedureText></RecipeProcedure><RecipeProcedure><ProcedureText>Bake.</ProcedureText></RecipeProcedure></RecipeProcedures>'
      '<RecipeTip>Chill it.</RecipeTip><RecipeImage$extra>${image ?? jpeg64}</RecipeImage></Recipe></Recipes><Cookbooks><Cookbook ID="7" Name="My Cookbook"/></Cookbooks></fdx>';

  static String planToEat() =>
      '﻿Title,Course,Cuisine,Main Ingredient,Description,Source,Url,Url Host,Prep Time,Cook Time,Total Time,Servings,Yield,Ingredients,Directions,Tags,Rating,Public Url,Photo Url,Private,Calories\r\n'
      'Test Wrap,Lunch,Testish,Beans,Nice,Test Site,https://example.com/w,example.com,10 min,20 min,,4,,"1 cup beans\n, pepper\nFor the sauce:\n2 tbsp ""hot"" sauce","Mix.\nWrap.","a, b",4,,https://example.com/w.jpg,no,200\r\n'
      'Second,,,,,,,,,,,,,1 egg,Boil.,,,,,,\r\n';

  static String copyMeThatHtml([String second = '']) =>
      '<html><body><div class="recipe"><img class="recipeImage" src="images/a.jpg"><div id="name">Test Curry</div>\n'
      '        <a id="original_link" href="https://example.com/curry">Example Site</a><div id="description">Warm</div><span>Tags: </span><span class="recipeCategory">Spicy</span>\n'
      '        <span id="ratingValue">4</span><div id="extra_info"><span id="starred">x</span></div><span id="recipeYield">Serves 4</span>\n'
      '        <ul id="recipeIngredients"><li class="recipeIngredient_subheader">Paste</li><li class="recipeIngredient">2 chilies</li><li class="recipeIngredient_spacer"></li><li class="recipeIngredient">1 onion</li></ul>\n'
      '        <ol id="recipeInstructions"><li class="instruction_subheader">Start</li><li class="instruction">Blend.</li><li class="instruction">Cook.</li></ol>\n'
      '        <ul id="recipeNotes"><li class="recipeNote">Freeze it.</li></ul></div>\n'
      '        <div class="recipe"><div id="name">Test Rice</div><ul id="recipeIngredients"><li class="recipeIngredient">1 cup rice</li></ul></div>$second</body></html>';

  static Uint8List copyMeThat() =>
      zip(<(String, List<int>)>[('recipes.html', utf8.encode(copyMeThatHtml())), ('images/a.jpg', jpeg)]);

  static const String plain = 'Test Porridge\n'
      '\n'
      'Serves: 2\n'
      'Prep time: 5 minutes\n'
      'Source: https://example.com/p\n'
      '\n'
      'Ingredients:\n'
      '- 1 cup oats\n'
      'For the top:\n'
      '- 2 tbsp honey\n'
      '\n'
      'Method\n'
      '1. Boil.\n'
      '2. Serve.\n'
      '\n'
      'Notes\n'
      'Good cold.\n';

  static File file(Directory dir, List<int> bytes, [String name = 'in.bin']) =>
      File('${dir.path}${Platform.pathSeparator}$name')..writeAsBytesSync(bytes);
}

/// java.util.Random (the 48-bit LCG), for the Kotlin tests that draw from it. VM only (relies on 64-bit wrapping).
final class JavaRandom {
  JavaRandom(int seed) : _seed = (seed ^ 0x5DEECE66D) & _mask;

  static const int _mask = (1 << 48) - 1;
  int _seed;

  int _next(int bits) {
    _seed = (_seed * 0x5DEECE66D + 0xB) & _mask;
    return (_seed >> (48 - bits)).toSigned(32);
  }

  int nextInt([int? bound]) {
    if (bound == null) return _next(32);
    int r = _next(31);
    final int m = bound - 1;
    if (bound & m == 0) return ((bound * r) >> 31).toSigned(32);
    for (int u = r; (u - (r = u % bound) + m).toSigned(32) < 0; u = _next(31)) {}
    return r;
  }

  bool nextBoolean() => _next(1) != 0;

  void nextBytes(Uint8List bytes) {
    int i = 0;
    while (i < bytes.length) {
      int rnd = nextInt();
      for (int n = (bytes.length - i < 4 ? bytes.length - i : 4); n-- > 0; rnd >>= 8) {
        bytes[i++] = rnd & 0xFF;
      }
    }
  }
}
