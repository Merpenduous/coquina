// Kotlin `internal object Files` (ui/importfile/ImportFileScreenTest.kt) and the Recipe Keeper zips of
// ImportRecipeKeeperScreenTest / RecipeKeeperWiringTest: made-up files only.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' as archive;
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

abstract final class Files {
  /// Kotlin: an 8 x 8 black JPEG from ImageIO.
  static final Uint8List jpeg = Uint8List.fromList(img.encodeJpg(img.Image(width: 8, height: 8)));

  /// An 8 x 8 JPEG of one colour (Kotlin ImportRecipeKeeperScreenTest `jpeg(rgb)`).
  static Uint8List jpegOf(int rgb) {
    final img.Image i = img.Image(width: 8, height: 8);
    img.fill(i, color: img.ColorRgb8((rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF));
    return Uint8List.fromList(img.encodeJpg(i));
  }

  static Uint8List zip(List<(String, List<int>)> files) {
    final archive.Archive a = archive.Archive();
    for (final (String n, List<int> b) in files) {
      a.addFile(archive.ArchiveFile.bytes(n, b));
    }
    return Uint8List.fromList(archive.ZipEncoder().encode(a));
  }

  static Uint8List paprika(List<String> names) => zip(<(String, List<int>)>[
        for (int i = 0; i < names.length; i++)
          (
            '$i.paprikarecipe',
            gzip.encode(utf8.encode(
              '{"uid":"U$i-${names[i]}","name":"${names[i]}","ingredients":"2 cups flour\\n1 egg",'
              '"directions":"Mix.\\n\\nBake.","categories":["Test Bakes"],"rating":4,\n'
              '                "photo_data":"${base64.encode(jpeg)}"}',
            )),
          ),
      ]);

  static final Uint8List copyMeThat = zip(<(String, List<int>)>[
    (
      'recipes.html',
      utf8.encode(
        '<html><body><div class="recipe"><div id="name">Test Curry</div><ul id="recipeIngredients"><li class="recipeIngredient">2 chilies</li></ul>\n'
        '            <ol id="recipeInstructions"><li class="instruction">Cook.</li></ol></div></body></html>',
      ),
    ),
  ]);

  static final Uint8List plain =
      utf8.encode('Test Porridge\n\nServes: 2\n\nIngredients:\n- 1 cup oats\n\nMethod\n1. Boil.\n2. Serve.\n');

  static final Uint8List page = utf8.encode(
    '<html><body><h1>Test Page Pie</h1><h2>Ingredients</h2><ul><li>1 cup flour</li><li>2 eggs</li></ul><h2>Directions</h2>'
    '<ol><li>Mix it.</li><li>Bake it.</li></ol></body></html>',
  );

  static Uint8List jsonLd(int n) => utf8.encode(<String>[
        for (int it = 1; it <= n; it++)
          '{"@type":"Recipe","name":"Test Dish Number $it","recipeIngredient":["1 cup thing $it","2 eggs"],'
              '"recipeInstructions":"Do it."}',
      ].join(',').let((String s) => '[$s]'));

  /// The Recipe Keeper fixture page the Kotlin tests read from importer/src/test/resources (copied in Phase 2).
  static Uint8List recipeKeeperHtml() =>
      File(p.join('test', 'importer', 'fixtures', 'recipekeeper', 'recipes.html')).readAsBytesSync();

  static const String frittataId = '11111111-aaaa-4bbb-8ccc-000000000001';
  static const String chiliId = '22222222-aaaa-4bbb-8ccc-000000000002';
}

extension _Let<T> on T {
  R let<R>(R Function(T) f) => f(this);
}

/// A scratch folder for one test: the app's files + cache dir (testCloud passes one folder as both).
Directory scratchDir() {
  final Directory d = Directory.systemTemp.createTempSync('coquina-import-');
  return d;
}

/// Kotlin `file(bytes, name)`: written into its own folder, answered as a `file:` uri.
String fileUri(Directory dir, List<int> bytes, String name) {
  final Directory d = Directory(p.join(dir.path, 'picked-${DateTime.now().microsecondsSinceEpoch}'))
    ..createSync(recursive: true);
  final File f = File(p.join(d.path, name))..writeAsBytesSync(bytes);
  return Uri.file(f.path).toString();
}

void deleteQuietly(Directory d) {
  try {
    if (d.existsSync()) d.deleteSync(recursive: true);
  } on Object {
    // Windows may still hold a file for a moment.
  }
}
