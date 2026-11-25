// Port of domain/tidy/Organize.kt: the AiAnswer result type, the JSON reading every AI answer goes through, and
// "Organize recipes" (the `organize` AI kind: 20 recipes per use, its payload, guard and how a suggestion is applied).
//
// JSON. Kotlin reads an answer with `Json { ignoreUnknownKeys = true }.parseToJsonElement(text)` inside runCatching and
// looks only at strings (`isString` + `contentOrNull`) and at `booleanOrNull` of "stub". [AiJson.parseObject] gives the
// same answers:
// - Text that `jsonDecode` reads (strict JSON, which is all the server sends: model.js returns JSON.stringify output)
//   is taken from `jsonDecode`. kotlinx reads every such text too, to the same strings and the same key (a repeated
//   key keeps its first place and its last value in both), up to its nesting limit of 400 ([AiJson.maxNestingDepth]),
//   past which both answer "unreadable".
// - Anything else goes through [_KotlinxTreeReader], a copy of kotlinx's non-lenient JsonTreeReader: an unquoted run
//   of ordinary characters is a literal (`TRUE`, `01`, `NaN`, `abc`), raw control characters inside a string are
//   kept, keys must be quoted, trailing commas fail.
// Non-string literals are kept as their text ([_Literal]) because only `booleanOrNull` reads them: `true` in any case,
// quoted or not, is true.
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../kotlin_compat.dart';
import '../model/course.dart';
import '../model/models.dart';
import 'recipe_text_guard.dart';

/// Kotlin `sealed interface AiAnswer<out T>`: every AI answer that writes into a recipe ends up as one of these.
/// Nothing is written for anything but [AiAnswerOk].
@immutable
sealed class AiAnswer<T> {
  const AiAnswer();

  /// Kotlin `AiAnswer.Stub`.
  static const AiAnswerStub stub = AiAnswerStub();
}

/// Kotlin `AiAnswer.Ok`.
final class AiAnswerOk<T> extends AiAnswer<T> {
  const AiAnswerOk(this.value);

  final T value;

  AiAnswerOk<T> copyWith({T? value}) => AiAnswerOk<T>(value ?? this.value);

  @override
  bool operator ==(Object other) =>
      other is AiAnswerOk<Object?> && const DeepCollectionEquality().equals(other.value, value);

  @override
  int get hashCode => const DeepCollectionEquality().hash(value);

  @override
  String toString() => 'Ok(value=${kotlinToString(value)})';
}

/// Kotlin `AiAnswer.Stub`: the server's stand-in reply ("stub": true), AI is not really on. Never used as a result.
final class AiAnswerStub extends AiAnswer<Never> {
  const AiAnswerStub();

  @override
  bool operator ==(Object other) => other is AiAnswerStub;

  @override
  int get hashCode => (AiAnswerStub).hashCode;

  @override
  String toString() => 'Stub';
}

/// Kotlin `AiAnswer.Refused`: unreadable, or it broke a guard. Nothing changes.
final class AiAnswerRefused extends AiAnswer<Never> {
  const AiAnswerRefused(this.reason);

  final String reason;

  AiAnswerRefused copyWith({String? reason}) => AiAnswerRefused(reason ?? this.reason);

  @override
  bool operator ==(Object other) => other is AiAnswerRefused && other.reason == reason;

  @override
  int get hashCode => reason.hashCode;

  @override
  String toString() => 'Refused(reason=$reason)';
}

/// A JSON number, boolean or other unquoted literal, kept as its text (kotlinx `JsonLiteral` with isString false).
final class _Literal {
  const _Literal(this.content);

  final String content;
}

/// Kotlin's internal JSON helpers (`text`, `texts`, `isStub`, and the `json.parseToJsonElement` both logics call).
/// Values in a parsed object are a `String` (a JSON string), a literal (number, boolean or other unquoted text),
/// `null` (JSON null), a `List<Object?>` or a `Map<String, Object?>`.
abstract final class AiJson {
  /// Kotlin `runCatching { json.parseToJsonElement(text) as? JsonObject }.getOrNull()`.
  static Map<String, Object?>? parseObject(String text) {
    Object? tree;
    try {
      tree = _fromDecoded(jsonDecode(text), 1);
    } on _TooDeep {
      return null; // kotlinx: "Json input is too nested", inside runCatching
    } on FormatException {
      try {
        tree = _KotlinxTreeReader(text).readDocument();
      } on Object {
        return null; // runCatching: kotlinx's JsonDecodingException (or anything else) means unreadable
      }
    }
    return tree is Map<String, Object?> ? tree : null;
  }

  /// kotlinx 1.13's default `maxNestingDepth`: objects and arrays together, the outermost counting as 1. 400 levels
  /// read, 401 throw "Json input is too nested" (probed in the 2026-11-24 review).
  static const int maxNestingDepth = 400;

  /// [depth] is the nesting level [v] would sit at if it is an object or array.
  static Object? _fromDecoded(Object? v, int depth) => switch (v) {
        null || String() => v,
        bool() || num() => _Literal('$v'),
        final Map<Object?, Object?> m => depth > maxNestingDepth
            ? throw const _TooDeep()
            : <String, Object?>{
                for (final MapEntry<Object?, Object?> e in m.entries) e.key! as String: _fromDecoded(e.value, depth + 1),
              },
        final List<Object?> xs => depth > maxNestingDepth
            ? throw const _TooDeep()
            : <Object?>[for (final Object? x in xs) _fromDecoded(x, depth + 1)],
        _ => throw StateError('jsonDecode returned ${v.runtimeType}'),
      };


  /// Kotlin `JsonObject.text(key)`: the string at [key], or null when it is missing or not a JSON string.
  static String? text(Map<String, Object?> obj, String key) {
    final Object? v = obj[key];
    return v is String ? v : null;
  }

  /// Kotlin `JsonObject.texts(key)`: the array of strings at [key], or null when it is missing, not an array, or holds
  /// anything but strings.
  static List<String>? texts(Map<String, Object?> obj, String key) {
    final Object? arr = obj[key];
    if (arr is! List<Object?>) return null;
    final List<String> out = <String>[];
    for (final Object? it in arr) {
      if (it is! String) return null;
      out.add(it);
    }
    return out;
  }

  /// Kotlin `JsonObject.isStub()`: "stub" is `true` (kotlinx `booleanOrNull`, which ignores case and also reads the
  /// string "true").
  static bool isStub(Map<String, Object?> obj) {
    final Object? v = obj['stub'];
    final String? content = switch (v) {
      final String s => s,
      final _Literal l => l.content,
      _ => null,
    };
    return content != null && content.equalsIgnoreCase('true');
  }
}

/// Thrown by [AiJson._fromDecoded] past [AiJson.maxNestingDepth].
final class _TooDeep implements Exception {
  const _TooDeep();
}

/// kotlinx-serialization-json's `JsonTreeReader` over a `StringJsonLexer`, non-lenient (the default `Json`), for the
/// texts `jsonDecode` refuses. Throws [FormatException] where kotlinx throws its JsonDecodingException.
final class _KotlinxTreeReader {
  _KotlinxTreeReader(this.s);

  final String s;
  int _pos = 0;
  int _depth = 0;

  void _enter() {
    if (++_depth > AiJson.maxNestingDepth) _fail('Json input is too nested');
  }

  static const int _other = 0, _string = 1, _stringEsc = 2, _whitespace = 3, _comma = 4, _colon = 5;
  static const int _beginObj = 6, _endObj = 7, _beginList = 8, _endList = 9, _eof = 10, _invalid = 127;

  /// kotlinx `charToTokenClass`: 0x00..0x20 are invalid except the four JSON spaces; '~' and above are ordinary.
  static int _classOf(int c) {
    if (c >= 0x7E) return _other;
    switch (c) {
      case 0x09 || 0x0A || 0x0D || 0x20:
        return _whitespace;
      case 0x2C:
        return _comma;
      case 0x3A:
        return _colon;
      case 0x7B:
        return _beginObj;
      case 0x7D:
        return _endObj;
      case 0x5B:
        return _beginList;
      case 0x5D:
        return _endList;
      case 0x22:
        return _string;
      case 0x5C:
        return _stringEsc;
    }
    return c < 0x20 ? _invalid : _other;
  }

  static bool _isSpace(int c) => c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09;

  Never _fail(String message) => throw FormatException(message, s, _pos);

  /// `Json.parseToJsonElement`: one element, then nothing but whitespace.
  Object? readDocument() {
    final Object? result = _read();
    if (_consumeNextToken() != _eof) _fail('Expected EOF after parsing');
    return result;
  }

  int _peekNextToken() {
    while (_pos < s.length && _isSpace(s.codeUnitAt(_pos))) {
      _pos++;
    }
    return _pos < s.length ? _classOf(s.codeUnitAt(_pos)) : _eof;
  }

  int _consumeNextToken() {
    while (_pos < s.length) {
      final int tc = _classOf(s.codeUnitAt(_pos++));
      if (tc != _whitespace) return tc;
    }
    _pos = s.length;
    return _eof;
  }

  void _consumeExpected(int expected) {
    if (_consumeNextToken() != expected) _fail('Unexpected JSON token');
  }

  /// kotlinx `canConsumeValue`: the next non-space char can start a value.
  bool _canConsumeValue() {
    while (_pos < s.length) {
      final int c = s.codeUnitAt(_pos);
      if (_isSpace(c)) {
        _pos++;
        continue;
      }
      return !(c == 0x7D || c == 0x5D || c == 0x3A || c == 0x2C);
    }
    return false;
  }

  Object? _read() => switch (_peekNextToken()) {
        _string => _consumeString(),
        _other => _literal(_consumeStringLenient()),
        _beginObj => _readObject(),
        _beginList => _readArray(),
        _ => _fail('Cannot read Json element because of unexpected token'),
      };

  static Object? _literal(String text) => text == 'null' ? null : _Literal(text);

  Map<String, Object?> _readObject() {
    _enter();
    int lastToken = _consumeNextToken(); // '{'
    if (_peekNextToken() == _comma) _fail('Unexpected leading comma');
    final Map<String, Object?> result = <String, Object?>{};
    while (_canConsumeValue()) {
      final String key = _consumeString();
      _consumeExpected(_colon);
      result[key] = _read();
      lastToken = _consumeNextToken();
      if (lastToken == _comma) continue;
      if (lastToken == _endObj) break;
      _fail('Expected end of the object or comma');
    }
    if (lastToken == _beginObj) {
      _consumeExpected(_endObj);
    } else if (lastToken == _comma) {
      _fail('Trailing comma before the end of JSON object');
    }
    _depth--;
    return result;
  }

  /// kotlinx 1.13's readArray (checked in its bytecode): after an element only ',' or ']' may follow, and ']' ends the
  /// array.
  List<Object?> _readArray() {
    _enter();
    int lastToken = _consumeNextToken(); // '['
    if (_peekNextToken() == _comma) _fail('Unexpected leading comma');
    final List<Object?> result = <Object?>[];
    while (_canConsumeValue()) {
      result.add(_read());
      lastToken = _consumeNextToken();
      if (lastToken == _comma) continue;
      if (lastToken != _endList) _fail('Expected end of the array or comma');
      break;
    }
    if (lastToken == _beginList) {
      _consumeExpected(_endList);
    } else if (lastToken == _comma) {
      _fail('Trailing comma before the end of JSON array');
    }
    _depth--;
    return result;
  }

  /// kotlinx `consumeString` (non-lenient): a quoted string. Raw control characters are kept; escapes are JSON's.
  String _consumeString() {
    _consumeExpected(_string);
    final StringBuffer out = StringBuffer();
    int last = _pos;
    while (true) {
      if (_pos >= s.length) _fail('Unexpected EOF');
      final int c = s.codeUnitAt(_pos);
      if (c == 0x22) break;
      if (c != 0x5C) {
        _pos++;
        continue;
      }
      out.write(s.substring(last, _pos));
      _pos++;
      if (_pos >= s.length) _fail('Expected escape sequence to continue, got EOF');
      final int e = s.codeUnitAt(_pos++);
      if (e == 0x75) {
        // kotlinx needs a char after the four hex digits (startPos + 4 >= length fails).
        if (_pos + 4 >= s.length) _fail('Unexpected EOF during unicode escape');
        int code = 0;
        for (int i = 0; i < 4; i++) {
          code = (code << 4) + _hex(s.codeUnitAt(_pos + i));
        }
        out.writeCharCode(code);
        _pos += 4;
      } else {
        final int? ch = switch (e) {
          0x62 => 0x08, // b
          0x74 => 0x09, // t
          0x6E => 0x0A, // n
          0x66 => 0x0C, // f
          0x72 => 0x0D, // r
          0x2F || 0x22 || 0x5C => e, // / " \
          _ => null,
        };
        if (ch == null) _fail('Invalid escaped char');
        out.writeCharCode(ch);
      }
      last = _pos;
    }
    out.write(s.substring(last, _pos));
    _pos++; // closing quote
    return out.toString();
  }

  int _hex(int c) {
    if (c >= 0x30 && c <= 0x39) return c - 0x30;
    if (c >= 0x61 && c <= 0x66) return c - 0x61 + 10;
    if (c >= 0x41 && c <= 0x46) return c - 0x41 + 10;
    _fail('Invalid toHexChar char');
  }

  /// kotlinx `consumeStringLenient`: a quoted string, or a run of ordinary (`TC_OTHER`) chars.
  String _consumeStringLenient() {
    while (_pos < s.length && _isSpace(s.codeUnitAt(_pos))) {
      _pos++;
    }
    if (_pos >= s.length) _fail('EOF');
    final int token = _classOf(s.codeUnitAt(_pos));
    if (token == _string) return _consumeString();
    if (token != _other) _fail('Expected beginning of the string');
    final int start = _pos;
    while (_pos < s.length && _classOf(s.codeUnitAt(_pos)) == _other) {
      _pos++;
    }
    return s.substring(start, _pos);
  }
}

/// What the AI suggests for one recipe. [cuisine] is blank when unclear; the app files it as a tag. [unsent] = the
/// recipe's own tags that were not sent whole (too many or too long): "replace" never drops those.
@immutable
final class OrganizeSuggestion {
  const OrganizeSuggestion(this.recipeId, this.courses, this.tags, this.cuisine, {this.unsent = const <String>[]});

  final String recipeId;
  final List<Course> courses;
  final List<String> tags;
  final String cuisine;
  final List<String> unsent;

  List<String> get allTags => OrganizeLogic.mergeTags(const <String>[], <String>[...tags, cuisine]);

  OrganizeSuggestion copyWith({
    String? recipeId,
    List<Course>? courses,
    List<String>? tags,
    String? cuisine,
    List<String>? unsent,
  }) =>
      OrganizeSuggestion(
        recipeId ?? this.recipeId,
        courses ?? this.courses,
        tags ?? this.tags,
        cuisine ?? this.cuisine,
        unsent: unsent ?? this.unsent,
      );

  @override
  bool operator ==(Object other) =>
      other is OrganizeSuggestion &&
      other.recipeId == recipeId &&
      const ListEquality<Course>().equals(other.courses, courses) &&
      const ListEquality<String>().equals(other.tags, tags) &&
      other.cuisine == cuisine &&
      const ListEquality<String>().equals(other.unsent, unsent);

  @override
  int get hashCode => Object.hash(recipeId, const ListEquality<Course>().hash(courses),
      const ListEquality<String>().hash(tags), cuisine, const ListEquality<String>().hash(unsent));

  @override
  String toString() => 'OrganizeSuggestion(recipeId=$recipeId, courses=${kotlinToString(courses)}, '
      'tags=${kotlinToString(tags)}, cuisine=$cuisine, unsent=${kotlinToString(unsent)})';
}

/// "Organize recipes": the `organize` AI kind (20 recipes per use), its payload, guard and how a suggestion is applied.
abstract final class OrganizeLogic {
  /// Kotlin `BATCH`.
  static const int batch = 20;

  /// Kotlin `MAX_PAYLOAD_CHARS`. AI_LIMITS.maxPayloadChars on the server is 20,000; stay under it.
  static const int maxPayloadChars = 19000;

  static const int _titleMax = 90;
  static const int _tagMax = 40;

  /// No course or no tags yet. (There is no cuisine field: a cuisine is saved as a tag.)
  static bool needsOrganizing(Recipe recipe) => recipe.courses.isEmpty || recipe.tags.isEmpty;

  /// Kotlin Int arithmetic (wraps at 32 bits, `/` truncates).
  static int usesFor(int recipes) => recipes <= 0 ? 0 : toInt32(recipes + batch - 1) ~/ batch;

  /// Ids on the wire are "1".."20" (short answers finish inside the app's wait); [parse] maps them back by position.
  /// Throws [ArgumentError] (Kotlin `require`) unless [recipes] holds 1 to [batch] recipes.
  static String payload(List<Recipe> recipes) => _fit(recipes).$1;

  /// The payload and how many tags of each recipe it carries.
  static (String, int) _fit(List<Recipe> recipes) {
    if (recipes.isEmpty || recipes.length > batch) throw ArgumentError('Failed requirement.');
    // Plain recipes never come near the limit; a batch of very long ones gets fewer names each until it fits.
    for (final int perRecipe in const <int>[15, 10, 6, 3]) {
      final int tagCount = perRecipe >= 6 ? 12 : 3;
      final String text = _build(recipes, perRecipe, tagCount);
      if (text.length <= maxPayloadChars) return (text, tagCount);
    }
    return (_build(recipes, 0, 0), 0);
  }

  static String _build(List<Recipe> recipes, int perRecipe, int tagCount) => kotlinJsonEncode(<String, Object?>{
        'courses': <String>[for (final Course c in Course.values) c.label],
        'recipes': <Object?>[
          for (int i = 0; i < recipes.length; i++)
            <String, Object?>{
              'id': '${i + 1}',
              'title': recipes[i].title.take(_titleMax),
              'ingredients': <String>[
                for (final Ingredient it in recipes[i].ingredients) it.name.kotlinTrim().take(_tagMax),
              ].where((String it) => it.isNotEmpty).take(perRecipe).toList(),
              'steps': recipes[i].steps.length,
              'tags': <String>[for (final String it in recipes[i].tags.take(tagCount)) it.take(_tagMax)],
              'courses': <String>[for (final Course c in recipes[i].courses) c.label],
              'cuisine': '',
            },
        ],
      });

  /// One suggestion per recipe of [recipes], in its order. Unknown, repeated or missing ids and unknown courses refuse
  /// the lot. Throws [ArgumentError] (Kotlin `require`, in the payload fit) for a batch that is empty or too big, once
  /// the answer has been read and is not a stub.
  static AiAnswer<List<OrganizeSuggestion>> parse(List<Recipe> recipes, String text) {
    final Map<String, Object?>? obj = AiJson.parseObject(text);
    if (obj == null) return const AiAnswerRefused('unreadable');
    if (AiJson.isStub(obj)) return AiAnswer.stub;
    final Object? arr = obj['recipes'];
    if (arr is! List<Object?>) return const AiAnswerRefused('unreadable');
    final Map<String, Recipe> byId = <String, Recipe>{
      for (int i = 0; i < recipes.length; i++) '${i + 1}': recipes[i],
    };
    final int tagsSent = _fit(recipes).$2;
    final Map<String, OrganizeSuggestion> found = <String, OrganizeSuggestion>{};
    for (final Object? el in arr) {
      if (el is! Map<String, Object?>) return const AiAnswerRefused('unreadable');
      final Map<String, Object?> o = el;
      final String? id = AiJson.text(o, 'id');
      if (id == null) return const AiAnswerRefused('no id');
      final Recipe? recipe = byId[id];
      if (recipe == null) return const AiAnswerRefused('unknown id');
      if (found.containsKey(id)) return const AiAnswerRefused('repeated id');
      final List<String>? courses = AiJson.texts(o, 'courses');
      if (courses == null) return const AiAnswerRefused('unreadable');
      final List<Course> mapped = <Course>[];
      for (final String label in courses) {
        final Course? c = Course.values.firstWhereOrNull((Course it) => it.label == label);
        if (c == null) return const AiAnswerRefused('unknown course');
        mapped.add(c);
      }
      final List<String>? tags = AiJson.texts(o, 'tags');
      if (tags == null) return const AiAnswerRefused('unreadable');
      final String cuisine = AiJson.text(o, 'cuisine') ?? '';
      final String stated = <String>[
        recipe.title,
        ...recipe.tags,
        for (final Ingredient it in recipe.ingredients) '${it.raw} . ${it.name}',
      ].join(' . ');
      if (FoodClaims.adds(stated, <String>[...tags, cuisine].join(' . '))) {
        return const AiAnswerRefused('diet or allergy word');
      }
      found[id] = OrganizeSuggestion(
        recipe.id,
        Course.normalize(mapped),
        <String>[
          for (final String t in tags)
            if (_cleanTag(t) case final String c) c,
        ],
        _cleanTag(cuisine) ?? '',
        unsent: <String>[
          for (int i = 0; i < recipe.tags.length; i++)
            if (i >= tagsSent || recipe.tags[i].length > _tagMax) recipe.tags[i],
        ],
      );
    }
    if (found.length != recipes.length) return const AiAnswerRefused('left a recipe out');
    return AiAnswerOk<List<OrganizeSuggestion>>(
      List<OrganizeSuggestion>.unmodifiable(<OrganizeSuggestion>[for (final String id in byId.keys) found[id]!]),
    );
  }

  static final RegExp _spaces = RegExp('${JavaRegex.whitespace}+');

  static String? _cleanTag(String tag) {
    final String t = tag.replaceAll(_spaces, ' ').kotlinTrim().trimStartChars('#').kotlinTrim();
    return t.isNotEmpty && t.length <= _tagMax ? t : null;
  }

  /// [add] joined onto [have]: case-insensitive, the existing spelling wins, and a course name is never made a tag.
  static List<String> mergeTags(List<String> have, List<String> add) {
    final Set<String> seen = <String>{for (final String it in have) it.kotlinTrim().kotlinLowercase()};
    final List<String> extra = <String>[
      for (final String raw in add)
        if (raw.kotlinTrim() case final String t
            when t.isNotEmpty &&
                !Course.values.any((Course it) => it.label.equalsIgnoreCase(t) || it.wire.equalsIgnoreCase(t)) &&
                seen.add(t.kotlinLowercase()))
          t,
    ];
    return List<String>.unmodifiable(<String>[...have, ...extra]);
  }

  /// The recipe with the suggestion applied. Normally only adds. [replace] (the person's own switch) swaps the courses
  /// and tags for the suggested ones, but an empty suggestion never wipes what is there.
  static Recipe apply(Recipe recipe, OrganizeSuggestion s, bool replace) {
    if (!replace) {
      return recipe.copyWith(
        courses: Course.normalize(<Course>[...recipe.courses, ...s.courses]),
        tags: mergeTags(recipe.tags, s.allTags),
      );
    }
    final List<String> tags = s.allTags;
    return recipe.copyWith(
      courses: s.courses.isEmpty ? recipe.courses : s.courses,
      tags: tags.isEmpty ? recipe.tags : mergeTags(tags, s.unsent),
    );
  }
}
