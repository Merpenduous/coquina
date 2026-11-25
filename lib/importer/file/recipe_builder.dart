// Port of importer/file/RecipeBuilder.kt: the run's shared context, what one parser found, and the builder that cleans
// every string of one recipe to plain text within the limits.
import 'dart:collection';

import '../../domain/kotlin_compat.dart';
import '../recipekeeper/recipe_keeper_html_parser.dart';
import '../recipekeeper/recipe_keeper_importer.dart';
import '../text_utils.dart';
import '../work.dart';
import 'import_model.dart';
import 'photos.dart';
import 'safe_text.dart';
import 'safe_zip.dart';
import 'safety.dart';

/// Kotlin `Ctx`: everything one import run shares.
final class Ctx {
  Ctx(this.limits, this.budget, this.staging, this._onProgress);

  final ImportLimits limits;
  final Budget budget;
  final Staging staging;
  final void Function(int) _onProgress;

  void progress(int recipes) => _onProgress(recipes);

  /// For one page or document.
  Work work() => Work(check: budget.check);
}

/// Kotlin `Sink`: what one parser found.
final class Sink {
  Sink(this.ctx);

  final Ctx ctx;
  final List<ImportedRecipe> recipes = <ImportedRecipe>[];
  final LinkedHashSet<String> warnings = LinkedHashSet<String>();
  final List<SkippedRecipe> skipped = <SkippedRecipe>[];
  int _chars = 0;
  int _seen = 0;

  static const String unreadable = 'It could not be read.';
  static const int _perLine = 100;

  void warn(String text) {
    if (warnings.length < ctx.limits.maxWarnings) warnings.add(text);
  }

  void skip(String name, String reason) {
    if (skipped.length < ctx.limits.maxWarnings) {
      final String n = Txt.line(name, 120);
      skipped.add(SkippedRecipe(n.isEmpty ? 'A recipe' : n, reason));
    }
  }

  String nextLabel() => 'Recipe ${++_seen}';

  String tooMany() =>
      'This file has more than ${ctx.limits.maxRecipes} recipes.${recipes.isEmpty ? '' : ' Only the first ${recipes.length} are here.'}';

  void add(ImportedRecipe r) {
    ctx.budget.check();
    if (recipes.length >= ctx.limits.maxRecipes) throw StopReading(tooMany());
    // A line costs memory however short it is.
    int lines = 0;
    for (final ImportedLine it in <ImportedLine>[...r.ingredients, ...r.steps]) {
      lines += it.text.length + _perLine + (it.section?.length ?? 0);
    }
    _chars += _perLine +
        r.title.length +
        r.notes.length +
        r.description.length +
        r.tags.fold<int>(0, (int sum, String it) => sum + it.length + _perLine) +
        lines;
    if (_chars > ctx.limits.maxTotalChars) {
      throw StopReading(
          'This file holds more text than we can read at once. Only the first ${recipes.length} recipes are here.');
    }
    recipes.add(r);
    ctx.progress(recipes.length);
  }

  /// One bad recipe never stops the rest: it is skipped and named.
  void guard(String Function() name, void Function() block) {
    try {
      guardKeepingBlobs(name, block);
    } finally {
      ctx.staging.dropBlobs();
    }
  }

  /// For several recipes of one document, which may share long strings.
  void guardKeepingBlobs(String Function() name, void Function() block) {
    try {
      block();
    } on ImportControl {
      rethrow;
    } on ItemRejected catch (e) {
      skip(name(), e.message ?? unreadable);
    } on OutOfMemoryError {
      rethrow;
    } on Object {
      // IOException, RuntimeException, StackOverflowError
      skip(name(), unreadable);
    }
  }
}

/// Kotlin `Headings`: which lines are headings rather than ingredients or steps.
enum Headings {
  none,

  /// "For the glaze:"
  colon,

  /// "For the glaze:" and, when most lines are not capitals, "TOPPING". Never for ingredients: "SALT" is one.
  colonOrCaps,

  /// "[For the glaze]"
  brackets,
}

/// Kotlin `RecipeBuilder.Time`.
enum RecipeBuilderTime {
  prep('Prep time'),
  cook('Cook time'),
  total('Total time');

  const RecipeBuilderTime(this.label);

  final String label;
}

/// Kotlin `RecipeBuilder`: collects one recipe, cleans every string to plain text and keeps it within the limits.
final class RecipeBuilder {
  RecipeBuilder(this._ctx, this._format, this._label) : _lim = _ctx.limits;

  final Ctx _ctx;
  final ImportFormat _format;
  final String _label;
  final ImportLimits _lim;
  String _title = '';
  String? externalId;
  String _description = '';
  bool favorite = false;
  bool needsReview = false;
  RecipeKeeperRecipe? recipeKeeper;
  final List<ImportedLine> _ingredients = <ImportedLine>[];
  final List<ImportedLine> _steps = <ImportedLine>[];
  final LinkedHashMap<String, String> _tags = LinkedHashMap<String, String>();
  final List<String> _notes = <String>[];
  final List<ImportedPhoto> _photos = <ImportedPhoto>[];
  final LinkedHashSet<String> _warnings = LinkedHashSet<String>();
  int? _servings;
  String? _yieldText;
  int? _prep;
  int? _cook;
  int? _total;
  int? _rating;
  String? _sourceName;
  String? _sourceUrl;
  String? _photoLink;
  int _chars = 0;

  /// For parsers that meet headings as they go.
  String? section;

  static const String cutWarning = 'Some of its text is too long and was cut.';
  static const String photoLost = 'A photo could not be read and was left out.';
  static const int _maxMinutes = 100 * 24 * 60;
  static final RegExp _clock = RegExp(r'^([0-9]{1,3}):([0-5][0-9])(?::[0-9][0-9])?$');
  static final RegExp _firstNumber = RegExp(r'[0-9]{1,6}');
  static final RegExp _plainServings = RegExp(
      r'^(?:serves|servings?)?:? ?[0-9]{1,3}(?:\.0{1,20})? ?(?:servings?|people|persons|portions?)?$',
      caseSensitive: false);
  static final RegExp _bareCount = RegExp(r'^~?[0-9]{1,3}(?: ?(?:-|–|to|or) ?[0-9]{1,3}|\+)?$', caseSensitive: false);

  String get title => _title;

  String get description => _description;

  bool get isEmpty => _ingredients.isEmpty && _steps.isEmpty;

  bool get hasBody => !isEmpty || _notes.isNotEmpty;

  void warn(String text) => _warnings.add(text);

  /// Long strings parked on disk are pictures; as text they are nothing.
  String _raw(String? s) => (s == null || _ctx.staging.mentionsToken(s)) ? '' : s;

  /// Room left in this recipe's text budget.
  String _room(String text) {
    final int left = _lim.maxRecipeChars - _chars < 0 ? 0 : _lim.maxRecipeChars - _chars;
    String t = text;
    if (text.length > left) {
      warn(cutWarning);
      t = Txt.cut(text, left);
    }
    _chars += t.length;
    return t;
  }

  List<String> _field(String? s) {
    final String r = _raw(s);
    if (r.length > _lim.maxFieldChars) warn(cutWarning);
    return Txt.lines(r, _lim.maxFieldChars);
  }

  void titleOf(String? s) {
    final String t = Txt.line(_raw(s), _lim.maxTitleChars);
    if (t.isNotEmpty) _title = t;
  }

  void descriptionOf(String? s) {
    final String t = _field(s).join('\n');
    if (t.isNotEmpty && t != _description) {
      _description = _description.isEmpty ? _room(t) : '$_description\n${_room(t)}';
    }
  }

  // ---- lines -----------------------------------------------------------------------------------------------

  void ingredient(String? text, [String? section]) {
    final String t = Txt.line(_raw(text), _lim.maxIngredientChars + 1);
    if (t.isEmpty) return;
    if (_ingredients.length >= _lim.maxIngredients) {
      warn('It has more than ${_lim.maxIngredients} ingredients. The rest were left out.');
      return;
    }
    if (t.length > _lim.maxIngredientChars) warn(cutWarning);
    _ingredients.add(ImportedLine(_room(Txt.cut(t, _lim.maxIngredientChars)), _heading(section)));
  }

  void step(String? text, [String? section]) {
    final String t = TextUtils.stripStepNumber(Txt.line(_raw(text), _lim.maxStepChars + 1));
    if (t.isEmpty) return;
    if (_steps.length >= _lim.maxSteps) {
      warn('It has more than ${_lim.maxSteps} steps. The rest were left out.');
      return;
    }
    if (t.length > _lim.maxStepChars) warn(cutWarning);
    _steps.add(ImportedLine(_room(Txt.cut(t, _lim.maxStepChars)), _heading(section)));
  }

  void ingredientBlock(String? text, Headings headings, [String? section]) =>
      sectioned(_field(text), headings, section, (String t, String? s) => ingredient(t, s));

  /// One string of directions: a step per line, or per "1. 2. 3." when it is a single line.
  void stepBlock(String? text, Headings headings, [String? section]) {
    List<String> lines = _field(text);
    if (lines.length == 1) lines = TextUtils.splitInstructions(lines[0]);
    sectioned(lines, headings, section, (String t, String? s) => step(t, s));
  }

  void sectioned(List<String> lines, Headings headings, String? first, void Function(String, String?) add) {
    String? section = first;
    final List<String> waiting = <String>[]; // headings nothing has followed yet
    int capsCount() {
      int n = 0;
      for (final String l in lines) {
        bool letter = false;
        bool lower = false;
        for (int i = 0; i < l.length; i++) {
          final int c = l.codeUnitAt(i);
          if (KotlinChar.isLetter(c)) letter = true;
          if (KotlinChar.isLowerCase(c)) lower = true;
        }
        if (letter && !lower) n++;
      }
      return n;
    }

    final bool capsMean = headings == Headings.colonOrCaps && capsCount() * 2 < lines.length;
    for (final String l in lines) {
      final String line = l.kotlinTrim();
      final String? h = _headingOf(line, headings, capsMean);
      if (h != null) {
        // "Cake:" and then "Dry ingredients:": both words stay, as one heading.
        final String both = waiting.isEmpty ? h : '$section: $h';
        if (both.length > 110) {
          for (final String it in waiting) {
            add(it, null);
          }
          waiting.clear();
          section = h;
        } else {
          section = both;
        }
        waiting.add(line);
      } else {
        add(line, section);
        waiting.clear();
      }
    }
    // Nothing follows them, so they were not headings: keep the words.
    for (final String it in waiting) {
      add(it, null);
    }
  }

  String? _headingOf(String line, Headings rule, bool capsMean) {
    switch (rule) {
      case Headings.none:
        return null;
      case Headings.brackets:
        if (line.length >= 3 && line.length <= 120 && line.startsWith('[') && line.endsWith(']')) {
          final String inner = line.substring(1, line.length - 1).kotlinTrim();
          return inner.isEmpty ? null : inner;
        }
        return null;
      case Headings.colon:
      case Headings.colonOrCaps:
        if (RecipeKeeperHtmlParser.isHeading(line) && (line.endsWith(':') || capsMean)) {
          final String t = line.trimEndChars(': ');
          return t.isEmpty ? null : t;
        }
        return null;
    }
  }

  String? _heading(String? s) {
    final String t = Txt.line(_raw(s), 120).trimEndChars(':').kotlinTrim();
    return t.isEmpty ? null : t;
  }

  // ---- facts -----------------------------------------------------------------------------------------------

  void servings(String? text) {
    final String t = Txt.line(_raw(text), 80);
    if (t.isEmpty || t == '0') return;
    int? first() {
      final RegExpMatch? m = _firstNumber.firstMatch(t);
      if (m == null) return null;
      final int v = int.parse(m.group(0)!);
      return (v >= 1 && v <= 999) ? v : null;
    }

    if (t.kotlinMatches(_plainServings) && first() != null) {
      _servings ??= first();
      return;
    }
    // Only the number that stands with the serving word: "Makes 2 loaves (serves 8)" is 8.
    _servings ??= t.kotlinMatches(_bareCount) ? first() : TextUtils.servingsIn(t);
    _yieldText ??= t;
  }

  void yields(String? text) {
    final String t = Txt.line(_raw(text), 80);
    if (t.isEmpty || t == '0' || (t == '1' && _servings != null)) return;
    if (_servings == null && t.kotlinMatches(_plainServings)) {
      servings(t);
    } else {
      _yieldText ??= t;
    }
  }

  /// Anything that is not wholly one time ("overnight", "1-2 hours") goes to the notes as written, never half read.
  void time(RecipeBuilderTime which, String? text) {
    final String t = Txt.line(_raw(text), 100);
    if (t.isEmpty) return;
    bool allZero = true;
    for (int i = 0; i < t.length; i++) {
      if (!'0:.PTHMSpthms'.contains(t[i])) {
        allZero = false;
        break;
      }
    }
    if (allZero) return;
    final int? m = _minutesOf(t);
    if (m == null) {
      note('${which.label}: $t');
      return;
    }
    minutes(which, m);
  }

  void minutes(RecipeBuilderTime which, int? m) {
    if (m == null || m < 1 || m > _maxMinutes) return;
    switch (which) {
      case RecipeBuilderTime.prep:
        _prep ??= m;
      case RecipeBuilderTime.cook:
        _cook ??= m;
      case RecipeBuilderTime.total:
        _total ??= m;
    }
  }

  int? _minutesOf(String t) {
    final RegExpMatch? m = t.kotlinMatchEntire(_clock);
    if (m != null) {
      final int v = int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!);
      return (v >= 1 && v <= _maxMinutes) ? v : null;
    }
    final int? e = TextUtils.exactMinutes(t);
    return (e != null && e >= 1 && e <= _maxMinutes) ? e : null;
  }

  /// 0 or less = not rated. A value above [outOf] is kept in the notes, not guessed at.
  void rating(String? text, [int outOf = 5]) {
    final String t = Txt.line(_raw(text), 40);
    final double? v = kotlinToDoubleOrNull(t);
    if (v == null || !v.isFinite) return;
    if (v <= 0) return;
    if (v > outOf) {
      note('Rating: $t');
      warn('Its rating ($t) is on another scale, so it went to the notes.');
      return;
    }
    _rating = kotlinRoundToInt(v / outOf * 5).coerceIn(1, 5);
  }

  void tag(String? text) {
    final String t = Txt.line(_raw(text), 60).trimChars('# ,');
    if (t.isNotEmpty && _tags.length < _lim.maxTags) _tags.putIfAbsent(t.kotlinLowercase(), () => t);
  }

  void tags(Iterable<String> list) => list.forEach(tag);

  void tagList(String? text) => _raw(text).take(4000).split(RegExp('[,;\n]')).forEach(tag);

  void note(String? text) {
    final String t = _field(text).join('\n');
    if (t.isNotEmpty) _notes.add(_room(t));
  }

  void fact(String label, String? value) {
    final String t = _field(value).join(', ');
    if (t.isNotEmpty) _notes.add(_room('$label: $t'));
  }

  /// A name, or a link that also becomes the source link.
  void source(String? text) {
    final String t = Txt.line(_raw(text), 300);
    if (t.isEmpty) return;
    final String? link = Txt.link(t);
    if (link != null) {
      _sourceUrl ??= link;
    } else {
      _sourceName ??= t;
    }
  }

  void sourceUrl(String? text) {
    final String t = _raw(text).kotlinTrim();
    if (t.isEmpty) return;
    final String? link = Txt.link(t);
    if (link != null) {
      _sourceUrl ??= link;
    } else if (_sourceName == null && !t.contains(':')) {
      final String name = Txt.line(t, 300);
      _sourceName = name.isEmpty ? null : name;
    }
  }

  // ---- photos ----------------------------------------------------------------------------------------------

  void _photo(ImportedPhoto? p) {
    if (p == null) {
      warn(_ctx.staging.full ? 'A photo was left out: there is no more room for photos in one import.' : photoLost);
    } else if (_photos.length < _lim.maxPhotosPerRecipe) {
      _photos.add(p);
    } else {
      warn('It has more than ${_lim.maxPhotosPerRecipe} photos. The rest were left out.');
    }
  }

  int get photoCount => _photos.length;

  void photoBase64(String? value) {
    if (value != null && value.kotlinIsNotBlank && _photos.length < _lim.maxPhotosPerRecipe) {
      _photo(_ctx.staging.base64(value));
    }
  }

  /// Already stored by the caller; null = it could not be.
  void photoStored(ImportedPhoto? p) => _photo(p);

  /// [entry] is a path that exists in [zip].
  void photoEntry(SafeZip zip, String? entry) =>
      _photo((entry != null && zip.isPhoto(entry)) ? ImportedPhoto(null, entry) : null);

  /// An image value from a document: data: picture, web link, or (never opened) anything else.
  void image(String? value) {
    final String v = (value ?? '').kotlinTrim();
    if (v.isEmpty) return;
    if (v.startsWithIgnoreCase('data:') || _ctx.staging.isToken(v)) {
      photoBase64(v);
    } else {
      final String? link = Txt.link(v);
      if (link != null) _photoLink ??= link;
    }
  }

  // ----------------------------------------------------------------------------------------------------------

  ImportedRecipe build() {
    if (_title.isEmpty) {
      if (!hasBody) throw const ItemRejected('It has no name.');
      _title = 'Untitled recipe';
      warn('It has no name.');
    }
    if (isEmpty) {
      warn(_notes.isEmpty && _description.isEmpty
          ? 'It has no ingredients or steps.'
          : 'It has no separate ingredients or steps.');
    }
    final String? id = externalId?.kotlinTrim();
    return ImportedRecipe(
      key: _label,
      format: _format,
      externalId: (id != null && id.isNotEmpty && !_ctx.staging.mentionsToken(id)) ? id.take(500) : null,
      title: _title,
      description: _description,
      ingredients: List<ImportedLine>.unmodifiable(_ingredients),
      steps: List<ImportedLine>.unmodifiable(_steps),
      servings: _servings,
      yieldText: _yieldText,
      prepMinutes: _prep,
      cookMinutes: _cook,
      totalMinutes: _total,
      rating: _rating,
      favorite: favorite,
      tags: List<String>.unmodifiable(_tags.values),
      notes: LinkedHashSet<String>.of(_notes).join('\n\n'),
      sourceName: _sourceName,
      sourceUrl: _sourceUrl,
      photos: List<ImportedPhoto>.unmodifiable(_photos),
      photoLink: _photos.isEmpty ? _photoLink : null,
      warnings: List<String>.unmodifiable(_warnings),
      needsReview: needsReview,
      recipeKeeper: recipeKeeper,
    );
  }
}
