// Todd's change (1.0.37, from the ideas board and Todd 2026-11-28 04:18Z: "Print a cookbook as a PDF"): Settings >
// Print a cookbook makes one PDF of the recipe box (or the favourites, or one tag) - a title page, a contents page,
// then every recipe starting on a new page with its photo, ingredients, method and notes - and hands it to the share
// sheet (print it, save it to Files / Drive, send it).
//
// Pure Dart (package:pdf, Apache-2.0), written in another isolate, so a box of hundreds of recipes never stalls the
// screen. Photos: only the phone's own files (a web photo would need the network), shrunk to 1000 px wide JPEGs so a
// big box stays a sensible size; a photo that can't be read is left out. Fonts: the app's own Anton (titles) and
// Nunito Sans (text), so accents and fractions print.
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../../domain/recipe_photos.dart';

/// Which recipes go in.
enum CookbookPick { all, favorites, tag }

final class CookbookOptions {
  const CookbookOptions({required this.title, this.pick = CookbookPick.all, this.tag, this.photos = true});

  final String title;
  final CookbookPick pick;

  /// With [CookbookPick.tag]: the tag (case ignored).
  final String? tag;
  final bool photos;
}

/// The fonts, read from the app's assets by the caller (rootBundle is not reachable from another isolate).
final class CookbookFonts {
  const CookbookFonts({required this.title, required this.body, required this.bold});

  final Uint8List title;
  final Uint8List body;
  final Uint8List bold;
}

abstract final class CookbookPdf {
  static const String folder = 'cookbooks';
  static const int photoWidth = 1000;
  static const int maxPhotoBytes = 25 * 1024 * 1024;

  /// US Letter less the 54 pt side margins.
  static const double _contentWidth = 612 - 108;

  /// The recipes [o] picks from [box], in title order. Only "my" recipes (not group boxes, which are other people's).
  static List<Recipe> pick(List<Recipe> box, CookbookOptions o) {
    final String tag = (o.tag ?? '').kotlinTrim().toLowerCase();
    final List<Recipe> out = <Recipe>[
      for (final Recipe r in box)
        if (r.boxId == myBox &&
            switch (o.pick) {
              CookbookPick.all => true,
              CookbookPick.favorites => r.favorite,
              CookbookPick.tag => r.tags.any((String t) => t.kotlinTrim().toLowerCase() == tag),
            })
          r,
    ];
    out.sort((Recipe a, Recipe b) {
      final int c = a.title.toLowerCase().compareTo(b.title.toLowerCase());
      return c != 0 ? c : a.id.compareTo(b.id);
    });
    return out;
  }

  /// A file name for the cookbook: its title, made safe.
  static String fileName(String title) {
    final String safe = title.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').kotlinTrim().replaceAll(RegExp(r'\s+'), '-');
    return '${safe.isEmpty ? 'Cookbook' : safe}.pdf';
  }

  /// Writes the PDF into `<dir>/cookbooks/` (old ones there are removed) and returns its path. [inPlace] = on this
  /// isolate (tests).
  static Future<String> write({
    required List<Recipe> recipes,
    required CookbookOptions options,
    required CookbookFonts fonts,
    required Directory dir,
    required DateTime now,
    bool inPlace = false,
  }) async {
    final Directory out = Directory(p.join(dir.path, folder));
    try {
      if (out.existsSync()) out.deleteSync(recursive: true);
    } on FileSystemException {
      // a file still open in a share target: kept, written beside
    }
    out.createSync(recursive: true);
    final String path = p.join(out.path, fileName(options.title));
    Future<String> job() async {
      final Uint8List bytes = await build(recipes: recipes, options: options, fonts: fonts, now: now);
      File(path).writeAsBytesSync(bytes, flush: true);
      return path;
    }

    return inPlace ? job() : Isolate.run(job);
  }

  /// The PDF's bytes. Made twice: the first pass finds the page each recipe starts on (with placeholder numbers of the
  /// same width on the contents page, so nothing moves), the second prints them.
  static Future<Uint8List> build({
    required List<Recipe> recipes,
    required CookbookOptions options,
    required CookbookFonts fonts,
    required DateTime now,
  }) async {
    final List<Uint8List?> photos = <Uint8List?>[for (final Recipe r in recipes) options.photos ? _photoBytes(r.photo) : null];
    final Map<int, int> starts = <int, int>{};
    _document(recipes, photos, options, fonts, now, null, starts); // laid out as pages are added
    final pw.Document doc = _document(recipes, photos, options, fonts, now, Map<int, int>.of(starts), <int, int>{});
    return doc.save();
  }

  /// Tests: the page each recipe starts on.
  static Map<int, int> startPages(List<Recipe> recipes, CookbookOptions options, CookbookFonts fonts, DateTime now) {
    final Map<int, int> starts = <int, int>{};
    // Pages are laid out as they are added, so the starts are known without saving.
    _document(recipes, <Uint8List?>[for (final Recipe _ in recipes) null], options, fonts, now, null, starts);
    return starts;
  }

  static pw.Document _document(List<Recipe> recipes, List<Uint8List?> photos, CookbookOptions options,
      CookbookFonts fonts, DateTime now, Map<int, int>? pages, Map<int, int> record) {
    final pw.Font titleFont = pw.Font.ttf(ByteData.sublistView(fonts.title));
    final pw.Font body = pw.Font.ttf(ByteData.sublistView(fonts.body));
    final pw.Font bold = pw.Font.ttf(ByteData.sublistView(fonts.bold));
    final pw.ThemeData theme = pw.ThemeData.withFont(base: body, bold: bold, italic: body, boldItalic: bold);
    final String title = options.title.kotlinTrim().isEmpty ? 'Our cookbook' : options.title.kotlinTrim();
    final pw.Document doc = pw.Document(title: title, creator: 'Coquina', theme: theme);
    const PdfPageFormat format = PdfPageFormat.letter;
    const pw.EdgeInsets margin = pw.EdgeInsets.fromLTRB(54, 54, 54, 48);
    pw.TextStyle display(double size) => pw.TextStyle(font: titleFont, fontSize: size);
    const PdfColor accent = PdfColor.fromInt(0xFF9A3412);
    const PdfColor muted = PdfColor.fromInt(0xFF57534E);

    doc.addPage(pw.Page(
      pageFormat: format,
      margin: margin,
      build: (pw.Context ctx) => pw.Center(
        child: pw.Column(mainAxisSize: pw.MainAxisSize.min, children: <pw.Widget>[
          pw.Text(title, style: display(44), textAlign: pw.TextAlign.center),
          pw.SizedBox(height: 18),
          pw.Container(width: 80, height: 3, color: accent),
          pw.SizedBox(height: 18),
          pw.Text(recipes.length == 1 ? '1 recipe' : '${recipes.length} recipes',
              style: const pw.TextStyle(fontSize: 14, color: muted)),
          pw.SizedBox(height: 6),
          pw.Text(_monthYear(now), style: const pw.TextStyle(fontSize: 12, color: muted)),
        ]),
      ),
    ));

    if (recipes.isNotEmpty) {
      doc.addPage(pw.MultiPage(
        pageFormat: format,
        margin: margin,
        maxPages: 200,
        build: (pw.Context ctx) => <pw.Widget>[
          pw.Text('Contents', style: display(28)),
          pw.SizedBox(height: 12),
          for (int i = 0; i < recipes.length; i++)
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 2),
              child: pw.Row(children: <pw.Widget>[
                pw.Expanded(child: pw.Text(_name(recipes[i]), style: const pw.TextStyle(fontSize: 11), maxLines: 1)),
                pw.SizedBox(width: 12),
                pw.SizedBox(
                  width: 30,
                  child: pw.Text(pages == null ? '999' : '${pages[i] ?? ''}',
                      textAlign: pw.TextAlign.right, style: const pw.TextStyle(fontSize: 11, color: muted)),
                ),
              ]),
            ),
        ],
      ));
    }

    for (int i = 0; i < recipes.length; i++) {
      final int index = i;
      doc.addPage(pw.MultiPage(
        pageFormat: format,
        margin: margin,
        maxPages: 60,
        footer: (pw.Context ctx) => pw.Container(
          alignment: pw.Alignment.centerRight,
          child: pw.Text('${ctx.pageNumber}', style: const pw.TextStyle(fontSize: 9, color: muted)),
        ),
        build: (pw.Context ctx) => <pw.Widget>[
          // Laid out on the page the recipe starts on (MultiPage's own build context has no page yet).
          pw.Builder(builder: (pw.Context page) {
            record.putIfAbsent(index, () => page.pageNumber);
            return pw.SizedBox();
          }),
          ..._recipe(recipes[index], photos[index], display, accent, muted),
        ],
      ));
    }
    return doc;
  }

  static String _name(Recipe r) => r.title.kotlinTrim().isEmpty ? 'Untitled recipe' : r.title.kotlinTrim();

  static List<pw.Widget> _recipe(Recipe r, Uint8List? photo, pw.TextStyle Function(double) display, PdfColor accent,
      PdfColor muted) {
    final String name = _name(r);
    final List<String> meta = <String>[
      if (r.servings != null) 'Serves ${r.servings}' else if ((r.yieldText ?? '').kotlinIsNotBlank) r.yieldText!.kotlinTrim(),
      if (r.prepMinutes != null) 'Prep ${_minutes(r.prepMinutes!)}',
      if (r.cookMinutes != null) 'Cook ${_minutes(r.cookMinutes!)}',
      if (r.totalMinutes != null && r.prepMinutes == null && r.cookMinutes == null) 'Total ${_minutes(r.totalMinutes!)}',
    ];
    final List<pw.Widget> out = <pw.Widget>[
      pw.Text(name, style: display(26)),
      if (meta.isNotEmpty) pw.Padding(
        padding: const pw.EdgeInsets.only(top: 4),
        child: pw.Text(meta.join('   ·   '), style: pw.TextStyle(fontSize: 10, color: muted)),
      ),
      if (r.description.kotlinIsNotBlank)
        pw.Padding(padding: const pw.EdgeInsets.only(top: 8), child: pw.Paragraph(text: r.description.kotlinTrim())),
      if (photo != null)
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 10),
          child: pw.ClipRRect(
            horizontalRadius: 8,
            verticalRadius: 8,
            child: pw.Image(pw.MemoryImage(photo), height: 230, width: _contentWidth, fit: pw.BoxFit.cover),
          ),
        )
      else
        pw.SizedBox(height: 10),
    ];
    pw.Widget heading(String t) => pw.Padding(
          padding: const pw.EdgeInsets.only(top: 10, bottom: 4),
          child: pw.Text(t.toUpperCase(), style: pw.TextStyle(fontSize: 11, color: accent, fontWeight: pw.FontWeight.bold)),
        );
    if (r.ingredients.isNotEmpty) {
      out.add(heading('Ingredients'));
      String? section;
      for (final Ingredient i in r.ingredients) {
        final String? s = i.section?.kotlinTrim();
        if (s != null && s.isNotEmpty && s != section) {
          section = s;
          out.add(pw.Padding(
              padding: const pw.EdgeInsets.only(top: 6, bottom: 2),
              child: pw.Text(s, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11))));
        }
        out.add(pw.Bullet(text: i.raw.kotlinTrim(), style: const pw.TextStyle(fontSize: 11), bulletSize: 3.5));
      }
    }
    if (r.steps.isNotEmpty) {
      out.add(heading('Method'));
      String? section;
      int n = 0;
      for (final Step st in r.steps) {
        final String? s = st.section?.kotlinTrim();
        if (s != null && s.isNotEmpty && s != section) {
          section = s;
          out.add(pw.Padding(
              padding: const pw.EdgeInsets.only(top: 6, bottom: 2),
              child: pw.Text(s, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11))));
        }
        n++;
        // A Paragraph (not a Row) so a very long step can carry on to the next page.
        out.add(pw.Paragraph(text: '$n.  ${st.text.kotlinTrim()}', style: const pw.TextStyle(fontSize: 11, lineSpacing: 2)));
      }
    }
    if (r.notes.kotlinIsNotBlank) {
      out.add(heading('Notes'));
      out.add(pw.Paragraph(text: r.notes.kotlinTrim(), style: const pw.TextStyle(fontSize: 11)));
    }
    final String source = (r.sourceName ?? '').kotlinIsNotBlank ? r.sourceName!.kotlinTrim() : (r.sourceUrl ?? '').kotlinTrim();
    if (source.isNotEmpty) {
      out.add(pw.Padding(
          padding: const pw.EdgeInsets.only(top: 12),
          child: pw.Text('From $source', style: pw.TextStyle(fontSize: 9, color: muted))));
    }
    return out;
  }

  /// The phone's own photo file, shrunk; null when there is none or it can't be read as a picture.
  static Uint8List? _photoBytes(String? photo) {
    if (photo == null || !RecipePhotos.isLocal(photo)) return null;
    final File? f = RecipePhotos.fileOf(photo);
    if (f == null) return null;
    try {
      final int length = f.lengthSync();
      if (length < 1 || length > maxPhotoBytes) return null;
      final img.Image? decoded = img.decodeImage(f.readAsBytesSync());
      if (decoded == null) return null;
      final img.Image small = decoded.width > photoWidth ? img.copyResize(decoded, width: photoWidth) : decoded;
      return img.encodeJpg(small, quality: 80);
    } on Object {
      return null;
    }
  }

  static String _minutes(int m) {
    if (m < 60) return '$m min';
    final int h = m ~/ 60;
    final int rest = m % 60;
    return rest == 0 ? '$h hr' : '$h hr $rest min';
  }

  static const List<String> _months = <String>[
    'January', 'February', 'March', 'April', 'May', 'June', //
    'July', 'August', 'September', 'October', 'November', 'December',
  ];

  static String _monthYear(DateTime t) => '${_months[t.month - 1]} ${t.year}';
}
