// Port of importer/recipekeeper/RecipeKeeperHtmlParser.kt: Recipe Keeper's recipes.html, one
// `<div class="recipe-details">` per recipe, fields as microdata (`itemprop=recipeId`, `recipeIsFavourite`,
// `recipeRating`, `name`, `recipeCourse`, `recipeCategory`, `recipeSource`, `recipeYield`, `prepTime`, `cookTime`,
// `recipeIngredients`, `recipeDirections`, `recipeNotes`, `recipeNut*`, `photo*`). Values come from `content` on
// `<meta>` and from text elsewhere.
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:html/dom.dart' as dom;
import 'package:meta/meta.dart';

import '../../domain/contracts.dart';
import '../../domain/kotlin_compat.dart';
import '../jsoup/jsoup.dart';
import '../text_utils.dart';
import 'recipe_keeper_importer.dart';

/// Kotlin `RecipeKeeperHtmlParser.Parsed`.
@immutable
final class RecipeKeeperHtmlParserParsed {
  const RecipeKeeperHtmlParserParsed(this.recipes, this.warnings);

  final List<RecipeKeeperRecipe> recipes;
  final List<String> warnings;
}

/// Kotlin `RecipeKeeperHtmlParser.Sectioned`.
@immutable
final class RecipeKeeperHtmlParserSectioned {
  const RecipeKeeperHtmlParserSectioned(this.lines, this.sections);

  final List<String> lines;
  final List<String?> sections;
}

/// Kotlin `RecipeKeeperHtmlParser.BlockReader`: reads blocks one at a time, so a big export can be streamed. Never
/// throws; what it skips is in the warnings.
final class RecipeKeeperHtmlParserBlockReader {
  RecipeKeeperHtmlParserBlockReader(this._resolvePhoto, this._warnings);

  final String? Function(String) _resolvePhoto;
  final List<String> _warnings;
  final Set<String> _seenIds = <String>{};
  int _index = 0;

  RecipeKeeperRecipe? read(dom.Element block) {
    final String label = 'Recipe ${++_index}';
    try {
      final RecipeKeeperRecipe? recipe = RecipeKeeperHtmlParser._parseOne(block, _resolvePhoto, _warnings, label);
      if (recipe == null) return null;
      if (!_seenIds.add(recipe.recipeId)) {
        _warnings.add('$label ("${recipe.title}") repeats id ${recipe.recipeId}; skipped the second copy.');
        return null;
      }
      return recipe;
    } on OutOfMemoryError {
      rethrow;
    } on Object catch (e) {
      _warnings.add('$label could not be read and was skipped: ${_messageOf(e)}');
      return null;
    }
  }

  static String _messageOf(Object e) => switch (e) {
        final ArgumentError a => '${a.message}',
        final StateError s => s.message,
        final FormatException f => f.message,
        _ => e.runtimeType.toString(),
      };
}

/// Kotlin `RecipeKeeperHtmlParser`.
abstract final class RecipeKeeperHtmlParser {
  /// [resolvePhoto] turns an img src into a path that exists in the zip, or null.
  static RecipeKeeperHtmlParserParsed parse(Uint8List html, String? Function(String) resolvePhoto) {
    final List<String> warnings = <String>[];
    final dom.Document doc;
    try {
      // jsoup reads the BOM / <meta charset>, and falls back to UTF-8.
      doc = Jsoup.parseBytes(html);
    } on OutOfMemoryError {
      rethrow;
    } on Object catch (e) {
      return RecipeKeeperHtmlParserParsed(const <RecipeKeeperRecipe>[], <String>['recipes.html could not be read: $e']);
    }
    final List<dom.Element> blocks = doc.jSelect(block);
    if (blocks.isEmpty) {
      return const RecipeKeeperHtmlParserParsed(
          <RecipeKeeperRecipe>[], <String>['No recipes found in recipes.html (no recipe-details blocks).']);
    }
    final List<RecipeKeeperRecipe> out = <RecipeKeeperRecipe>[];
    final RecipeKeeperHtmlParserBlockReader reader = RecipeKeeperHtmlParserBlockReader(resolvePhoto, warnings);
    for (final dom.Element b in blocks) {
      final RecipeKeeperRecipe? r = reader.read(b);
      if (r != null) out.add(r);
    }
    return RecipeKeeperHtmlParserParsed(out, warnings);
  }

  static const String block = 'div.recipe-details';

  static RecipeKeeperRecipe? _parseOne(
    dom.Element block,
    String? Function(String) resolvePhoto,
    List<String> warnings,
    String label,
  ) {
    final String title = TextUtils.clean(_valueOfFirst(block, 'name'));
    if (title.isEmpty) {
      warnings.add('$label has no name and was skipped.');
      return null;
    }
    String recipeId = TextUtils.clean(_valueOfFirst(block, 'recipeId'));
    if (recipeId.isEmpty) {
      // No id in the export: a stable stand-in from the title, so a re-import still matches.
      final String synthetic = 'title-${_sha1(title.kotlinLowercase()).take(12)}';
      warnings.add('"$title" has no recipeId; used $synthetic instead.');
      recipeId = synthetic;
    }

    final bool favourite = _valueOfFirst(block, 'recipeIsFavourite')?.kotlinTrim().equalsIgnoreCase('true') == true;
    final String? ratingText = _valueOfFirst(block, 'recipeRating')?.kotlinTrim();
    final double? ratingValue = ratingText == null ? null : kotlinToDoubleOrNull(ratingText);
    final int rating = ratingValue == null ? 0 : kotlinDoubleToInt(ratingValue).coerceIn(0, 5);
    final String? course = _nullIfEmpty(_cleanOrNull(_valueOfFirst(block, 'recipeCourse')));
    final List<String> categories = <String>{
      for (final dom.Element it in _all(block, 'recipeCategory'))
        if (TextUtils.clean(_valueOf(it)) case final String c when c.isNotEmpty) c,
    }.toList();
    final String? source = _nullIfEmpty(_cleanOrNull(_valueOfFirst(block, 'recipeSource')));
    final (int?, String?) yieldPair = yieldOf(_valueOfFirst(block, 'recipeYield'));
    final int? prep = TextUtils.minutes(_valueOfFirst(block, 'prepTime'));
    final int? cook = TextUtils.minutes(_valueOfFirst(block, 'cookTime'));
    final int? total = TextUtils.minutes(_valueOfFirst(block, 'totalTime'));

    final RecipeKeeperHtmlParserSectioned ingredients = _sectioned(_linesIn(_first(block, 'recipeIngredients')), false);
    final RecipeKeeperHtmlParserSectioned steps = _sectioned(_linesIn(_first(block, 'recipeDirections')), true);

    final dom.Element? notesEl = block.jSelectFirst('[itemprop=recipeNotes]') ?? block.jSelectFirst('.recipe-notes');
    final String notes = _linesIn(notesEl).join('\n');

    final Map<String, String> nutrition = <String, String>{};
    for (final dom.Element el in block.jSelect('[itemprop^=recipeNut]')) {
      final String key = el.jAttr('itemprop').removePrefix('recipeNut').kotlinTrim();
      final String value = TextUtils.clean(_valueOf(el));
      if (key.isNotEmpty && value.isNotEmpty) nutrition.putIfAbsent(key, () => value);
    }

    final List<String> photos = <String>[];
    for (final String src in _photoSources(block)) {
      final String? resolved = resolvePhoto(src);
      if (resolved == null) {
        warnings.add('"$title": photo $src is not in the zip.');
      } else if (!photos.contains(resolved)) {
        photos.add(resolved);
      }
    }

    if (ingredients.lines.isEmpty && steps.lines.isEmpty) {
      warnings.add('"$title" has no ingredients or directions.');
    }

    final RecipeDraft draft = RecipeDraft(
      title: title,
      servings: yieldPair.$1,
      yieldText: yieldPair.$2,
      prepMinutes: prep,
      cookMinutes: cook,
      totalMinutes: total,
      ingredients: ingredients.lines,
      steps: steps.lines,
      sourceName: source,
      tags: <String>[?course, ...categories],
    );
    return RecipeKeeperRecipe(
      recipeId,
      draft,
      ingredientSections: ingredients.sections,
      stepSections: steps.sections,
      favourite: favourite,
      rating: rating,
      course: course,
      categories: categories,
      source: source,
      notes: notes,
      nutrition: nutrition,
      photoEntries: photos,
    );
  }

  static String? _nullIfEmpty(String? s) => s == null || s.isEmpty ? null : s;
  static String? _cleanOrNull(String? s) => s == null ? null : TextUtils.clean(s);

  // --- fields ---------------------------------------------------------------------------------------

  static dom.Element? _first(dom.Element block, String prop) => block.jSelectFirst('[itemprop=$prop]');
  static List<dom.Element> _all(dom.Element block, String prop) => block.jSelect('[itemprop=$prop]');

  static String? _valueOfFirst(dom.Element block, String prop) {
    final dom.Element? el = _first(block, prop);
    return el == null ? null : _valueOf(el);
  }

  /// `content` for meta (and anything carrying it), otherwise the element's text. Entities are already decoded.
  static String _valueOf(dom.Element el) => el.jHasAttr('content') ? el.jAttr('content') : el.jText;

  /// One line per `<p>` (and per `<br>` inside one); blank lines dropped. Falls back to the block's own lines.
  static List<String> _linesIn(dom.Element? el) {
    if (el == null) return const <String>[];
    // Outermost only: the lines of one inside another are already among its own.
    final List<dom.Element> paragraphs = <dom.Element>[
      for (final dom.Element p in el.jSelect('p'))
        if (!_ancestorsBelow(p, el).any((dom.Element it) => it.jNormalName == 'p')) p,
    ];
    // Plain text with line breaks of its own and no markup at all.
    if (el.jChildrenSize == 0) {
      return <String>[
        for (final String line in el.jWholeText.kotlinLines())
          if (TextUtils.clean(line) case final String c when c.isNotEmpty) c,
      ];
    }
    final List<String> raw = paragraphs.isEmpty
        ? TextUtils.linesOf(el.jHtml)
        : <String>[for (final dom.Element p in paragraphs) ...TextUtils.linesOf(p.jHtml)];
    return <String>[
      for (final String line in raw)
        if (TextUtils.clean(line) case final String c when c.isNotEmpty) c,
    ];
  }

  /// Kotlin `p.parents().takeWhile { it !== el }`.
  static Iterable<dom.Element> _ancestorsBelow(dom.Element p, dom.Element el) sync* {
    for (final dom.Element a in p.jParents) {
      if (identical(a, el)) return;
      yield a;
    }
  }

  /// Heading lines ("For the glaze:", "TOPPING") are not lines themselves; they label the lines after them.
  static RecipeKeeperHtmlParserSectioned _sectioned(List<String> lines, bool stripNumbers) {
    final List<String> out = <String>[];
    final List<String?> sections = <String?>[];
    String? current;
    for (final String line in lines) {
      if (isHeading(line)) {
        final String h = line.trimEndChars(': ').kotlinTrim();
        current = h.isEmpty ? null : h;
        continue;
      }
      final String text = stripNumbers ? _stripStepNumber(line) : line;
      if (text.isEmpty) continue;
      out.add(text);
      sections.add(current);
    }
    return RecipeKeeperHtmlParserSectioned(out, sections);
  }

  static final RegExp _numberPrefix = RegExp(
      '^(?:${JavaRegex.ignoreCase('step')}${JavaRegex.whitespace}*)?\\d{1,2}${JavaRegex.whitespace}*[.)](?!\\d)${JavaRegex.whitespace}*');

  /// "1. Heat" / "2) Stir" / "Step 3. Bake" -> the text. "1.5 hours" and "350°F" are left alone.
  static String _stripStepNumber(String line) {
    final String stripped = line.replaceAll(_numberPrefix, '').kotlinTrim();
    return stripped.isEmpty ? line : stripped;
  }

  /// Kotlin `internal`: the file importer's RecipeBuilder uses it too.
  static bool isHeading(String line) {
    final String t = line.kotlinTrim();
    if (t.isEmpty || t.length > 60) return false;
    if (t.endsWith(':')) return t.dropLast(1).kotlinIsNotBlank;
    final List<int> letters = t.codeUnits.where(KotlinChar.isLetter).toList();
    return t.length <= 40 &&
        letters.length >= 3 &&
        !t.codeUnits.any(KotlinChar.isDigit) &&
        letters.every(KotlinChar.isUpperCase);
  }

  static final RegExp _plainServings = RegExp(
      '^(?:${JavaRegex.ignoreCase('serves|servings?|serving')})?${JavaRegex.whitespace}*:?${JavaRegex.whitespace}*'
      '(\\d+)${JavaRegex.whitespace}*(?:${JavaRegex.ignoreCase('servings?|people|persons|portions?')})?\$');
  static final RegExp _servingWords = RegExp(
      '${JavaRegex.wordBoundary}(${_ci('serves|serving|servings|people|persons|portions?')})${JavaRegex.wordBoundary}',
      unicode: true);
  static final RegExp _firstNumber = RegExp(r'\d+');

  /// An inline `(?i)` (no UNICODE_CASE) folds ASCII letters only.
  static String _ci(String text) => text.replaceAllMapped(RegExp('[a-z]'), (Match m) {
        final String c = m.group(0)!;
        return '[$c${c.toUpperCase()}]';
      });

  static int? _inRange(String? digits) {
    if (digits == null) return null;
    final int? n = kotlinToIntOrNull(digits);
    return n != null && n >= 1 && n <= 999 ? n : null;
  }

  /// "4" / "Serves 4" -> servings only; "Serves 6-8" -> 6 plus the text; "Makes 24" -> text only.
  @visibleForTesting
  static (int?, String?) yieldOf(String? raw) {
    final String s = TextUtils.clean(raw);
    if (s.isEmpty) return (null, null);
    final RegExpMatch? plain = s.kotlinMatchEntire(_plainServings);
    if (plain != null) return (_inRange(plain.group(1)), null);
    if (_servingWords.hasMatch(s)) return (_inRange(_firstNumber.firstMatch(s)?.group(0)), s);
    return (null, s.take(80));
  }

  /// Main photo first, then photo0, photo1, ... in number order.
  static List<String> _photoSources(dom.Element block) {
    final List<String> main = <String>[for (final dom.Element it in block.jSelect('img.recipe-photo')) it.jAttr('src')];
    final List<dom.Element> extrasEls = sortedBy<dom.Element>(
        block.jSelect('img[itemprop^=photo]'),
        (dom.Element it) => kotlinToIntOrNull(it.jAttr('itemprop').removePrefix('photo')) ?? intMaxValue);
    final List<String> all = <String>[
      ...main,
      for (final dom.Element it in extrasEls) it.jAttr('src'),
    ];
    final List<String> out = <String>[];
    for (final String s in all) {
      final String t = s.kotlinTrim();
      if (t.isNotEmpty && !out.contains(t)) out.add(t);
    }
    return out;
  }

  static String _sha1(String text) => crypto.sha1.convert(utf8.encode(text)).toString();
}
