// Port of domain/model/Models.kt.
//
// Constructors: the Kotlin parameters WITHOUT a default are positional (in Kotlin order); every parameter with a
// default is named and has the same default. So Kotlin `PlanEntry("p", 1, PlanKind.RECIPE, "Soup", recipeId = "r1")`
// is Dart `PlanEntry('p', 1, PlanKind.recipe, 'Soup', recipeId: 'r1')`. `copyWith(x: null)` sets a nullable field to
// null (Kotlin `copy`); leaving x out keeps it.
//
// JSON: `toJson()` is Room's form (encodeDefaults = false: a key whose value equals its Kotlin default is left out);
// `toJson(encodeDefaults: true)` is sync's full field map (every key, explicit nulls). `fromJson` decodes like kotlinx
// with ignoreUnknownKeys: missing keys take their Kotlin default, unknown keys are ignored, and a wrong type, an
// unknown enum name or a null in a non-null field throws [SerializationException] (an old Kotlin phone drops such a
// document). Write the text with `kotlinJsonEncode` when it must match Kotlin's bytes (doubles print as 1.0E7 there).
import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../kotlin_compat.dart';
import 'course.dart';
import 'meal_slot.dart';

/// Kotlin `MY_BOX`: the personal box every user has. Groups get their own box ids.
const String myBox = 'my-box';

Map<String, Object?> _obj(Object? value, String path) => KotlinJson.decodeObject(value, path);

E? _byWire<E extends Enum>(List<E> values, String wire, String Function(E) wireOf) {
  for (final E e in values) {
    if (wireOf(e) == wire) return e;
  }
  return null;
}

/// A quantity, possibly a range ("2–3"). Stored as decimals; display goes through the units formatter so it reads as
/// ½, ⅓, ¼, ¾.
@immutable
final class Amount {
  const Amount(this.min, [this.max]);

  factory Amount.fromJson(Map<String, Object?> json) => Amount(
        KotlinJson.required(json, 'min', KotlinJson.decodeDouble),
        KotlinJson.nullable(json, 'max', KotlinJson.decodeDouble),
      );

  static Amount decode(Object? value, String path) => Amount.fromJson(_obj(value, path));

  final double min;
  final double? max;

  bool get isRange => max != null && max != min;

  Amount times(double factor) => Amount(min * factor, max == null ? null : max! * factor);

  Map<String, Object?> toJson({bool encodeDefaults = false}) => <String, Object?>{
        'min': min,
        if (encodeDefaults || max != null) 'max': max,
      };

  Amount copyWith({double? min, Object? max = unset}) => Amount(min ?? this.min, copyArg<double?>(max, this.max));

  @override
  bool operator ==(Object other) =>
      other is Amount && kotlinDoubleEquals(other.min, min) && kotlinDoubleEquals(other.max, max);

  @override
  int get hashCode => Object.hash(min, max);

  @override
  String toString() => 'Amount(min=${kotlinToString(min)}, max=${kotlinToString(max)})';
}

/// Units we can convert. Anything else (clove, can, bunch, pinch...) stays as free text in [Ingredient.unitText].
enum MeasureUnit {
  tsp('TSP', UnitKind.volume, true),
  tbsp('TBSP', UnitKind.volume, true),
  cup('CUP', UnitKind.volume, true),
  flOz('FL_OZ', UnitKind.volume, true),
  pint('PINT', UnitKind.volume, true),
  quart('QUART', UnitKind.volume, true),
  gallon('GALLON', UnitKind.volume, true),
  ml('ML', UnitKind.volume, false),
  l('L', UnitKind.volume, false),
  oz('OZ', UnitKind.weight, true),
  lb('LB', UnitKind.weight, true),
  g('G', UnitKind.weight, false),
  kg('KG', UnitKind.weight, false),
  inch('INCH', UnitKind.length, true),
  cm('CM', UnitKind.length, false);

  const MeasureUnit(this.wire, this.kind, this.us);

  /// The Kotlin enum name, as stored and synced.
  final String wire;
  final UnitKind kind;
  final bool us;

  static MeasureUnit? fromWire(String wire) => _byWire(values, wire, (MeasureUnit e) => e.wire);

  static MeasureUnit decode(Object? value, String path) => KotlinJson.decodeEnum(value, path, fromWire);

  @override
  String toString() => wire;
}

enum UnitKind {
  volume('VOLUME'),
  weight('WEIGHT'),
  length('LENGTH');

  const UnitKind(this.wire);

  final String wire;

  static UnitKind? fromWire(String wire) => _byWire(values, wire, (UnitKind e) => e.wire);

  static UnitKind decode(Object? value, String path) => KotlinJson.decodeEnum(value, path, fromWire);

  @override
  String toString() => wire;
}

/// How amounts are shown. The stored recipe is never rewritten.
enum UnitSystem {
  us('US'),
  metric('METRIC');

  const UnitSystem(this.wire);

  final String wire;

  static UnitSystem? fromWire(String wire) => _byWire(values, wire, (UnitSystem e) => e.wire);

  static UnitSystem decode(Object? value, String path) => KotlinJson.decodeEnum(value, path, fromWire);

  @override
  String toString() => wire;
}

@immutable
final class Ingredient {
  /// [name] defaults to [raw], as in Kotlin.
  const Ingredient(
    this.raw, {
    this.amount,
    this.unit,
    this.unitText,
    String? name,
    this.note,
    this.section,
  }) : name = name ?? raw;

  factory Ingredient.fromJson(Map<String, Object?> json) {
    final String raw = KotlinJson.required(json, 'raw', KotlinJson.decodeString);
    return Ingredient(
      raw,
      amount: KotlinJson.nullable(json, 'amount', Amount.decode),
      unit: KotlinJson.nullable(json, 'unit', MeasureUnit.decode),
      unitText: KotlinJson.nullable(json, 'unitText', KotlinJson.decodeString),
      name: KotlinJson.optional(json, 'name', KotlinJson.decodeString, () => raw),
      note: KotlinJson.nullable(json, 'note', KotlinJson.decodeString),
      section: KotlinJson.nullable(json, 'section', KotlinJson.decodeString),
    );
  }

  static Ingredient decode(Object? value, String path) => Ingredient.fromJson(_obj(value, path));

  /// Exactly what the source said, e.g. "1 1/2 cups all-purpose flour, sifted".
  final String raw;
  final Amount? amount;
  final MeasureUnit? unit;

  /// Unit we can't convert, e.g. "cloves", "can", "pinch". Null when [unit] is set or there is none.
  final String? unitText;

  /// "all-purpose flour"
  final String name;

  /// "sifted", "softened", "to taste"
  final String? note;

  /// "For the glaze"
  final String? section;

  Map<String, Object?> toJson({bool encodeDefaults = false}) => <String, Object?>{
        'raw': raw,
        if (encodeDefaults || amount != null) 'amount': amount?.toJson(encodeDefaults: encodeDefaults),
        if (encodeDefaults || unit != null) 'unit': unit?.wire,
        if (encodeDefaults || unitText != null) 'unitText': unitText,
        if (encodeDefaults || name != raw) 'name': name,
        if (encodeDefaults || note != null) 'note': note,
        if (encodeDefaults || section != null) 'section': section,
      };

  Ingredient copyWith({
    String? raw,
    Object? amount = unset,
    Object? unit = unset,
    Object? unitText = unset,
    String? name,
    Object? note = unset,
    Object? section = unset,
  }) =>
      Ingredient(
        raw ?? this.raw,
        amount: copyArg<Amount?>(amount, this.amount),
        unit: copyArg<MeasureUnit?>(unit, this.unit),
        unitText: copyArg<String?>(unitText, this.unitText),
        name: name ?? this.name,
        note: copyArg<String?>(note, this.note),
        section: copyArg<String?>(section, this.section),
      );

  @override
  bool operator ==(Object other) =>
      other is Ingredient &&
      other.raw == raw &&
      other.amount == amount &&
      other.unit == unit &&
      other.unitText == unitText &&
      other.name == name &&
      other.note == note &&
      other.section == section;

  @override
  int get hashCode => Object.hash(raw, amount, unit, unitText, name, note, section);

  @override
  String toString() => 'Ingredient(raw=$raw, amount=${kotlinToString(amount)}, unit=${kotlinToString(unit)}, '
      'unitText=${kotlinToString(unitText)}, name=$name, note=${kotlinToString(note)}, '
      'section=${kotlinToString(section)})';
}

@immutable
final class Step {
  const Step(
    this.text, {
    this.section,
    this.ingredientRefs = const <int>[],
    this.detail,
    this.highlights = const <String>[],
  });

  factory Step.fromJson(Map<String, Object?> json) => Step(
        KotlinJson.required(json, 'text', KotlinJson.decodeString),
        section: KotlinJson.nullable(json, 'section', KotlinJson.decodeString),
        ingredientRefs: KotlinJson.optional(
          json,
          'ingredientRefs',
          (Object? v, String p) => KotlinJson.decodeList(v, p, KotlinJson.decodeInt),
          () => const <int>[],
        ),
        detail: KotlinJson.nullable(json, 'detail', KotlinJson.decodeString),
        highlights: KotlinJson.optional(
          json,
          'highlights',
          (Object? v, String p) => KotlinJson.decodeList(v, p, KotlinJson.decodeString),
          () => const <String>[],
        ),
      );

  static Step decode(Object? value, String path) => Step.fromJson(_obj(value, path));

  final String text;
  final String? section;

  /// Indices into Recipe.ingredients used by this step (for "ingredients for this step").
  final List<int> ingredientRefs;

  /// Simplified steps keep the detail they folded away, e.g. "flour, oats, baking soda, cinnamon, salt".
  final String? detail;

  /// Phrases in [text] to highlight, e.g. "Mix the dry ingredients", "10 to 12 min".
  final List<String> highlights;

  Map<String, Object?> toJson({bool encodeDefaults = false}) => <String, Object?>{
        'text': text,
        if (encodeDefaults || section != null) 'section': section,
        if (encodeDefaults || ingredientRefs.isNotEmpty) 'ingredientRefs': List<int>.of(ingredientRefs),
        if (encodeDefaults || detail != null) 'detail': detail,
        if (encodeDefaults || highlights.isNotEmpty) 'highlights': List<String>.of(highlights),
      };

  Step copyWith({
    String? text,
    Object? section = unset,
    List<int>? ingredientRefs,
    Object? detail = unset,
    List<String>? highlights,
  }) =>
      Step(
        text ?? this.text,
        section: copyArg<String?>(section, this.section),
        ingredientRefs: ingredientRefs ?? this.ingredientRefs,
        detail: copyArg<String?>(detail, this.detail),
        highlights: highlights ?? this.highlights,
      );

  @override
  bool operator ==(Object other) =>
      other is Step &&
      other.text == text &&
      other.section == section &&
      const ListEquality<int>().equals(other.ingredientRefs, ingredientRefs) &&
      other.detail == detail &&
      const ListEquality<String>().equals(other.highlights, highlights);

  @override
  int get hashCode => Object.hash(
        text,
        section,
        const ListEquality<int>().hash(ingredientRefs),
        detail,
        const ListEquality<String>().hash(highlights),
      );

  @override
  String toString() => 'Step(text=$text, section=${kotlinToString(section)}, '
      'ingredientRefs=${kotlinToString(ingredientRefs)}, detail=${kotlinToString(detail)}, '
      'highlights=${kotlinToString(highlights)})';
}

@immutable
final class Recipe {
  const Recipe(
    this.id,
    this.title, {
    this.description = '',
    this.photo,
    this.photoRef,
    this.prepMinutes,
    this.cookMinutes,
    this.totalMinutes,
    this.servings,
    this.yieldText,
    this.sourceUrl,
    this.sourceName,
    this.ingredients = const <Ingredient>[],
    this.steps = const <Step>[],
    this.simplifiedSteps,
    this.tags = const <String>[],
    this.courses = const <Course>[],
    this.favorite = false,
    this.rating,
    this.notes = '',
    this.boxId = myBox,
    this.cookedCount = 0,
    this.createdAt = 0,
    this.updatedAt = 0,
    this.easeRating,
    this.protein,
    this.makeSecondsTotal = 0,
    this.makeTimedCount = 0,
  });

  factory Recipe.fromJson(Map<String, Object?> json) => Recipe(
        KotlinJson.required(json, 'id', KotlinJson.decodeString),
        KotlinJson.required(json, 'title', KotlinJson.decodeString),
        description: KotlinJson.optional(json, 'description', KotlinJson.decodeString, () => ''),
        photo: KotlinJson.nullable(json, 'photo', KotlinJson.decodeString),
        photoRef: KotlinJson.nullable(json, 'photoRef', KotlinJson.decodeString),
        prepMinutes: KotlinJson.nullable(json, 'prepMinutes', KotlinJson.decodeInt),
        cookMinutes: KotlinJson.nullable(json, 'cookMinutes', KotlinJson.decodeInt),
        totalMinutes: KotlinJson.nullable(json, 'totalMinutes', KotlinJson.decodeInt),
        servings: KotlinJson.nullable(json, 'servings', KotlinJson.decodeInt),
        yieldText: KotlinJson.nullable(json, 'yieldText', KotlinJson.decodeString),
        sourceUrl: KotlinJson.nullable(json, 'sourceUrl', KotlinJson.decodeString),
        sourceName: KotlinJson.nullable(json, 'sourceName', KotlinJson.decodeString),
        ingredients: KotlinJson.optional(
          json,
          'ingredients',
          (Object? v, String p) => KotlinJson.decodeList(v, p, Ingredient.decode),
          () => const <Ingredient>[],
        ),
        steps: KotlinJson.optional(
          json,
          'steps',
          (Object? v, String p) => KotlinJson.decodeList(v, p, Step.decode),
          () => const <Step>[],
        ),
        simplifiedSteps: KotlinJson.nullable(
          json,
          'simplifiedSteps',
          (Object? v, String p) => KotlinJson.decodeList(v, p, Step.decode),
        ),
        tags: KotlinJson.optional(
          json,
          'tags',
          (Object? v, String p) => KotlinJson.decodeList(v, p, KotlinJson.decodeString),
          () => const <String>[],
        ),
        courses: KotlinJson.optional(json, 'courses', CourseListSerializer.deserialize, () => const <Course>[]),
        favorite: KotlinJson.optional(json, 'favorite', KotlinJson.decodeBoolean, () => false),
        rating: KotlinJson.nullable(json, 'rating', KotlinJson.decodeInt),
        notes: KotlinJson.optional(json, 'notes', KotlinJson.decodeString, () => ''),
        boxId: KotlinJson.optional(json, 'boxId', KotlinJson.decodeString, () => myBox),
        cookedCount: KotlinJson.optional(json, 'cookedCount', KotlinJson.decodeInt, () => 0),
        createdAt: KotlinJson.optional(json, 'createdAt', KotlinJson.decodeLong, () => 0),
        updatedAt: KotlinJson.optional(json, 'updatedAt', KotlinJson.decodeLong, () => 0),
        easeRating: KotlinJson.nullable(json, 'easeRating', KotlinJson.decodeInt),
        protein: KotlinJson.nullable(json, 'protein', KotlinJson.decodeString),
        makeSecondsTotal: KotlinJson.optional(json, 'makeSecondsTotal', KotlinJson.decodeLong, () => 0),
        makeTimedCount: KotlinJson.optional(json, 'makeTimedCount', KotlinJson.decodeInt, () => 0),
      );

  static Recipe decode(Object? value, String path) => Recipe.fromJson(_obj(value, path));

  final String id;
  final String title;
  final String description;

  /// http(s) URL or a local file path / content uri. Null shows a letter tile.
  final String? photo;

  /// The backed-up copy of a photo of one's own: its Storage path (PhotoRefs, 0.2.12). Shown when [photo] can't be.
  /// Written by photo backup; older app versions ignore the field and never write it.
  final String? photoRef;
  final int? prepMinutes;
  final int? cookMinutes;
  final int? totalMinutes;

  /// Base servings the amounts are written for.
  final int? servings;

  /// "Makes 12" style yield when servings isn't natural.
  final String? yieldText;
  final String? sourceUrl;
  final String? sourceName;
  final List<Ingredient> ingredients;
  final List<Step> steps;

  /// Output of the Simplify toggle. Stored separately; [steps] (the original) is never overwritten.
  final List<Step>? simplifiedSteps;
  final List<String> tags;

  /// Which meals this is for. Multi-select: a frittata can be Breakfast AND Lunch. Empty = not set. Stored in
  /// [Course] order without repeats (see [Course.normalize]); unknown names from a newer app are dropped on read.
  final List<Course> courses;
  final bool favorite;

  /// Your own star rating, 1..5, null = not rated.
  final int? rating;

  /// Todd's change (1.0.5): how easy it was to make, from the "You made it!" page: 1 = hard (red frown) .. 5 = easy
  /// (green smile), null = not asked yet. Not in Kotlin: written only when set (defaults included or not), so every
  /// JSON the Kotlin app recorded still encodes byte for byte, and older app versions ignore the field.
  final int? easeRating;

  /// Todd's change (1.0.39): the main protein the cook picked (one of ProteinGuess.names); null = guessed from the
  /// ingredients. Not in Kotlin: written only when set, like [easeRating], so older apps and the web app ignore it.
  final String? protein;

  /// Todd's change (1.0.29): "your average time to make it". Each timed cook (Cook mode opened to "You made it!", see
  /// MakeTime) adds its seconds to [makeSecondsTotal] and 1 to [makeTimedCount]; the average is total / count. Not in
  /// Kotlin: written only when non-zero (defaults included or not), like [easeRating], so older apps and the web app
  /// simply ignore them.
  final int makeSecondsTotal;
  final int makeTimedCount;
  final String notes;
  final String boxId;
  final int cookedCount;

  /// Epoch milliseconds (Kotlin Long).
  final int createdAt;
  final int updatedAt;

  /// Prep + cook when total is missing.
  int? get effectiveTotalMinutes {
    if (totalMinutes != null) return totalMinutes;
    if (prepMinutes == null && cookMinutes == null) return null;
    return ((prepMinutes ?? 0) + (cookMinutes ?? 0)).toSigned(32);
  }

  Map<String, Object?> toJson({bool encodeDefaults = false}) {
    final bool d = encodeDefaults;
    return <String, Object?>{
      'id': id,
      'title': title,
      if (d || description != '') 'description': description,
      if (d || photo != null) 'photo': photo,
      if (d || photoRef != null) 'photoRef': photoRef,
      if (d || prepMinutes != null) 'prepMinutes': prepMinutes,
      if (d || cookMinutes != null) 'cookMinutes': cookMinutes,
      if (d || totalMinutes != null) 'totalMinutes': totalMinutes,
      if (d || servings != null) 'servings': servings,
      if (d || yieldText != null) 'yieldText': yieldText,
      if (d || sourceUrl != null) 'sourceUrl': sourceUrl,
      if (d || sourceName != null) 'sourceName': sourceName,
      if (d || ingredients.isNotEmpty)
        'ingredients': <Map<String, Object?>>[for (final Ingredient i in ingredients) i.toJson(encodeDefaults: d)],
      if (d || steps.isNotEmpty) 'steps': <Map<String, Object?>>[for (final Step s in steps) s.toJson(encodeDefaults: d)],
      if (d || simplifiedSteps != null)
        'simplifiedSteps': simplifiedSteps == null
            ? null
            : <Map<String, Object?>>[for (final Step s in simplifiedSteps!) s.toJson(encodeDefaults: d)],
      if (d || tags.isNotEmpty) 'tags': List<String>.of(tags),
      if (d || courses.isNotEmpty) 'courses': CourseListSerializer.serialize(courses),
      if (d || favorite) 'favorite': favorite,
      if (d || rating != null) 'rating': rating,
      if (d || notes != '') 'notes': notes,
      if (d || boxId != myBox) 'boxId': boxId,
      if (d || cookedCount != 0) 'cookedCount': cookedCount,
      if (d || createdAt != 0) 'createdAt': createdAt,
      if (d || updatedAt != 0) 'updatedAt': updatedAt,
      if (easeRating != null) 'easeRating': easeRating,
      if (protein != null) 'protein': protein,
      if (makeSecondsTotal != 0) 'makeSecondsTotal': makeSecondsTotal,
      if (makeTimedCount != 0) 'makeTimedCount': makeTimedCount,
    };
  }

  Recipe copyWith({
    String? id,
    String? title,
    String? description,
    Object? photo = unset,
    Object? photoRef = unset,
    Object? prepMinutes = unset,
    Object? cookMinutes = unset,
    Object? totalMinutes = unset,
    Object? servings = unset,
    Object? yieldText = unset,
    Object? sourceUrl = unset,
    Object? sourceName = unset,
    List<Ingredient>? ingredients,
    List<Step>? steps,
    Object? simplifiedSteps = unset,
    List<String>? tags,
    List<Course>? courses,
    bool? favorite,
    Object? rating = unset,
    String? notes,
    String? boxId,
    int? cookedCount,
    int? createdAt,
    int? updatedAt,
    Object? easeRating = unset,
    Object? protein = unset,
    int? makeSecondsTotal,
    int? makeTimedCount,
  }) =>
      Recipe(
        id ?? this.id,
        title ?? this.title,
        description: description ?? this.description,
        photo: copyArg<String?>(photo, this.photo),
        photoRef: copyArg<String?>(photoRef, this.photoRef),
        prepMinutes: copyArg<int?>(prepMinutes, this.prepMinutes),
        cookMinutes: copyArg<int?>(cookMinutes, this.cookMinutes),
        totalMinutes: copyArg<int?>(totalMinutes, this.totalMinutes),
        servings: copyArg<int?>(servings, this.servings),
        yieldText: copyArg<String?>(yieldText, this.yieldText),
        sourceUrl: copyArg<String?>(sourceUrl, this.sourceUrl),
        sourceName: copyArg<String?>(sourceName, this.sourceName),
        ingredients: ingredients ?? this.ingredients,
        steps: steps ?? this.steps,
        simplifiedSteps: copyArg<List<Step>?>(simplifiedSteps, this.simplifiedSteps),
        tags: tags ?? this.tags,
        courses: courses ?? this.courses,
        favorite: favorite ?? this.favorite,
        rating: copyArg<int?>(rating, this.rating),
        notes: notes ?? this.notes,
        boxId: boxId ?? this.boxId,
        cookedCount: cookedCount ?? this.cookedCount,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        easeRating: copyArg<int?>(easeRating, this.easeRating),
        protein: copyArg<String?>(protein, this.protein),
        makeSecondsTotal: makeSecondsTotal ?? this.makeSecondsTotal,
        makeTimedCount: makeTimedCount ?? this.makeTimedCount,
      );

  @override
  bool operator ==(Object other) =>
      other is Recipe &&
      other.id == id &&
      other.title == title &&
      other.description == description &&
      other.photo == photo &&
      other.photoRef == photoRef &&
      other.prepMinutes == prepMinutes &&
      other.cookMinutes == cookMinutes &&
      other.totalMinutes == totalMinutes &&
      other.servings == servings &&
      other.yieldText == yieldText &&
      other.sourceUrl == sourceUrl &&
      other.sourceName == sourceName &&
      const ListEquality<Ingredient>().equals(other.ingredients, ingredients) &&
      const ListEquality<Step>().equals(other.steps, steps) &&
      const ListEquality<Step>().equals(other.simplifiedSteps, simplifiedSteps) &&
      const ListEquality<String>().equals(other.tags, tags) &&
      const ListEquality<Course>().equals(other.courses, courses) &&
      other.favorite == favorite &&
      other.rating == rating &&
      other.notes == notes &&
      other.boxId == boxId &&
      other.cookedCount == cookedCount &&
      other.createdAt == createdAt &&
      other.updatedAt == updatedAt &&
      other.easeRating == easeRating &&
      other.protein == protein &&
      other.makeSecondsTotal == makeSecondsTotal &&
      other.makeTimedCount == makeTimedCount;

  @override
  int get hashCode => Object.hashAll(<Object?>[
        id,
        title,
        description,
        photo,
        photoRef,
        prepMinutes,
        cookMinutes,
        totalMinutes,
        servings,
        yieldText,
        sourceUrl,
        sourceName,
        const ListEquality<Ingredient>().hash(ingredients),
        const ListEquality<Step>().hash(steps),
        simplifiedSteps == null ? null : const ListEquality<Step>().hash(simplifiedSteps),
        const ListEquality<String>().hash(tags),
        const ListEquality<Course>().hash(courses),
        favorite,
        rating,
        notes,
        boxId,
        cookedCount,
        createdAt,
        updatedAt,
        easeRating,
        protein,
        makeSecondsTotal,
        makeTimedCount,
      ]);

  // easeRating (1.0.5) and the make times (1.0.29) are left out, so the string matches Kotlin's data-class toString.
  @override
  String toString() => 'Recipe(id=$id, title=$title, description=$description, photo=${kotlinToString(photo)}, '
      'photoRef=${kotlinToString(photoRef)}, prepMinutes=${kotlinToString(prepMinutes)}, '
      'cookMinutes=${kotlinToString(cookMinutes)}, totalMinutes=${kotlinToString(totalMinutes)}, '
      'servings=${kotlinToString(servings)}, yieldText=${kotlinToString(yieldText)}, '
      'sourceUrl=${kotlinToString(sourceUrl)}, sourceName=${kotlinToString(sourceName)}, '
      'ingredients=${kotlinToString(ingredients)}, steps=${kotlinToString(steps)}, '
      'simplifiedSteps=${kotlinToString(simplifiedSteps)}, tags=${kotlinToString(tags)}, '
      'courses=${kotlinToString(courses)}, favorite=$favorite, rating=${kotlinToString(rating)}, notes=$notes, '
      'boxId=$boxId, cookedCount=$cookedCount, createdAt=$createdAt, updatedAt=$updatedAt)';
}

/// A recipe box: your own, or a group's shared one.
@immutable
final class Box {
  const Box(this.id, this.name, this.isGroup);

  factory Box.fromJson(Map<String, Object?> json) => Box(
        KotlinJson.required(json, 'id', KotlinJson.decodeString),
        KotlinJson.required(json, 'name', KotlinJson.decodeString),
        KotlinJson.required(json, 'isGroup', KotlinJson.decodeBoolean),
      );

  static Box decode(Object? value, String path) => Box.fromJson(_obj(value, path));

  final String id;
  final String name;
  final bool isGroup;

  /// No defaults, so both JSON forms are the same.
  Map<String, Object?> toJson({bool encodeDefaults = false}) => <String, Object?>{
        'id': id,
        'name': name,
        'isGroup': isGroup,
      };

  Box copyWith({String? id, String? name, bool? isGroup}) => Box(id ?? this.id, name ?? this.name, isGroup ?? this.isGroup);

  @override
  bool operator ==(Object other) => other is Box && other.id == id && other.name == name && other.isGroup == isGroup;

  @override
  int get hashCode => Object.hash(id, name, isGroup);

  @override
  String toString() => 'Box(id=$id, name=$name, isGroup=$isGroup)';
}

/// How much of a pantry item is left, as a 3-bar gauge that empties: FULL = 3 bars (green), HALF = 2 (orange),
/// LOW = 1 (red), OUT = 0 (grey). Declared fullest first; [bars] is the gauge count.
///
/// Stored by name (Room and Firestore), so the three names from 0.2.2 and earlier keep their meaning. HALF is new in
/// 0.2.3; an older build that reads it falls back to FULL (SyncMappers' default), which is harmless.
enum PantryLevel {
  full('FULL', 3, 'Full'),
  half('HALF', 2, 'Half'),
  low('LOW', 1, 'Low'),
  out('OUT', 0, 'Out');

  const PantryLevel(this.wire, this.bars, this.label);

  final String wire;
  final int bars;
  final String label;

  /// One tap on the gauge: empty one bar; from OUT wrap back to FULL.
  PantryLevel next() => switch (this) {
        PantryLevel.full => PantryLevel.half,
        PantryLevel.half => PantryLevel.low,
        PantryLevel.low => PantryLevel.out,
        PantryLevel.out => PantryLevel.full,
      };

  /// The fraction this bucket stands for when only the name is known (an old phone's write, the long-press menu, a
  /// manual tap): the top of the bucket. 0.66 and 0.33 sit just under 2/3 and 1/3, so they read back as HALF / LOW.
  double get topFraction => switch (this) {
        PantryLevel.full => 1.0,
        PantryLevel.half => 0.66,
        PantryLevel.low => 0.33,
        PantryLevel.out => 0.0,
      };

  static PantryLevel ofBars(int bars) {
    if (bars >= 3) return PantryLevel.full;
    if (bars == 2) return PantryLevel.half;
    if (bars == 1) return PantryLevel.low;
    return PantryLevel.out;
  }

  /// The gauge for a fraction: > 2/3 three green bars, > 1/3 two orange, > 0 one red, else out.
  static PantryLevel ofFraction(double fraction) {
    if (fraction > 2.0 / 3.0) return PantryLevel.full;
    if (fraction > 1.0 / 3.0) return PantryLevel.half;
    if (fraction > 0.0) return PantryLevel.low;
    return PantryLevel.out;
  }

  static PantryLevel? fromWire(String wire) => _byWire(values, wire, (PantryLevel e) => e.wire);

  static PantryLevel decode(Object? value, String path) => KotlinJson.decodeEnum(value, path, fromWire);

  @override
  String toString() => wire;
}

enum PantryCategory {
  herbs('HERBS', 'Herbs'),
  spices('SPICES', 'Spices'),
  basics('BASICS', 'Basics'),
  baking('BAKING', 'Baking'),
  pantry('PANTRY', 'Pantry staples'),
  fridge('FRIDGE', 'Fridge'),
  freezer('FREEZER', 'Freezer'),
  produce('PRODUCE', 'Produce'),
  other('OTHER', 'Other');

  const PantryCategory(this.wire, this.label);

  final String wire;
  final String label;

  static PantryCategory? fromWire(String wire) => _byWire(values, wire, (PantryCategory e) => e.wire);

  static PantryCategory decode(Object? value, String path) => KotlinJson.decodeEnum(value, path, fromWire);

  @override
  String toString() => wire;
}

@immutable
final class PantryItem {
  /// [fraction] defaults to `level.topFraction`, as in Kotlin.
  PantryItem(
    this.id,
    this.name, {
    this.category = PantryCategory.other,
    this.level = PantryLevel.full,
    this.note,
    this.usesSinceRestock = 0,
    this.updatedAt = 0,
    double? fraction,
  }) : fraction = fraction ?? level.topFraction;

  factory PantryItem.fromJson(Map<String, Object?> json) {
    final PantryLevel level = KotlinJson.optional(json, 'level', PantryLevel.decode, () => PantryLevel.full);
    return PantryItem(
      KotlinJson.required(json, 'id', KotlinJson.decodeString),
      KotlinJson.required(json, 'name', KotlinJson.decodeString),
      category: KotlinJson.optional(json, 'category', PantryCategory.decode, () => PantryCategory.other),
      level: level,
      note: KotlinJson.nullable(json, 'note', KotlinJson.decodeString),
      usesSinceRestock: KotlinJson.optional(json, 'usesSinceRestock', KotlinJson.decodeInt, () => 0),
      updatedAt: KotlinJson.optional(json, 'updatedAt', KotlinJson.decodeLong, () => 0),
      fraction: KotlinJson.optional(json, 'fraction', KotlinJson.decodeDouble, () => level.topFraction),
    );
  }

  static PantryItem decode(Object? value, String path) => PantryItem.fromJson(_obj(value, path));

  final String id;
  final String name;
  final PantryCategory category;
  final PantryLevel level;

  /// Free text like "About 8 left" or "Use by Thu".
  final String? note;

  /// How many cooks have used it since it was last marked full. Drives "probably low".
  final int usesSinceRestock;
  final int updatedAt;

  /// How much is left, 0.0..1.0 (0.2.4). [level] is the bucket this falls in and is still stored and synced by name,
  /// because 0.2.2/0.2.3 phones read and write only `level`. When the two disagree, [level] wins: an old phone changed
  /// it (see [reconciled]). Change the amount with [withFraction] / [withLevel], never with copyWith.
  final double fraction;

  /// [fraction] if it falls in [level]'s bucket, otherwise [level]'s top value: the doc was last changed by a phone
  /// that only knows level names (or by copyWith(level: ...)), so its fraction is stale.
  PantryItem reconciled() {
    final double f = PantryFraction.clamp(fraction);
    if (PantryLevel.ofFraction(f) != level) return copyWith(fraction: level.topFraction);
    if (f != fraction) return copyWith(fraction: f);
    return this;
  }

  /// Sets the amount left; [level] follows.
  PantryItem withFraction(double value) {
    final double f = PantryFraction.clamp(value);
    return copyWith(fraction: f, level: PantryLevel.ofFraction(f));
  }

  /// Sets a whole bucket (menu, manual tap, old-phone write): the fraction becomes its top value.
  PantryItem withLevel(PantryLevel value) => copyWith(level: value, fraction: value.topFraction);

  Map<String, Object?> toJson({bool encodeDefaults = false}) {
    final bool d = encodeDefaults;
    return <String, Object?>{
      'id': id,
      'name': name,
      if (d || category != PantryCategory.other) 'category': category.wire,
      if (d || level != PantryLevel.full) 'level': level.wire,
      if (d || note != null) 'note': note,
      if (d || usesSinceRestock != 0) 'usesSinceRestock': usesSinceRestock,
      if (d || updatedAt != 0) 'updatedAt': updatedAt,
      // The serialization plugin compares a Double default with Double.compare, so -0.0 counts as different from 0.0.
      if (d || !kotlinDoubleEquals(fraction, level.topFraction)) 'fraction': fraction,
    };
  }

  /// Kotlin `copy`: [fraction] is kept unless given (copyWith(level: x) leaves a stale fraction, as in Kotlin).
  PantryItem copyWith({
    String? id,
    String? name,
    PantryCategory? category,
    PantryLevel? level,
    Object? note = unset,
    int? usesSinceRestock,
    int? updatedAt,
    double? fraction,
  }) =>
      PantryItem(
        id ?? this.id,
        name ?? this.name,
        category: category ?? this.category,
        level: level ?? this.level,
        note: copyArg<String?>(note, this.note),
        usesSinceRestock: usesSinceRestock ?? this.usesSinceRestock,
        updatedAt: updatedAt ?? this.updatedAt,
        fraction: fraction ?? this.fraction,
      );

  @override
  bool operator ==(Object other) =>
      other is PantryItem &&
      other.id == id &&
      other.name == name &&
      other.category == category &&
      other.level == level &&
      other.note == note &&
      other.usesSinceRestock == usesSinceRestock &&
      other.updatedAt == updatedAt &&
      kotlinDoubleEquals(other.fraction, fraction);

  @override
  int get hashCode => Object.hash(id, name, category, level, note, usesSinceRestock, updatedAt, fraction);

  @override
  String toString() => 'PantryItem(id=$id, name=$name, category=$category, level=$level, note=${kotlinToString(note)}, '
      'usesSinceRestock=$usesSinceRestock, updatedAt=$updatedAt, fraction=${kotlinToString(fraction)})';
}

abstract final class PantryFraction {
  /// 0.0..1.0, rounded to 3 places so repeated draws don't leave float noise (0.30000000004) in synced docs.
  static double clamp(double value) {
    if (value.isNaN) return 1.0;
    final double c = value.coerceIn(0.0, 1.0);
    return javaMathRound(c * 1000.0) / 1000.0;
  }
}

enum PlanKind {
  recipe('RECIPE'),
  leftovers('LEFTOVERS'),
  note('NOTE');

  const PlanKind(this.wire);

  final String wire;

  static PlanKind? fromWire(String wire) => _byWire(values, wire, (PlanKind e) => e.wire);

  static PlanKind decode(Object? value, String path) => KotlinJson.decodeEnum(value, path, fromWire);

  @override
  String toString() => wire;
}

@immutable
final class PlanEntry {
  const PlanEntry(
    this.id,
    this.epochDay,
    this.kind,
    this.title, {
    this.recipeId,
    this.servings,
    this.note,
    this.makesExtra = false,
    this.course,
  });

  factory PlanEntry.fromJson(Map<String, Object?> json) => PlanEntry(
        KotlinJson.required(json, 'id', KotlinJson.decodeString),
        KotlinJson.required(json, 'epochDay', KotlinJson.decodeLong),
        KotlinJson.required(json, 'kind', PlanKind.decode),
        KotlinJson.required(json, 'title', KotlinJson.decodeString),
        recipeId: KotlinJson.nullable(json, 'recipeId', KotlinJson.decodeString),
        servings: KotlinJson.nullable(json, 'servings', KotlinJson.decodeInt),
        note: KotlinJson.nullable(json, 'note', KotlinJson.decodeString),
        makesExtra: KotlinJson.optional(json, 'makesExtra', KotlinJson.decodeBoolean, () => false),
        course: LenientMealSlotSerializer.deserialize(json['course'], 'course'),
      );

  static PlanEntry decode(Object? value, String path) => PlanEntry.fromJson(_obj(value, path));

  final String id;

  /// `java.time.LocalDate.toEpochDay()` (see `LocalDate` / `epochDayOf` in kotlin_compat.dart).
  final int epochDay;
  final PlanKind kind;
  final String title;
  final String? recipeId;

  /// Servings planned (scales the list). Null = the recipe's own.
  final int? servings;
  final String? note;

  /// True when this meal is planned to make extra for a leftovers night.
  final bool makesExtra;

  /// Breakfast / Lunch / Dinner / Snack (0.2.5). Null = not set (a 0.2.4 or older phone wrote it, or the name is
  /// unknown): read it through [PlanCourses.slotOf], which picks the recipe's default. Old phones ignore the field.
  final MealSlot? course;

  Map<String, Object?> toJson({bool encodeDefaults = false}) {
    final bool d = encodeDefaults;
    return <String, Object?>{
      'id': id,
      'epochDay': epochDay,
      'kind': kind.wire,
      'title': title,
      if (d || recipeId != null) 'recipeId': recipeId,
      if (d || servings != null) 'servings': servings,
      if (d || note != null) 'note': note,
      if (d || makesExtra) 'makesExtra': makesExtra,
      if (d || course != null) 'course': LenientMealSlotSerializer.serialize(course),
    };
  }

  PlanEntry copyWith({
    String? id,
    int? epochDay,
    PlanKind? kind,
    String? title,
    Object? recipeId = unset,
    Object? servings = unset,
    Object? note = unset,
    bool? makesExtra,
    Object? course = unset,
  }) =>
      PlanEntry(
        id ?? this.id,
        epochDay ?? this.epochDay,
        kind ?? this.kind,
        title ?? this.title,
        recipeId: copyArg<String?>(recipeId, this.recipeId),
        servings: copyArg<int?>(servings, this.servings),
        note: copyArg<String?>(note, this.note),
        makesExtra: makesExtra ?? this.makesExtra,
        course: copyArg<MealSlot?>(course, this.course),
      );

  @override
  bool operator ==(Object other) =>
      other is PlanEntry &&
      other.id == id &&
      other.epochDay == epochDay &&
      other.kind == kind &&
      other.title == title &&
      other.recipeId == recipeId &&
      other.servings == servings &&
      other.note == note &&
      other.makesExtra == makesExtra &&
      other.course == course;

  @override
  int get hashCode => Object.hash(id, epochDay, kind, title, recipeId, servings, note, makesExtra, course);

  @override
  String toString() => 'PlanEntry(id=$id, epochDay=$epochDay, kind=$kind, title=$title, '
      'recipeId=${kotlinToString(recipeId)}, servings=${kotlinToString(servings)}, note=${kotlinToString(note)}, '
      'makesExtra=$makesExtra, course=${kotlinToString(course)})';
}

/// Grocery aisles, in walking order for a typical store.
enum AisleCategory {
  produce('PRODUCE', 'Produce'),
  bakery('BAKERY', 'Bakery'),
  meatSeafood('MEAT_SEAFOOD', 'Meat & seafood'),
  dairyEggs('DAIRY_EGGS', 'Dairy & eggs'),
  baking('BAKING', 'Baking'),
  spices('SPICES', 'Spices'),
  cannedJarred('CANNED_JARRED', 'Canned & jarred'),
  pastaGrains('PASTA_GRAINS', 'Pasta, rice & grains'),
  condiments('CONDIMENTS', 'Oils & condiments'),
  snacks('SNACKS', 'Snacks'),
  frozen('FROZEN', 'Frozen'),
  beverages('BEVERAGES', 'Beverages'),
  other('OTHER', 'Other');

  const AisleCategory(this.wire, this.label);

  final String wire;
  final String label;

  static AisleCategory? fromWire(String wire) => _byWire(values, wire, (AisleCategory e) => e.wire);

  static AisleCategory decode(Object? value, String path) => KotlinJson.decodeEnum(value, path, fromWire);

  @override
  String toString() => wire;
}

@immutable
final class GroceryItem {
  const GroceryItem(
    this.id,
    this.key,
    this.name, {
    this.amount,
    this.unit,
    this.unitText,
    this.category = AisleCategory.other,
    this.fromRecipes = const <String>[],
    this.checked = false,
    this.manual = false,
    this.pantryNote,
    this.sources = const <String>[],
    this.store,
  });

  factory GroceryItem.fromJson(Map<String, Object?> json) => GroceryItem(
        KotlinJson.required(json, 'id', KotlinJson.decodeString),
        KotlinJson.required(json, 'key', KotlinJson.decodeString),
        KotlinJson.required(json, 'name', KotlinJson.decodeString),
        amount: KotlinJson.nullable(json, 'amount', Amount.decode),
        unit: KotlinJson.nullable(json, 'unit', MeasureUnit.decode),
        unitText: KotlinJson.nullable(json, 'unitText', KotlinJson.decodeString),
        category: KotlinJson.optional(json, 'category', AisleCategory.decode, () => AisleCategory.other),
        fromRecipes: KotlinJson.optional(
          json,
          'fromRecipes',
          (Object? v, String p) => KotlinJson.decodeList(v, p, KotlinJson.decodeString),
          () => const <String>[],
        ),
        checked: KotlinJson.optional(json, 'checked', KotlinJson.decodeBoolean, () => false),
        manual: KotlinJson.optional(json, 'manual', KotlinJson.decodeBoolean, () => false),
        pantryNote: KotlinJson.nullable(json, 'pantryNote', KotlinJson.decodeString),
        sources: KotlinJson.optional(
          json,
          'sources',
          (Object? v, String p) => KotlinJson.decodeList(v, p, KotlinJson.decodeString),
          () => const <String>[],
        ),
        store: KotlinJson.nullable(json, 'store', KotlinJson.decodeString),
      );

  static GroceryItem decode(Object? value, String path) => GroceryItem.fromJson(_obj(value, path));

  final String id;

  /// Normalised name used for merging, e.g. "egg" for "eggs" / "large eggs".
  final String key;

  /// Shown name, e.g. "Eggs".
  final String name;
  final Amount? amount;
  final MeasureUnit? unit;
  final String? unitText;
  final AisleCategory category;

  /// Recipe titles this came from, for the small grey line under the item.
  final List<String> fromRecipes;
  final bool checked;

  /// Added by hand rather than from a recipe.
  final bool manual;

  /// Pantry said "out"/"low" — shown as "From your pantry: out".
  final String? pantryNote;

  /// What put it on the list: `plan:<plan entry id>` from Make list, `recipe:<recipe id>` from a recipe's
  /// Add to shopping list. Lets a second tap skip what is already there instead of doubling the amounts.
  final List<String> sources;

  /// Todd's change (1.0.8): the store whose cart it was pushed to (a name from the person's stores), null = only on the
  /// master list. Not in Kotlin: written only when set, so every JSON the Kotlin app recorded still encodes exactly.
  final String? store;

  Map<String, Object?> toJson({bool encodeDefaults = false}) {
    final bool d = encodeDefaults;
    return <String, Object?>{
      'id': id,
      'key': key,
      'name': name,
      if (d || amount != null) 'amount': amount?.toJson(encodeDefaults: d),
      if (d || unit != null) 'unit': unit?.wire,
      if (d || unitText != null) 'unitText': unitText,
      if (d || category != AisleCategory.other) 'category': category.wire,
      if (d || fromRecipes.isNotEmpty) 'fromRecipes': List<String>.of(fromRecipes),
      if (d || checked) 'checked': checked,
      if (d || manual) 'manual': manual,
      if (d || pantryNote != null) 'pantryNote': pantryNote,
      if (d || sources.isNotEmpty) 'sources': List<String>.of(sources),
      if (store != null) 'store': store,
    };
  }

  GroceryItem copyWith({
    String? id,
    String? key,
    String? name,
    Object? amount = unset,
    Object? unit = unset,
    Object? unitText = unset,
    AisleCategory? category,
    List<String>? fromRecipes,
    bool? checked,
    bool? manual,
    Object? pantryNote = unset,
    List<String>? sources,
    Object? store = unset,
  }) =>
      GroceryItem(
        id ?? this.id,
        key ?? this.key,
        name ?? this.name,
        amount: copyArg<Amount?>(amount, this.amount),
        unit: copyArg<MeasureUnit?>(unit, this.unit),
        unitText: copyArg<String?>(unitText, this.unitText),
        category: category ?? this.category,
        fromRecipes: fromRecipes ?? this.fromRecipes,
        checked: checked ?? this.checked,
        manual: manual ?? this.manual,
        pantryNote: copyArg<String?>(pantryNote, this.pantryNote),
        sources: sources ?? this.sources,
        store: copyArg<String?>(store, this.store),
      );

  @override
  bool operator ==(Object other) =>
      other is GroceryItem &&
      other.id == id &&
      other.key == key &&
      other.name == name &&
      other.amount == amount &&
      other.unit == unit &&
      other.unitText == unitText &&
      other.category == category &&
      const ListEquality<String>().equals(other.fromRecipes, fromRecipes) &&
      other.checked == checked &&
      other.manual == manual &&
      other.pantryNote == pantryNote &&
      const ListEquality<String>().equals(other.sources, sources) &&
      other.store == store;

  @override
  int get hashCode => Object.hash(
        id,
        key,
        name,
        amount,
        unit,
        unitText,
        category,
        const ListEquality<String>().hash(fromRecipes),
        checked,
        manual,
        pantryNote,
        const ListEquality<String>().hash(sources),
      );

  @override
  String toString() => 'GroceryItem(id=$id, key=$key, name=$name, amount=${kotlinToString(amount)}, '
      'unit=${kotlinToString(unit)}, unitText=${kotlinToString(unitText)}, category=$category, '
      'fromRecipes=${kotlinToString(fromRecipes)}, checked=$checked, manual=$manual, '
      'pantryNote=${kotlinToString(pantryNote)}, sources=${kotlinToString(sources)})';
}

@immutable
final class CookLog {
  const CookLog(this.id, this.recipeId, this.cookedAt, {this.rating, this.note, this.photo});

  factory CookLog.fromJson(Map<String, Object?> json) => CookLog(
        KotlinJson.required(json, 'id', KotlinJson.decodeString),
        KotlinJson.required(json, 'recipeId', KotlinJson.decodeString),
        KotlinJson.required(json, 'cookedAt', KotlinJson.decodeLong),
        rating: KotlinJson.nullable(json, 'rating', KotlinJson.decodeInt),
        note: KotlinJson.nullable(json, 'note', KotlinJson.decodeString),
        photo: KotlinJson.nullable(json, 'photo', KotlinJson.decodeString),
      );

  static CookLog decode(Object? value, String path) => CookLog.fromJson(_obj(value, path));

  final String id;
  final String recipeId;

  /// Epoch milliseconds.
  final int cookedAt;
  final int? rating;
  final String? note;
  final String? photo;

  Map<String, Object?> toJson({bool encodeDefaults = false}) {
    final bool d = encodeDefaults;
    return <String, Object?>{
      'id': id,
      'recipeId': recipeId,
      'cookedAt': cookedAt,
      if (d || rating != null) 'rating': rating,
      if (d || note != null) 'note': note,
      if (d || photo != null) 'photo': photo,
    };
  }

  CookLog copyWith({
    String? id,
    String? recipeId,
    int? cookedAt,
    Object? rating = unset,
    Object? note = unset,
    Object? photo = unset,
  }) =>
      CookLog(
        id ?? this.id,
        recipeId ?? this.recipeId,
        cookedAt ?? this.cookedAt,
        rating: copyArg<int?>(rating, this.rating),
        note: copyArg<String?>(note, this.note),
        photo: copyArg<String?>(photo, this.photo),
      );

  @override
  bool operator ==(Object other) =>
      other is CookLog &&
      other.id == id &&
      other.recipeId == recipeId &&
      other.cookedAt == cookedAt &&
      other.rating == rating &&
      other.note == note &&
      other.photo == photo;

  @override
  int get hashCode => Object.hash(id, recipeId, cookedAt, rating, note, photo);

  @override
  String toString() => 'CookLog(id=$id, recipeId=$recipeId, cookedAt=$cookedAt, rating=${kotlinToString(rating)}, '
      'note=${kotlinToString(note)}, photo=${kotlinToString(photo)})';
}
