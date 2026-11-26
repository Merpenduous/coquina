// Port of importer/file/ImportedRecipeMapper.kt: the import markers kept in Recipe.sourceUrl, ImportedRecipe -> Recipe,
// and finding copies. The marker strings are a stored, synced contract: keep them byte for byte.
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart' as crypto;
import 'package:meta/meta.dart';

import '../../domain/contracts.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/misc.dart';
import '../../domain/model/course.dart';
import '../../domain/model/models.dart';
import '../../domain/parse/parsing.dart';
import '../recipekeeper/recipe_keeper_mapper.dart';
import '../text_utils.dart';
import 'coquina_box.dart';
import 'import_model.dart';

/// Kotlin `ImportMarkers`: another app's recipe id, kept in `Recipe.sourceUrl` the way Recipe Keeper's is:
/// `https://page#coquina-import=paprika.ID` when there is a link, else `coquina-import:paprika.ID`.
/// [RecipeKeeperMapper.linkOf] hides both from the screens. Recipe Keeper keeps its own marker. Changing this later
/// means migrating stored recipes, so leave it.
abstract final class ImportMarkers {
  static const String _scheme = 'coquina-import:';
  static const String _fragment = 'coquina-import=';
  static final RegExp _plainId = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  static String _token(ImportFormat format, String id) {
    final String safe =
        id.kotlinMatches(_plainId) ? id : crypto.sha1.convert(utf8.encode(id)).toString(); // lower-case hex, as %02x
    return '${format.wire.kotlinLowercase().replaceAll('_', '-')}.$safe';
  }

  static String? sourceUrl(ImportedRecipe r) {
    final String? id = r.externalId;
    if (id == null) return r.sourceUrl;
    final String t = _token(r.format, id);
    final String? link = r.sourceUrl;
    if (link == null) return _scheme + t;
    return '${link.substringBefore('#')}#$_fragment$t';
  }

  /// "paprika.ID" from a stored recipe, or null.
  static String? tokenOf(String? sourceUrl) {
    final String u = (sourceUrl ?? '').kotlinTrim();
    if (u.startsWith(_scheme)) {
      final String rest = u.substring(_scheme.length);
      return rest.isEmpty ? null : rest;
    }
    final int hash = u.indexOf('#');
    final String frag = hash < 0 ? '' : u.substring(hash + 1);
    for (final String part in frag.split('&')) {
      if (part.startsWith(_fragment)) {
        final String token = part.substring(_fragment.length);
        return token.isEmpty ? null : token;
      }
    }
    return null;
  }

  /// The real link behind a marker, unchanged when there is none; null when it was only a marker.
  static String? withoutMarker(String? sourceUrl) {
    final String? u = sourceUrl;
    if (u == null) return null;
    if (u.kotlinTrim().startsWith(_scheme)) return null;
    if (tokenOf(u) == null) return u;
    final int hash = u.indexOf('#');
    final String before = hash < 0 ? u : u.substring(0, hash);
    final String after = hash < 0 ? u : u.substring(hash + 1);
    final List<String> kept =
        after.split('&').where((String it) => !it.startsWith(_fragment)).where((String it) => it.isNotEmpty).toList();
    return before + (kept.isEmpty ? '' : '#${kept.join('&')}');
  }
}

/// Kotlin `ImportedRecipeMapper`: [ImportedRecipe] -> domain [Recipe]. The caller copies the photo's bytes first and
/// passes the stored path.
abstract final class ImportedRecipeMapper {
  static Recipe toRecipe(ImportedRecipe r, {String id = '', String? photo, String boxId = myBox}) {
    final rk = r.recipeKeeper;
    if (rk != null) return RecipeKeeperMapper.toRecipe(rk, id: id, photo: photo, boxId: boxId);
    final CoquinaRecipe? cq = r.coquina;
    if (cq != null) return _coquina(cq.recipe, id: id, photo: photo, boxId: boxId);
    final List<Ingredient> ingredients = r.ingredients.map(_parse).toList();
    final List<Step> steps = r.steps.map((ImportedLine it) => Step(it.text, section: it.section)).toList();
    final String? link = r.photoLink;
    return Recipe(
      id,
      r.title,
      description: r.description,
      photo: photo,
      prepMinutes: r.prepMinutes,
      cookMinutes: r.cookMinutes,
      totalMinutes: r.totalMinutes,
      servings: r.servings,
      yieldText: r.yieldText,
      sourceUrl: ImportMarkers.sourceUrl(r),
      sourceName: r.sourceName ?? (r.sourceUrl == null ? null : TextUtils.hostName(r.sourceUrl!)),
      ingredients: ingredients,
      steps: StepLinker.link(ingredients, steps),
      tags: r.tags.where((String it) => RecipeKeeperMapper.courseOf(it) == null).toList(),
      courses: Course.normalize(<Course>[
        for (final String it in r.tags)
          if (RecipeKeeperMapper.courseOf(it) case final Course c) c,
      ]),
      favorite: r.favorite,
      rating: r.rating,
      // A web picture is kept as words, not as Recipe.photo: showing it would fetch from a host the file chose.
      notes: <String>[
        if (r.notes.isNotEmpty) r.notes,
        if (link != null && photo == null) 'Photo: $link',
      ].join('\n\n'),
      boxId: boxId,
    );
  }

  /// Todd's change (1.0.15): a Coquina export comes back whole. Without [id] it keeps its own (so a second import of
  /// the same file finds it); [photo] is the copied picture; else a web link or bundled sample stays (an entry name
  /// is no photo). The backed-up copy (photoRef) stays only when no picture came with it.
  static Recipe _coquina(Recipe r, {required String id, required String? photo, required String boxId}) => r.copyWith(
        id: id.isEmpty ? r.id : id,
        photo: photo ?? (CoquinaBox.isEntry(r.photo) ? null : r.photo),
        photoRef: photo != null ? null : r.photoRef,
        boxId: boxId,
      );

  static Ingredient _parse(ImportedLine line) {
    try {
      return IngredientParser.parse(line.text, line.section);
    } on StackOverflowError {
      return Ingredient(line.text, name: line.text, section: line.section);
    }
  }
}

/// Kotlin `ImportDuplicate.Reason`.
enum ImportDuplicateReason {
  sameImport('SAME_IMPORT'),
  sameLink('SAME_LINK'),
  sameTitle('SAME_TITLE'),
  similar('SIMILAR');

  const ImportDuplicateReason(this.wire);

  final String wire;

  @override
  String toString() => wire;
}

/// Kotlin `ImportDuplicate`: why a recipe starts unticked.
sealed class ImportDuplicate {
  const ImportDuplicate();

  ImportDuplicateReason get reason;
}

/// Kotlin `ImportDuplicate.InBox`: already in the box.
@immutable
final class ImportDuplicateInBox extends ImportDuplicate {
  const ImportDuplicateInBox(this.recipe, this.reason);

  final Recipe recipe;
  @override
  final ImportDuplicateReason reason;

  @override
  bool operator ==(Object other) => other is ImportDuplicateInBox && other.recipe == recipe && other.reason == reason;

  @override
  int get hashCode => Object.hash(recipe, reason);

  @override
  String toString() => 'InBox(recipe=$recipe, reason=$reason)';
}

/// Kotlin `ImportDuplicate.InFile`: twice in the file; [first] is the one to keep.
@immutable
final class ImportDuplicateInFile extends ImportDuplicate {
  const ImportDuplicateInFile(this.first, this.reason);

  final ImportedRecipe first;
  @override
  final ImportDuplicateReason reason;

  @override
  bool operator ==(Object other) => other is ImportDuplicateInFile && other.first == first && other.reason == reason;

  @override
  int get hashCode => Object.hash(first, reason);

  @override
  String toString() => 'InFile(first=$first, reason=$reason)';
}

final class _Item {
  _Item(this.recipe, this.from, this.print, this.title, this.id);

  final Recipe recipe;
  final ImportedRecipe? from;
  final DuplicateCheckerPrint print;
  final _Title title;
  final String? id;
}

/// Letters of every alphabet: the print keeps Latin ones only, so "Суп 1" and "Плов 1" would be the same there.
final class _Title {
  _Title(String raw) {
    final String k = raw.kotlinLowercase().replaceAll(_notWord, ' ').kotlinTrim();
    key = k == _untitled ? '' : k;
    words = key.isEmpty ? <String>{} : key.split(' ').toSet();
    bool anyLetter = false;
    for (int i = 0; i < key.length; i++) {
      if (KotlinChar.isLetter(key.codeUnitAt(i))) {
        anyLetter = true;
        break;
      }
    }
    _plain = !anyLetter || _latin.hasMatch(key);
  }

  static final RegExp _notWord = RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true);
  static final RegExp _latin = RegExp('[a-zà-ÿ]');
  static const String _untitled = 'untitled recipe';
  static const double _like = 0.5;

  late final String key;
  late final Set<String> words;

  /// The print's words say something about both titles.
  late final bool _plain;

  bool comparable(_Title o) => _plain && o._plain;

  bool like(_Title o) {
    if (key.isEmpty || o.key.isEmpty || key == o.key) return true;
    final int shared = words.where(o.words.contains).length;
    return shared >= _like * (words.length + o.words.length - shared);
  }
}

final class _Index {
  final Map<String, _Item> _byId = <String, _Item>{};
  final Map<String, List<_Item>> _byUrl = <String, List<_Item>>{};
  final Map<String, _Item> _byTitle = <String, _Item>{};
  final Map<String, List<_Item>> _byToken = <String, List<_Item>>{};

  /// Todd's change (1.0.15): Coquina's own export keeps each recipe's id, and the same id is the same recipe.
  final Map<String, _Item> _byRecipeId = <String, _Item>{};

  void add(Recipe r, ImportedRecipe? from) {
    final _Item item = _Item(r, from, DuplicateChecker.print(r), _Title(r.title), ImportDuplicates._importId(r));
    if (r.id.isNotEmpty) _byRecipeId.putIfAbsent(r.id, () => item);
    final String? id = item.id;
    if (id != null) _byId.putIfAbsent(id, () => item);
    final String? url = item.print.url;
    if (url != null) _byUrl.putIfAbsent(url, () => <_Item>[]).add(item);
    if (item.title.key.isNotEmpty) _byTitle.putIfAbsent(item.title.key, () => item);
    if (item.print.keys.isNotEmpty) {
      for (final String t in item.print.titleTokens) {
        _byToken.putIfAbsent(t, () => <_Item>[]).add(item);
      }
    }
  }

  (_Item, ImportDuplicateReason)? match(Recipe r) {
    final _Item? sameRecipe = r.id.isEmpty ? null : _byRecipeId[r.id];
    if (sameRecipe != null) return (sameRecipe, ImportDuplicateReason.sameImport);
    final String? id = ImportDuplicates._importId(r);
    final _Item? same = id == null ? null : _byId[id];
    if (same != null) return (same, ImportDuplicateReason.sameImport);
    final DuplicateCheckerPrint p = DuplicateChecker.print(r);
    final _Title title = _Title(r.title);
    final String? u = p.url;
    if (u != null) {
      // One page may hold several recipes ("Pie crust", "Apple filling"): the link alone is not enough.
      for (final _Item it in (_byUrl[u] ?? const <_Item>[]).take(200)) {
        if ((p.query == it.print.query || title.key == it.title.key) &&
            !(ImportDuplicates._sameAppOtherId(id, it.id) && title.key != it.title.key) &&
            (title.like(it.title) || DuplicateChecker.overlap(p.keys, it.print.keys) >= ImportDuplicates._similar)) {
          return (it, ImportDuplicateReason.sameLink);
        }
      }
    }
    if (title.key.isNotEmpty) {
      final _Item? t = _byTitle[title.key];
      if (t != null) return (t, ImportDuplicateReason.sameTitle);
    }
    if (p.titleTokens.isEmpty || p.titleTokens.length > 40 || p.keys.isEmpty) return null;
    // Titles that share 60% of their words must share one of the few rarest: look only there.
    final int need = p.titleTokens.length - (ImportDuplicates._similar * p.titleTokens.length).ceil() + 1;
    final List<String> rarest =
        sortedBy<String>(p.titleTokens, (String it) => _byToken[it]?.length ?? 0).take(math.max(0, need)).toList();
    for (final String token in rarest) {
      for (final _Item it in (_byToken[token] ?? const <_Item>[]).take(500)) {
        if (title.comparable(it.title) &&
            !ImportDuplicates._sameAppOtherId(id, it.id) &&
            DuplicateChecker.compare(p, it.print) == DuplicateMatchReason.similarTitleAndIngredients) {
          return (it, ImportDuplicateReason.similar);
        }
      }
    }
    return null;
  }
}

/// Kotlin `ImportDuplicates`: finds copies, against the box first and then earlier in the same file. Indexed:
/// thousands against thousands is fine.
abstract final class ImportDuplicates {
  static const double _similar = 0.6;

  /// By [ImportedRecipe.key]; recipes that are not there are new. [checkCancelled] may throw to stop.
  static Map<String, ImportDuplicate> find(List<ImportedRecipe> recipes, List<Recipe> box, [void Function()? checkCancelled]) {
    final _Index index = _Index();
    for (final Recipe it in box) {
      checkCancelled?.call();
      index.add(it, null);
    }
    final _Index inFile = _Index();
    final LinkedHashMap<String, ImportDuplicate> out = LinkedHashMap<String, ImportDuplicate>();
    for (final ImportedRecipe r in recipes) {
      checkCancelled?.call();
      final Recipe mapped = ImportedRecipeMapper.toRecipe(r);
      final (_Item, ImportDuplicateReason)? hit = index.match(mapped);
      if (hit != null) {
        out[r.key] = ImportDuplicateInBox(hit.$1.recipe, hit.$2);
        continue;
      }
      final (_Item, ImportDuplicateReason)? twin = inFile.match(mapped);
      if (twin != null) {
        out[r.key] = ImportDuplicateInFile(twin.$1.from!, twin.$2);
      } else {
        inFile.add(mapped, r);
      }
    }
    return out;
  }

  /// "paprika" of "paprika.ID".
  static bool _sameAppOtherId(String? a, String? b) =>
      a != null && b != null && a != b && a.substringBefore('.') == b.substringBefore('.');

  static String? _importId(Recipe r) {
    final String? rk = RecipeKeeperMapper.recipeIdOf(r);
    return rk != null ? 'recipe-keeper.$rk' : ImportMarkers.tokenOf(r.sourceUrl);
  }
}
