// kotlinx.serialization.json's JsonElement tree (JsonNull, JsonPrimitive, JsonArray, JsonObject), as the sync merge
// (domain/sync/FieldMerge.kt) uses it. Kotlin and Dart phones merge the SAME Firestore documents, so the merge must
// give byte-identical answers, and two things decide that:
//
// - Equality. kotlinx compares primitives by (isString, content text): 1 == 1L, but 1 != 1.0, "1" != 1,
//   0.0 != -0.0 and NaN == NaN. Dart's `==` on plain values says 1 == 1.0 and 0.0 == -0.0 and NaN != NaN, and
//   DeepCollectionEquality inherits that, so FieldMerge.changes/diff would disagree with Kotlin.
// - Text. FieldMerge breaks an equal-stamp tie on `JsonElement.toString()`: strings WITH their quotes and kotlinx
//   escaping (so "Soup" beats "Soup!", because `"` sorts above `!`), longs without a decimal point, doubles as Kotlin
//   prints them (1.0, 1.0E-4, 1.0E7), JsonNull as `null`, arrays and objects as compact JSON in their own order.
//
// So a [JsonPrimitive] keeps exactly what kotlinx keeps: its [JsonPrimitive.content] text and [JsonPrimitive.isString].
// Whether a number is a Long or a Double is fixed when the element is made, from the Dart runtime type:
// `JsonPrimitive(4)` is the Long `4`, `JsonPrimitive(4.0)` is the Double `4.0`. That relies on the Dart VM, where an
// int and a double are distinct types (Android and iOS). On the web 4.0 is an int, so this type, like
// kotlinJsonEncode, is VM-only.
//
// Getting values in and out:
// - `JsonElement.from(value)` turns a plain Dart JSON value (a model's `toJson(encodeDefaults: true)`, `jsonDecode`
//   output, Firestore data with Timestamps already turned into epoch millis) into elements.
// - `element.toDart()` turns it back (Kotlin FirestoreFieldSync.toFirestoreValue: string, then boolean, then an
//   integer literal as int, else double). Feed that to a model's `fromJson`.
// - `element.toString()` is the JSON text, byte for byte as kotlinx prints it.
//
// JsonObject and JsonArray deliberately do NOT implement Map and List (kotlinx's do). A JsonObject passed to a model's
// `fromJson(Map<String, Object?>)` would otherwise compile and then throw at runtime on the first field, and Kotlin
// would have decoded it; `kotlinToString` and `jsonEncode` would also treat them as plain collections. Use
// `content`, `[]`, `containsKey`, `keys` and `toDart()` instead.
//
// Pure Dart: no Flutter, no dart:ui.
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import 'kotlin_compat.dart';

/// kotlinx `JsonElement`: one of [JsonNull], [JsonLiteral] (both [JsonPrimitive]s), [JsonArray] or [JsonObject].
///
/// `==` and `hashCode` follow kotlinx (primitives by content text and string-ness; arrays in order; objects as maps,
/// key order ignored), and `toString()` is the compact JSON text kotlinx prints (key order kept).
@immutable
sealed class JsonElement {
  const JsonElement();

  /// A plain Dart JSON value as an element: null -> [JsonNull.instance]; String, bool, int (a Kotlin Long) and double
  /// (a Kotlin Double) -> [JsonPrimitive]; a Map with String keys -> [JsonObject] (entry order kept); any other
  /// Iterable -> [JsonArray]; a [JsonElement] is returned as it is. Throws [ArgumentError] for anything else
  /// (convert Firestore Timestamps to epoch millis first, as Kotlin's FirestoreFieldSync.toJson does).
  static JsonElement from(Object? value) => switch (value) {
        final JsonElement e => e,
        null || String() || bool() || int() || double() => JsonPrimitive(value),
        final Map<Object?, Object?> m => JsonObject(<String, JsonElement>{
            for (final MapEntry<Object?, Object?> e in m.entries) _key(e.key): from(e.value),
          }),
        final Iterable<Object?> xs => JsonArray(<JsonElement>[for (final Object? x in xs) from(x)]),
        _ => throw ArgumentError.value(value, 'value', 'not a JSON value'),
      };

  static String _key(Object? key) =>
      key is String ? key : throw ArgumentError.value(key, 'key', 'JSON object keys must be strings');

  /// Back to a plain Dart JSON value: [JsonNull] -> null; a string literal -> its String; another literal -> bool
  /// for `true`/`false` (ignoring case, as kotlinx's `booleanOrNull`), int for an integer literal (`-?[0-9]+` that
  /// fits 64 bits), else double, else its text; [JsonArray] -> a new `List<Object?>`; [JsonObject] -> a new
  /// `Map<String, Object?>` in the same key order. This is Kotlin's FirestoreFieldSync.toFirestoreValue for every
  /// literal kotlinx itself prints. A hand-written literal such as `1e3` comes back as the double 1000.0 here, where
  /// Kotlin's `longOrNull` would read the Long 1000.
  Object? toDart();
}

/// kotlinx `JsonPrimitive`: a [JsonLiteral] or [JsonNull]. Kotlin `JsonPrimitive(x)` is `JsonPrimitive(x)` here.
sealed class JsonPrimitive extends JsonElement {
  const JsonPrimitive._();

  /// Kotlin's `JsonPrimitive(String?)`, `JsonPrimitive(Boolean?)` and `JsonPrimitive(Number?)` in one: null gives
  /// [JsonNull.instance]; a String a string literal; a bool `true`/`false`; an int a Long literal (`4`); a double a
  /// Double literal printed by [kotlinDoubleToString] (`4.0`, `1.0E-4`, `NaN`). Throws [ArgumentError] otherwise.
  factory JsonPrimitive(Object? value) => switch (value) {
        null => JsonNull.instance,
        final String s => JsonLiteral(s, isString: true),
        final bool b => JsonLiteral(b ? 'true' : 'false', isString: false),
        final int i => JsonLiteral('$i', isString: false),
        final double d => JsonLiteral(kotlinDoubleToString(d), isString: false),
        _ => throw ArgumentError.value(value, 'value', 'not a JSON primitive (String, bool, int, double or null)'),
      };

  /// True for a JSON string (printed with quotes), false for numbers, booleans and [JsonNull].
  bool get isString;

  /// The text: a string's value without quotes or escapes, a number or boolean as printed, `null` for [JsonNull].
  String get content;

  /// kotlinx `contentOrNull`: [content], or null for [JsonNull].
  String? get contentOrNull => this is JsonNull ? null : content;

  /// kotlinx `booleanOrNull`: true when [content] equals `true` ignoring case, false for `false` ignoring case, else
  /// null. It reads strings too: `"true"`, `"TRUE"` and `"True"` are all true, and `"falſe"` is false (Java's
  /// equalsIgnoreCase folds the long s). Checked on the JVM with kotlinx-serialization-json 1.13.0.
  bool? get booleanOrNull {
    if (content.equalsIgnoreCase('true')) return true;
    if (content.equalsIgnoreCase('false')) return false;
    return null;
  }

  /// kotlinx prints a primitive as its [content]; [JsonLiteral] adds quotes and escapes to strings.
  @override
  String toString() => content;
}

/// kotlinx `JsonLiteral` (internal there): a string, number or boolean, kept as its text.
///
/// Prefer `JsonPrimitive(value)`. Make one directly only to keep a literal's exact text (Kotlin's
/// `JsonUnquotedLiteral`, or a number read from JSON text): `JsonLiteral('1e3', isString: false)` stays `1e3` and is
/// not equal to `JsonPrimitive(1000.0)`. Do not make an unquoted `null`; use [JsonNull.instance].
final class JsonLiteral extends JsonPrimitive {
  const JsonLiteral(this.content, {required this.isString}) : super._();

  @override
  final String content;

  @override
  final bool isString;

  /// A string with quotes and kotlinx escaping (only `"`, `\` and U+0000..U+001F are escaped), otherwise the text.
  @override
  String toString() => isString ? kotlinJsonEncode(content) : content;

  @override
  bool operator ==(Object other) => other is JsonLiteral && other.isString == isString && other.content == content;

  @override
  int get hashCode => Object.hash(isString, content);

  @override
  Object? toDart() {
    if (isString) return content;
    final bool? b = booleanOrNull;
    if (b != null) return b;
    if (_integer.hasMatch(content)) {
      final int? i = int.tryParse(content);
      if (i != null) return i;
    }
    return double.tryParse(content) ?? content;
  }

  static final RegExp _integer = RegExp(r'^-?[0-9]+$');
}

/// kotlinx `JsonNull`: a cleared field. One instance, [JsonNull.instance]; test with `is JsonNull`.
///
/// Never write `x == JsonNull`: in Dart that compares with the Type object and is always false.
final class JsonNull extends JsonPrimitive {
  const JsonNull._() : super._();

  /// Kotlin's `JsonNull` object.
  static const JsonNull instance = JsonNull._();

  @override
  bool get isString => false;

  @override
  String get content => 'null';

  @override
  Object? toDart() => null;
}

/// kotlinx `JsonArray`: elements in order, printed `[a,b]`.
final class JsonArray extends JsonElement {
  /// Copies [content] into an unmodifiable list.
  JsonArray(List<JsonElement> content) : content = List<JsonElement>.unmodifiable(content);

  /// The elements (unmodifiable).
  final List<JsonElement> content;

  JsonElement operator [](int index) => content[index];

  int get length => content.length;

  bool get isEmpty => content.isEmpty;

  @override
  String toString() => '[${content.join(',')}]';

  @override
  bool operator ==(Object other) =>
      other is JsonArray && const ListEquality<JsonElement>().equals(other.content, content);

  @override
  int get hashCode => const ListEquality<JsonElement>().hash(content);

  @override
  List<Object?> toDart() => <Object?>[for (final JsonElement e in content) e.toDart()];
}

/// kotlinx `JsonObject`: fields in insertion order, printed `{"k":v,...}` in that order; equality ignores the order.
final class JsonObject extends JsonElement {
  /// Copies [content] into an unmodifiable map with the same key order.
  JsonObject(Map<String, JsonElement> content) : content = Map<String, JsonElement>.unmodifiable(content);

  /// The fields (unmodifiable, in insertion order).
  final Map<String, JsonElement> content;

  JsonElement? operator [](String key) => content[key];

  /// Kotlin `key in obj`.
  bool containsKey(String key) => content.containsKey(key);

  Iterable<String> get keys => content.keys;

  int get length => content.length;

  bool get isEmpty => content.isEmpty;

  @override
  String toString() => '{${content.entries.map(_entry).join(',')}}';

  static String _entry(MapEntry<String, JsonElement> e) => '${kotlinJsonEncode(e.key)}:${e.value}';

  @override
  bool operator ==(Object other) =>
      other is JsonObject && const MapEquality<String, JsonElement>().equals(other.content, content);

  @override
  int get hashCode => const MapEquality<String, JsonElement>().hash(content);

  @override
  Map<String, Object?> toDart() => <String, Object?>{
        for (final MapEntry<String, JsonElement> e in content.entries) e.key: e.value.toDart(),
      };
}

/// Kotlin `Json.parseToJsonElement(text)` for text kotlinx (or [kotlinJsonEncode], or `JsonElement.toString()`)
/// wrote: numbers come back as kotlinx printed them, because Kotlin prints the shortest text that reads back as the
/// same double. Text from elsewhere is read through `jsonDecode`, so a literal is re-printed in Kotlin's form
/// (`1e3` becomes `1000.0`, `1.50` becomes `1.5`) where kotlinx would keep the original text. Throws
/// [FormatException] for invalid JSON.
JsonElement parseToJsonElement(String text) => JsonElement.from(jsonDecode(text));
