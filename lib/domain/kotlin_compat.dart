// Kotlin/JVM behaviour that Dart does differently, in one place (see lib/domain/PORTING.md, "## kotlin_compat API").
//
// Every helper here reproduces what the Kotlin :domain module gets from kotlin-stdlib 2.4 on JDK 21 (the JVM its unit
// tests run on). Reference values in test/domain/kotlin_compat_test.dart were produced on that JVM on 2026-11-24.
// Pure Dart: no Flutter, no dart:ui.
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:collection/collection.dart' show mergeSort;
import 'package:meta/meta.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;

// =====================================================================================================================
// Sorting and collections (Kotlin's sorts are stable; Dart's List.sort is not)
// =====================================================================================================================

/// Kotlin `compareValues(a, b)`: null sorts before any value, otherwise `a.compareTo(b)`.
int compareValues(Comparable<Object?>? a, Comparable<Object?>? b) {
  if (identical(a, b)) return 0;
  if (a == null) return -1;
  if (b == null) return 1;
  return a.compareTo(b);
}

/// Kotlin `sortedWith(comparator)`: a new list, stable (equal elements keep their order).
List<T> sortedWith<T>(Iterable<T> items, Comparator<T> comparator) {
  final List<T> out = List<T>.of(items);
  mergeSort<T>(out, compare: comparator);
  return out;
}

/// Kotlin `sortedBy { selector }`: stable, nulls first.
List<T> sortedBy<T>(Iterable<T> items, Comparable<Object?>? Function(T) selector) =>
    sortedWith<T>(items, compareBy<T>(<Comparable<Object?>? Function(T)>[selector]));

/// Kotlin `sortedByDescending { selector }`: stable, nulls last.
List<T> sortedByDescending<T>(Iterable<T> items, Comparable<Object?>? Function(T) selector) =>
    sortedWith<T>(items, compareByDescending<T>(selector));

/// Kotlin `sorted()` (natural order, stable).
List<T> sortedNatural<T extends Comparable<Object?>>(Iterable<T> items) =>
    sortedWith<T>(items, (T a, T b) => a.compareTo(b));

/// Kotlin `sortedDescending()` (stable).
List<T> sortedNaturalDescending<T extends Comparable<Object?>>(Iterable<T> items) =>
    sortedWith<T>(items, (T a, T b) => b.compareTo(a));

/// Kotlin `MutableList.sortWith(comparator)`: in place, stable.
void sortWith<T>(List<T> list, Comparator<T> comparator) => mergeSort<T>(list, compare: comparator);

/// Kotlin `MutableList.sortBy { selector }`: in place, stable, nulls first.
void sortBy<T>(List<T> list, Comparable<Object?>? Function(T) selector) =>
    sortWith<T>(list, compareBy<T>(<Comparable<Object?>? Function(T)>[selector]));

/// Kotlin `compareBy(sel1, sel2, ...)`: the first selector that differs decides; nulls first.
Comparator<T> compareBy<T>(List<Comparable<Object?>? Function(T)> selectors) => (T a, T b) {
      for (final Comparable<Object?>? Function(T) s in selectors) {
        final int c = compareValues(s(a), s(b));
        if (c != 0) return c;
      }
      return 0;
    };

/// Kotlin `compareByDescending(selector)`.
Comparator<T> compareByDescending<T>(Comparable<Object?>? Function(T) selector) =>
    (T a, T b) => compareValues(selector(b), selector(a));

/// Kotlin `Comparator.thenBy`, `thenByDescending`, `thenComparator`/`then`, `reversed`.
extension KotlinComparator<T> on Comparator<T> {
  Comparator<T> thenBy(Comparable<Object?>? Function(T) selector) => (T a, T b) {
        final int c = this(a, b);
        return c != 0 ? c : compareValues(selector(a), selector(b));
      };

  Comparator<T> thenByDescending(Comparable<Object?>? Function(T) selector) => (T a, T b) {
        final int c = this(a, b);
        return c != 0 ? c : compareValues(selector(b), selector(a));
      };

  Comparator<T> then(Comparator<T> other) => (T a, T b) {
        final int c = this(a, b);
        return c != 0 ? c : other(a, b);
      };

  Comparator<T> reversed() => (T a, T b) => this(b, a);
}

/// Kotlin `maxByOrNull`: the FIRST element with the largest key (later equal keys do not replace it).
T? maxByOrNull<T>(Iterable<T> items, Comparable<Object?> Function(T) selector) {
  final Iterator<T> it = items.iterator;
  if (!it.moveNext()) return null;
  T best = it.current;
  Comparable<Object?> bestKey = selector(best);
  while (it.moveNext()) {
    final T e = it.current;
    final Comparable<Object?> k = selector(e);
    if (bestKey.compareTo(k) < 0) {
      best = e;
      bestKey = k;
    }
  }
  return best;
}

/// Kotlin `minByOrNull`: the FIRST element with the smallest key.
T? minByOrNull<T>(Iterable<T> items, Comparable<Object?> Function(T) selector) {
  final Iterator<T> it = items.iterator;
  if (!it.moveNext()) return null;
  T best = it.current;
  Comparable<Object?> bestKey = selector(best);
  while (it.moveNext()) {
    final T e = it.current;
    final Comparable<Object?> k = selector(e);
    if (bestKey.compareTo(k) > 0) {
      best = e;
      bestKey = k;
    }
  }
  return best;
}

/// Kotlin `distinctBy { key }`: first occurrence wins, order kept.
List<T> distinctBy<T, K>(Iterable<T> items, K Function(T) key) {
  final Set<K> seen = <K>{};
  return <T>[
    for (final T e in items)
      if (seen.add(key(e))) e,
  ];
}

/// Kotlin `List.takeLast(n)` / `dropLast(n)` (Kotlin throws on negative n, so do these).
extension KotlinList<T> on List<T> {
  List<T> takeLast(int n) {
    _requireNonNegative(n);
    return n >= length ? List<T>.of(this) : sublist(length - n);
  }

  List<T> dropLast(int n) {
    _requireNonNegative(n);
    return n >= length ? <T>[] : sublist(0, length - n);
  }
}

void _requireNonNegative(int n) {
  if (n < 0) throw ArgumentError('Requested character count $n is less than zero.');
}

// =====================================================================================================================
// Characters (Kotlin Char = one UTF-16 code unit; surrogates are never letters, digits or cased)
// =====================================================================================================================

/// Kotlin `Char` predicates and case mappings on a UTF-16 code unit (0..0xFFFF).
///
/// Letter, digit and cased tests use Dart's Unicode regex tables (Unicode 16+); JDK 21 uses Unicode 15.0, so the eight
/// letters added in Unicode 16 inside the BMP (U+1C89, U+1C8A, U+A7CB..U+A7CD, U+A7DA..U+A7DC) are letters here and not
/// on that JVM. Case mappings are JDK 21's exactly (Dart's own tables are older; the differences are tabled below).
abstract final class KotlinChar {
  static const int _known = 0x80, _letter = 1, _digit = 2, _space = 4, _upper = 8, _lower = 16;
  static final Uint8List _flags = Uint8List(0x10000);
  static final RegExp _rxLetter = RegExp(r'\p{L}', unicode: true);
  static final RegExp _rxDigit = RegExp(r'\p{Nd}', unicode: true);
  static final RegExp _rxUpper = RegExp(r'\p{Uppercase}', unicode: true);
  static final RegExp _rxLower = RegExp(r'\p{Lowercase}', unicode: true);

  static int _flagsOf(int c) {
    RangeError.checkValueInInterval(c, 0, 0xFFFF, 'c');
    int f = _flags[c];
    if (f == 0) {
      f = _known | _compute(c);
      _flags[c] = f;
    }
    return f;
  }

  static int _compute(int c) {
    if (c < 0x80) {
      int f = 0;
      if ((c >= 0x41 && c <= 0x5A)) f |= _letter | _upper;
      if ((c >= 0x61 && c <= 0x7A)) f |= _letter | _lower;
      if (c >= 0x30 && c <= 0x39) f |= _digit;
      if ((c >= 0x09 && c <= 0x0D) || (c >= 0x1C && c <= 0x20)) f |= _space;
      return f;
    }
    if (c >= 0xD800 && c <= 0xDFFF) return 0;
    final String s = String.fromCharCode(c);
    int f = 0;
    if (_rxLetter.hasMatch(s)) f |= _letter;
    if (_rxDigit.hasMatch(s)) f |= _digit;
    if (_isKotlinSpace(c)) f |= _space;
    if (_rxUpper.hasMatch(s)) f |= _upper;
    if (_rxLower.hasMatch(s)) f |= _lower;
    return f;
  }

  // Kotlin Char.isWhitespace() = Character.isWhitespace || Character.isSpaceChar: Zs, Zl, Zp, U+0009..U+000D and
  // U+001C..U+001F. Not U+0085 (NEL), U+180E or U+FEFF (all of which Dart's String.trim removes).
  static bool _isKotlinSpace(int c) =>
      (c >= 0x09 && c <= 0x0D) ||
      (c >= 0x1C && c <= 0x20) ||
      c == 0xA0 ||
      c == 0x1680 ||
      (c >= 0x2000 && c <= 0x200A) ||
      c == 0x2028 ||
      c == 0x2029 ||
      c == 0x202F ||
      c == 0x205F ||
      c == 0x3000;

  /// `Char.isLetter()` (general category L*).
  static bool isLetter(int c) => _flagsOf(c) & _letter != 0;

  /// `Char.isDigit()` (category Nd, any script: Arabic-Indic U+0660 and fullwidth U+FF15 are digits).
  static bool isDigit(int c) => _flagsOf(c) & _digit != 0;

  /// `Char.isLetterOrDigit()`.
  static bool isLetterOrDigit(int c) => _flagsOf(c) & (_letter | _digit) != 0;

  /// Kotlin `Char.isWhitespace()` (see [JavaRegex.kotlinWhitespace] for the same set as a regex class).
  static bool isWhitespace(int c) => _flagsOf(c) & _space != 0;

  /// `Char.isUpperCase()` = Java `Character.isUpperCase` (Lu or Other_Uppercase, so U+2160 'Ⅰ' counts).
  static bool isUpperCase(int c) => _flagsOf(c) & _upper != 0;

  /// `Char.isLowerCase()` = Java `Character.isLowerCase` (Ll or Other_Lowercase, so 'ª' and U+02B0 count).
  static bool isLowerCase(int c) => _flagsOf(c) & _lower != 0;

  static final Int32List _upperCache = Int32List(0x10000);
  static final Int32List _lowerCache = Int32List(0x10000);

  /// `Char.uppercaseChar()` = Java `Character.toUpperCase(char)`: the simple one-to-one mapping ('ß' stays 'ß').
  static int uppercaseChar(int c) {
    RangeError.checkValueInInterval(c, 0, 0xFFFF, 'c');
    int v = _upperCache[c];
    if (v == 0) {
      v = 1 + (_CaseTables.upperChar[c] ?? _dartSingle(c, upper: true));
      _upperCache[c] = v;
    }
    return v - 1;
  }

  /// `Char.lowercaseChar()` = Java `Character.toLowerCase(char)`.
  static int lowercaseChar(int c) {
    RangeError.checkValueInInterval(c, 0, 0xFFFF, 'c');
    int v = _lowerCache[c];
    if (v == 0) {
      v = 1 + (_CaseTables.lowerChar[c] ?? _dartSingle(c, upper: false));
      _lowerCache[c] = v;
    }
    return v - 1;
  }

  static int _dartSingle(int c, {required bool upper}) {
    if (c >= 0xD800 && c <= 0xDFFF) return c;
    final String s = String.fromCharCode(c);
    final String m = upper ? s.toUpperCase() : s.toLowerCase();
    return m.length == 1 ? m.codeUnitAt(0) : c;
  }

  /// Kotlin `Char.equals(other, ignoreCase = true)`: equal, or equal upper cases, or equal lower cases of those.
  static bool equalsIgnoreCase(int a, int b) {
    if (a == b) return true;
    final int ua = uppercaseChar(a), ub = uppercaseChar(b);
    return ua == ub || lowercaseChar(ua) == lowercaseChar(ub);
  }
}

// =====================================================================================================================
// Strings
// =====================================================================================================================

/// Kotlin String functions whose Dart namesakes behave differently (or do not exist).
extension KotlinString on String {
  /// Kotlin `take(n)`: the first n code units, or the whole string when shorter. Throws on negative n.
  String take(int n) {
    _requireNonNegative(n);
    return n >= length ? this : substring(0, n);
  }

  /// Kotlin `drop(n)`.
  String drop(int n) {
    _requireNonNegative(n);
    return n >= length ? '' : substring(n);
  }

  /// Kotlin `takeLast(n)`.
  String takeLast(int n) {
    _requireNonNegative(n);
    return n >= length ? this : substring(length - n);
  }

  /// Kotlin `dropLast(n)`.
  String dropLast(int n) {
    _requireNonNegative(n);
    return n >= length ? '' : substring(0, length - n);
  }

  /// Kotlin `trim()`: strips [KotlinChar.isWhitespace] chars. Dart's `trim()` also strips U+0085 and U+FEFF and keeps
  /// U+001C..U+001F, so it is not the same.
  String kotlinTrim() {
    int start = 0, end = length;
    while (start < end && KotlinChar.isWhitespace(codeUnitAt(start))) {
      start++;
    }
    while (end > start && KotlinChar.isWhitespace(codeUnitAt(end - 1))) {
      end--;
    }
    return substring(start, end);
  }

  /// Kotlin `trimStart()`.
  String kotlinTrimStart() {
    int start = 0;
    while (start < length && KotlinChar.isWhitespace(codeUnitAt(start))) {
      start++;
    }
    return substring(start);
  }

  /// Kotlin `trimEnd()`.
  String kotlinTrimEnd() {
    int end = length;
    while (end > 0 && KotlinChar.isWhitespace(codeUnitAt(end - 1))) {
      end--;
    }
    return substring(0, end);
  }

  /// Kotlin `trim(vararg chars)`: each code unit of [chars] is one char to strip. `trimChars('. ')` = `trim('.', ' ')`.
  String trimChars(String chars) => trimStartChars(chars).trimEndChars(chars);

  /// Kotlin `trimStart(vararg chars)`.
  String trimStartChars(String chars) {
    int start = 0;
    while (start < length && chars.contains(this[start])) {
      start++;
    }
    return substring(start);
  }

  /// Kotlin `trimEnd(vararg chars)`.
  String trimEndChars(String chars) {
    int end = length;
    while (end > 0 && chars.contains(this[end - 1])) {
      end--;
    }
    return substring(0, end);
  }

  /// Kotlin `isBlank()`: empty or only [KotlinChar.isWhitespace] chars.
  bool get kotlinIsBlank {
    for (int i = 0; i < length; i++) {
      if (!KotlinChar.isWhitespace(codeUnitAt(i))) return false;
    }
    return true;
  }

  /// Kotlin `isNotBlank()`.
  bool get kotlinIsNotBlank => !kotlinIsBlank;

  /// Kotlin `lowercase()` = Java `toLowerCase(Locale.ROOT)`: 'İ' -> "i̇" (two chars), a final 'Σ' -> 'ς', and the
  /// JDK 21 mappings Dart's older tables lack (Cherokee, Georgian Mtavruli, Latin Extended-D, ...).
  String kotlinLowercase() => _CaseTables.convert(this, upper: false);

  /// Kotlin `uppercase()` = Java `toUpperCase(Locale.ROOT)`: 'ß' -> "SS", 'ﬁ' -> "FI", 'ŉ' -> "ʼN" and the other
  /// SpecialCasing expansions, plus the JDK 21 mappings Dart's older tables lack.
  String kotlinUppercase() => _CaseTables.convert(this, upper: true);

  /// Kotlin `equals(other, ignoreCase = true)` (per UTF-16 char, see [KotlinChar.equalsIgnoreCase]).
  bool equalsIgnoreCase(String other) => length == other.length && _regionMatchesIgnoreCase(this, 0, other, 0, length);

  /// Kotlin `startsWith(prefix, ignoreCase = true)`.
  bool startsWithIgnoreCase(String prefix) =>
      prefix.length <= length && _regionMatchesIgnoreCase(this, 0, prefix, 0, prefix.length);

  /// Kotlin `endsWith(suffix, ignoreCase = true)`.
  bool endsWithIgnoreCase(String suffix) =>
      suffix.length <= length && _regionMatchesIgnoreCase(this, length - suffix.length, suffix, 0, suffix.length);

  /// Kotlin `indexOf(other, startIndex, ignoreCase = true)`; -1 when absent.
  int indexOfIgnoreCase(String other, [int startIndex = 0]) {
    final int from = startIndex < 0 ? 0 : startIndex;
    for (int i = from; i <= length - other.length; i++) {
      if (_regionMatchesIgnoreCase(this, i, other, 0, other.length)) return i;
    }
    return -1;
  }

  /// Kotlin `contains(other, ignoreCase = true)`.
  bool containsIgnoreCase(String other) => indexOfIgnoreCase(other) >= 0;

  /// Kotlin `replaceFirstChar { it.uppercaseChar() }` (simple mapping of the first UTF-16 unit).
  String replaceFirstCharUppercase() =>
      isEmpty ? this : String.fromCharCode(KotlinChar.uppercaseChar(codeUnitAt(0))) + substring(1);

  /// Kotlin `replaceFirstChar { it.lowercaseChar() }`.
  String replaceFirstCharLowercase() =>
      isEmpty ? this : String.fromCharCode(KotlinChar.lowercaseChar(codeUnitAt(0))) + substring(1);

  /// Kotlin `substringBefore(delimiter)`: the whole string when the delimiter is missing.
  String substringBefore(String delimiter, [String? missingDelimiterValue]) {
    final int i = indexOf(delimiter);
    return i < 0 ? (missingDelimiterValue ?? this) : substring(0, i);
  }

  /// Kotlin `substringAfter(delimiter)`.
  String substringAfter(String delimiter, [String? missingDelimiterValue]) {
    final int i = indexOf(delimiter);
    return i < 0 ? (missingDelimiterValue ?? this) : substring(i + delimiter.length);
  }

  /// Kotlin `substringBeforeLast(delimiter)`.
  String substringBeforeLast(String delimiter, [String? missingDelimiterValue]) {
    final int i = lastIndexOf(delimiter);
    return i < 0 ? (missingDelimiterValue ?? this) : substring(0, i);
  }

  /// Kotlin `substringAfterLast(delimiter)`.
  String substringAfterLast(String delimiter, [String? missingDelimiterValue]) {
    final int i = lastIndexOf(delimiter);
    return i < 0 ? (missingDelimiterValue ?? this) : substring(i + delimiter.length);
  }

  /// Kotlin `removePrefix(prefix)`.
  String removePrefix(String prefix) => startsWith(prefix) ? substring(prefix.length) : this;

  /// Kotlin `removeSuffix(suffix)`.
  String removeSuffix(String suffix) => endsWith(suffix) ? substring(0, length - suffix.length) : this;

  /// Kotlin `lines()`: splits on \r\n, \n and \r only, and keeps a trailing empty line ("a\n" -> ["a", ""]).
  List<String> kotlinLines() {
    final List<String> out = <String>[];
    int start = 0;
    for (int i = 0; i < length; i++) {
      final int c = codeUnitAt(i);
      if (c == 0x0A) {
        out.add(substring(start, i));
        start = i + 1;
      } else if (c == 0x0D) {
        out.add(substring(start, i));
        if (i + 1 < length && codeUnitAt(i + 1) == 0x0A) i++;
        start = i + 1;
      }
    }
    out.add(substring(start));
    return out;
  }

  /// Kotlin `split(regex, limit)` / `split(delimiter, limit = limit)`. Unlike Dart's `split`, empty matches split too
  /// and leading/trailing empty strings are kept: `"abc".kotlinSplit('')` is `["", "a", "b", "c", ""]`.
  List<String> kotlinSplit(Pattern pattern, {int limit = 0}) {
    if (limit < 0) throw ArgumentError('Limit must be non-negative, but was $limit');
    final Iterator<Match> it = pattern.allMatches(this).iterator;
    if (limit == 1 || !it.moveNext()) return <String>[this];
    final List<String> out = <String>[];
    int lastStart = 0;
    final int lastSplit = limit - 1;
    do {
      final Match m = it.current;
      out.add(substring(lastStart, m.start));
      lastStart = m.end;
      if (lastSplit >= 0 && out.length == lastSplit) break;
    } while (it.moveNext());
    out.add(substring(lastStart));
    return out;
  }

  /// Kotlin `replace(regex, replacement)`: Java replacement syntax, so `$1`, `${name}` and `\$` work (Dart's
  /// `replaceAll` inserts the replacement literally). A group that did not take part inserts nothing.
  String kotlinReplace(RegExp regex, String replacement) =>
      replaceAllMapped(regex, (Match m) => _javaReplacement(m as RegExpMatch, replacement));

  /// Kotlin `replaceFirst(regex, replacement)` with Java replacement syntax.
  String kotlinReplaceFirst(RegExp regex, String replacement) =>
      replaceFirstMapped(regex, (Match m) => _javaReplacement(m as RegExpMatch, replacement));

  /// Kotlin `regex.matches(input)`: the WHOLE string must match (Dart has no direct equivalent).
  bool kotlinMatches(RegExp regex) => kotlinMatchEntire(regex) != null;

  /// Kotlin `regex.matchEntire(input)`; group numbers are unchanged.
  RegExpMatch? kotlinMatchEntire(RegExp regex) => _anchored(regex).firstMatch(this);
}

bool _regionMatchesIgnoreCase(String a, int aStart, String b, int bStart, int len) {
  for (int i = 0; i < len; i++) {
    if (!KotlinChar.equalsIgnoreCase(a.codeUnitAt(aStart + i), b.codeUnitAt(bStart + i))) return false;
  }
  return true;
}

final Expando<RegExp> _anchoredCache = Expando<RegExp>('kotlinMatchEntire');

RegExp _anchored(RegExp regex) => _anchoredCache[regex] ??= RegExp(
      '^(?:${regex.pattern})\$',
      caseSensitive: regex.isCaseSensitive,
      unicode: regex.isUnicode,
      dotAll: regex.isDotAll,
    );

String _javaReplacement(RegExpMatch m, String replacement) {
  final StringBuffer out = StringBuffer();
  int i = 0;
  while (i < replacement.length) {
    final String c = replacement[i];
    if (c == r'\') {
      i++;
      if (i >= replacement.length) throw ArgumentError('character to be escaped is missing');
      out.write(replacement[i]);
      i++;
    } else if (c == r'$') {
      i++;
      if (i >= replacement.length) throw ArgumentError('Illegal group reference: group index is missing');
      if (replacement[i] == '{') {
        final int close = replacement.indexOf('}', i);
        if (close < 0) throw ArgumentError("named capturing group is missing trailing '}'");
        final String name = replacement.substring(i + 1, close);
        if (!m.groupNames.contains(name)) throw ArgumentError('No group with name {$name}');
        out.write(m.namedGroup(name) ?? '');
        i = close + 1;
      } else {
        int ref = replacement.codeUnitAt(i) - 0x30;
        if (ref < 0 || ref > 9) throw ArgumentError('Illegal group reference');
        i++;
        if (ref > m.groupCount) throw RangeError('No group $ref');
        while (i < replacement.length) {
          final int d = replacement.codeUnitAt(i) - 0x30;
          if (d < 0 || d > 9) break;
          final int next = ref * 10 + d;
          if (next > m.groupCount) break;
          ref = next;
          i++;
        }
        out.write(m.group(ref) ?? '');
      }
    } else {
      out.write(c);
      i++;
    }
  }
  return out.toString();
}

/// Java/Kotlin regex pieces that Dart spells differently. Put them inside patterns with string interpolation.
///
/// Case folding: Kotlin `Regex(p, RegexOption.IGNORE_CASE)` compiles with CASE_INSENSITIVE | UNICODE_CASE on the JVM
/// (Kotlin adds UNICODE_CASE itself). An ASCII letter in the pattern (or in `[a-z]`) then also matches 'ſ' (s), the
/// Kelvin sign (k), and 'İ'/'ı' (i), JDK 21 folds no other code point onto an ASCII letter, and a non-ASCII letter
/// folds both ways ('é'/'É'). No Dart flag reproduces that set (non-unicode `caseSensitive: false` folds none of the
/// four; `unicode: true` folds 'ſ' and the Kelvin sign but not 'İ'/'ı'), so spell the letters with [ignoreCase] and
/// [ignoreCaseLetter] and match case-sensitively. Only an inline `(?i)` without `u` is ASCII-only in Java; for that,
/// Dart `caseSensitive: false` without `unicode` and an ASCII pattern is the same. `\d` and `\w` are ASCII in both.
/// `\p{L}` needs `unicode: true` in Dart.
abstract final class JavaRegex {
  /// Kotlin `[A-Za-z]` (or `[a-z]`) under IGNORE_CASE: the ASCII letters plus 'ſ', the Kelvin sign, 'İ' and 'ı'.
  static const String ignoreCaseLetter = '[A-Za-zſKİı]';

  /// [fragment] (lower-case ASCII letters and 'é' plus regex syntax without escapes or classes: `|`, `?`, `(?:`, `)`,
  /// `-`, `'`, spaces) with each letter spelled as Kotlin IGNORE_CASE matches it: 'i' -> `[iIİı]`, 'k' -> `[kKK]`,
  /// 's' -> `[sSſ]`, 'é' -> `[éÉ]`, any other letter c -> `[cC]`. Use the result in a case-sensitive RegExp.
  static String ignoreCase(String fragment) => fragment.replaceAllMapped(RegExp('[a-zé]'), (Match m) {
        final String c = m[0]!;
        return switch (c) {
          'i' => '[iIİı]',
          'k' => '[kKK]',
          's' => '[sSſ]',
          'é' => '[éÉ]',
          _ => '[$c${c.toUpperCase()}]',
        };
      });

  /// Java `\s`: ASCII whitespace only, `[ \t\n\x0B\f\r]` (Dart's `\s` also matches U+00A0, U+2028, U+FEFF ...).
  static const String whitespace = r'[ \t\n\x0B\f\r]';

  /// Java `\S`.
  static const String nonWhitespace = r'[^ \t\n\x0B\f\r]';

  /// The chars of Java `\s`, to put inside a bigger class: Kotlin `[^\s,]` -> `'[^${JavaRegex.whitespaceChars},]'`.
  static const String whitespaceChars = r' \t\n\x0B\f\r';

  /// Kotlin `Char.isWhitespace()` as a class (for porting `Regex("...")` built on `isWhitespace`). Needs no flag.
  static const String kotlinWhitespace = '[$kotlinWhitespaceChars]';

  /// The chars of [kotlinWhitespace], for use inside a bigger class.
  static const String kotlinWhitespaceChars =
      r'\t\n\x0B\f\r\x1C-\x20   -     　';

  /// Java `$` without MULTILINE: end of input, or before ONE final line terminator (\n, \r\n, \r, U+0085, U+2028,
  /// U+2029). Dart's `$` matches only at the very end, so Java's `Regex("foo$")` finds "foo\n" and Dart's does not.
  static const String dollar = r'(?:$|(?=[\r\u0085  ]$)|(?<!\r)(?=\n$)|(?=\r\n$))';

  /// Java `.` without DOTALL: anything but \n, \r, U+0085, U+2028, U+2029 (Dart's `.` matches U+0085).
  static const String dot = r'[^\n\r\u0085  ]';

  // JDK 19+ `\b`: word chars are ASCII [A-Za-z0-9_], and a nonspacing mark (Mn) counts as a word char when it follows
  // (through more marks) a Unicode letter or digit. Dart's `\b` ignores the mark rule, so "café" differs.
  static const String _left = r'(?<=[A-Za-z0-9_]|[\p{L}\p{Nd}]\p{Mn}+)';
  static const String _notLeft = r'(?<![A-Za-z0-9_]|[\p{L}\p{Nd}]\p{Mn}+)';
  static const String _right = r'(?=[A-Za-z0-9_]|(?<=[\p{L}\p{Nd}]\p{Mn}*)\p{Mn})';
  static const String _notRight = r'(?![A-Za-z0-9_]|(?<=[\p{L}\p{Nd}]\p{Mn}*)\p{Mn})';

  /// JDK 21 `\b` exactly; the RegExp needs `unicode: true`. Plain Dart `\b` is the same unless the input can contain
  /// combining marks (NFD text): use this then.
  static const String wordBoundary = '(?:$_left$_notRight|$_notLeft$_right)';

  /// JDK 21 `\B`; needs `unicode: true`.
  static const String nonWordBoundary = '(?:$_left$_right|$_notLeft$_notRight)';
}

// =====================================================================================================================
// Numbers
// =====================================================================================================================

/// Kotlin `Long.MAX_VALUE` / `Long.MIN_VALUE` / `Int.MAX_VALUE` / `Int.MIN_VALUE`.
const int longMaxValue = 0x7FFFFFFFFFFFFFFF;
const int longMinValue = -longMaxValue - 1;
const int intMaxValue = 0x7FFFFFFF;
const int intMinValue = -0x80000000;

/// Kotlin `Double.toString()` (JDK 19+ algorithm): `100.0`, `0.001`, `1.0E7`, `1.0E-4`, `4.9E-324`, `NaN`,
/// `Infinity`. Plain for 1e-3 <= |d| < 1e7, else computerized scientific notation; integral values end in `.0`.
String kotlinDoubleToString(double d) {
  if (d.isNaN) return 'NaN';
  if (d.isInfinite) return d > 0 ? 'Infinity' : '-Infinity';
  if (d == 0) return d.isNegative ? '-0.0' : '0.0';
  final String sign = d < 0 ? '-' : '';
  final double a = d.abs();
  (String, int) parse(String exp) {
    final int e = exp.indexOf('e');
    return (exp.substring(0, e).replaceAll('.', ''), int.parse(exp.substring(e + 1)));
  }

  var (String digits, int exponent) = parse(a.toStringAsExponential());
  if (digits.length == 1) {
    // Java picks the decimal of length 1 or 2 closest to the value (Double.MIN_VALUE is 4.9E-324, not 5.0E-324).
    final String two = a.toStringAsExponential(1);
    if (double.parse(two) == a) (digits, exponent) = parse(two);
  }
  digits = digits.replaceFirst(RegExp(r'0+$'), '');
  if (digits.isEmpty) digits = '0';
  if (exponent >= -3 && exponent < 7) {
    if (exponent >= 0) {
      final String intPart = digits.length > exponent + 1 ? digits.substring(0, exponent + 1) : digits.padRight(exponent + 1, '0');
      final String frac = digits.length > exponent + 1 ? digits.substring(exponent + 1) : '0';
      return '$sign$intPart.$frac';
    }
    return '${sign}0.${'0' * (-exponent - 1)}$digits';
  }
  final String frac = digits.length > 1 ? digits.substring(1) : '0';
  return '$sign${digits[0]}.${frac}E$exponent';
}

/// Kotlin `Float.toDouble()` of a value first narrowed with `toFloat()`: rounds [d] to the nearest float32.
double toFloat32(double d) => (Float32List(1)..[0] = d)[0];

/// `BigDecimal.valueOf(value).setScale(scale, RoundingMode.HALF_UP).toPlainString()`.
///
/// `BigDecimal.valueOf` reads the SHORTEST decimal string ([kotlinDoubleToString]), so 1.005 rounds to "1.01" here
/// while Dart's `toStringAsFixed(2)` rounds the binary value to "1.00". Zero never carries a sign ("0.00", not
/// "-0.00"). Throws [ArgumentError] for NaN/Infinity (Java throws NumberFormatException) and for a negative scale.
String bigDecimalHalfUp(double value, int scale) {
  if (!value.isFinite) throw ArgumentError.value(value, 'value', 'Infinite or NaN');
  if (scale < 0) throw ArgumentError.value(scale, 'scale', 'must be >= 0');
  String s = kotlinDoubleToString(value);
  final bool negative = s.startsWith('-');
  if (negative) s = s.substring(1);
  int exp = 0;
  final int e = s.indexOf('E');
  if (e >= 0) {
    exp = int.parse(s.substring(e + 1));
    s = s.substring(0, e);
  }
  final int dot = s.indexOf('.');
  final String unscaledDigits = s.replaceAll('.', '');
  final int curScale = (dot < 0 ? 0 : s.length - dot - 1) - exp;
  BigInt unscaled = BigInt.parse(unscaledDigits);
  if (scale >= curScale) {
    unscaled *= BigInt.from(10).pow(scale - curScale);
  } else {
    final BigInt divisor = BigInt.from(10).pow(curScale - scale);
    final BigInt q = unscaled ~/ divisor;
    final BigInt r = unscaled.remainder(divisor);
    unscaled = r * BigInt.two >= divisor ? q + BigInt.one : q;
  }
  String digits = unscaled.toString();
  if (scale > 0) {
    digits = digits.padLeft(scale + 1, '0');
    digits = '${digits.substring(0, digits.length - scale)}.${digits.substring(digits.length - scale)}';
  }
  return negative && unscaled != BigInt.zero ? '-$digits' : digits;
}

/// `BigDecimal.stripTrailingZeros().toPlainString()` applied to a plain decimal string: "1.50" -> "1.5",
/// "2.00" -> "2", "0.000" -> "0", "100" -> "100".
String bigDecimalStripTrailingZeros(String plain) {
  if (!plain.contains('.')) return plain;
  String s = plain.replaceFirst(RegExp(r'0+$'), '');
  if (s.endsWith('.')) s = s.substring(0, s.length - 1);
  if (s == '-0') s = '0';
  return s;
}

/// `BigDecimal.valueOf(value).setScale(scale, RoundingMode.HALF_UP).toDouble()`.
double bigDecimalHalfUpToDouble(double value, int scale) => double.parse(bigDecimalHalfUp(value, scale));

int _doubleBits(double d) => (ByteData(8)..setFloat64(0, d)).getInt64(0);

/// Java `Math.round(double)`: floor(x + 1/2) computed exactly, so ties go toward +infinity (-2.5 -> -2; Dart's
/// `round()` gives -3) and 0.49999999999999994 -> 0. NaN -> 0; clamps to the Long range.
int javaMathRound(double a) {
  final int bits = _doubleBits(a);
  final int biasedExp = (bits & 0x7FF0000000000000) >> 52;
  final int shift = (53 - 2 + 1023) - biasedExp;
  if ((shift & -64) == 0) {
    int r = (bits & 0x000FFFFFFFFFFFFF) | 0x0010000000000000;
    if (bits < 0) r = -r;
    return ((r >> shift) + 1) >> 1;
  }
  return kotlinDoubleToLong(a);
}

/// Kotlin `Double.roundToLong()`: [javaMathRound], but NaN throws (IllegalArgumentException in Kotlin).
int kotlinRoundToLong(double a) {
  if (a.isNaN) throw ArgumentError('Cannot round NaN value.');
  return javaMathRound(a);
}

/// Kotlin `Double.roundToInt()`: NaN throws; clamps to the Int range; ties toward +infinity.
int kotlinRoundToInt(double a) {
  if (a.isNaN) throw ArgumentError('Cannot round NaN value.');
  if (a > intMaxValue) return intMaxValue;
  if (a < intMinValue) return intMinValue;
  return javaMathRound(a);
}

/// Kotlin `Double.toLong()`: truncates; NaN -> 0; clamps (Dart's `toInt()` throws on NaN and infinity).
int kotlinDoubleToLong(double a) {
  if (a.isNaN) return 0;
  if (a >= 9223372036854775807.0) return longMaxValue;
  if (a <= -9223372036854775808.0) return longMinValue;
  return a.toInt();
}

/// Kotlin `Double.toInt()`: truncates; NaN -> 0; clamps to the Int range.
int kotlinDoubleToInt(double a) {
  if (a.isNaN) return 0;
  if (a >= intMaxValue) return intMaxValue;
  if (a <= intMinValue) return intMinValue;
  return a.toInt();
}

/// Kotlin `String.toLongOrNull()` (radix 10): an optional '+' or '-', then one or more decimal digits, in the Long
/// range, else null. Like Kotlin (`Character.digit`) it reads any Unicode decimal digit ('١', '３'), and unlike Dart's
/// `int.tryParse` it refuses surrounding whitespace and "0x" prefixes.
int? kotlinToLongOrNull(String s) => _kotlinParseDecimal(s, longMinValue, -longMaxValue);

/// Kotlin `String.toIntOrNull()` (radix 10): as [kotlinToLongOrNull], in the Int range.
int? kotlinToIntOrNull(String s) => _kotlinParseDecimal(s, intMinValue, -intMaxValue);

/// Kotlin `String.toDoubleOrNull()` (JVM): Java's `Double.valueOf` grammar, screened first so nothing throws.
/// Leading and trailing chars up to U+0020 are ignored; then an optional sign and `NaN`, `Infinity`, a decimal
/// (`1`, `1.`, `.5`, `1e-3`) or a hex float (`0x1.8p1`), with an optional `f`/`F`/`d`/`D` suffix. Digits are ASCII
/// only. Added for the :importer port (Recipe Keeper ratings go through it).
double? kotlinToDoubleOrNull(String s) {
  final RegExpMatch? m = _javaFloat.firstMatch(s);
  if (m == null) return null;
  final bool negative = m.group(1) == '-';
  final String body = m.group(2)!;
  double value;
  if (body == 'NaN') {
    value = double.nan;
  } else if (body == 'Infinity') {
    value = double.infinity;
  } else if (m.group(3) != null) {
    if (m.group(3)!.isEmpty && (m.group(4) ?? '').isEmpty) return null;
    final String e = m.group(5)!;
    value = _hexFloat(m.group(3)!, m.group(4) ?? '', int.tryParse(e) ?? (e.startsWith('-') ? -100000 : 100000));
  } else {
    String d = body;
    if (d.startsWith('.')) d = '0$d';
    d = d.replaceFirst(RegExp(r'\.(?=[eE]|$)'), '');
    value = double.parse(d);
  }
  return negative ? -value : value;
}

final RegExp _javaFloat = RegExp(r'^[\x00-\x20]*([+-]?)(NaN|Infinity|'
    r'(?:(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)|'
    r'0[xX]([0-9a-fA-F]*)\.?([0-9a-fA-F]*)[pP]([+-]?\d+))[fFdD]?[\x00-\x20]*$');

double _hexFloat(String whole, String fraction, int exponent) {
  final BigInt mantissa = BigInt.parse('${whole.isEmpty ? '0' : whole}$fraction', radix: 16);
  if (mantissa == BigInt.zero) return 0.0;
  // One rounding in toDouble for mantissas up to 53 bits (every hex float a person writes); then exact powers of two
  // in steps, so nothing underflows early.
  double value = mantissa.toDouble();
  int exp = exponent - 4 * fraction.length;
  while (exp > 0 && value.isFinite) {
    final int step = exp > 512 ? 512 : exp;
    value *= math.pow(2, step).toDouble();
    exp -= step;
  }
  while (exp < 0 && value != 0) {
    final int step = exp < -512 ? 512 : -exp;
    value /= math.pow(2, step).toDouble();
    exp += step;
  }
  return value;
}

// The stdlib's toLongOrNull/toIntOrNull: accumulates negatively, as Kotlin does, so the MIN_VALUE of the range parses.
int? _kotlinParseDecimal(String s, int negativeLimit, int positiveLimit) {
  if (s.isEmpty) return null;
  int start = 0;
  bool negative = false;
  int limit = positiveLimit;
  final int first = s.codeUnitAt(0);
  if (first < 0x30) {
    if (s.length == 1) return null;
    start = 1;
    if (first == 0x2D) {
      negative = true;
      limit = negativeLimit;
    } else if (first != 0x2B) {
      return null;
    }
  }
  final int limitBeforeMul = limit ~/ 10;
  int result = 0;
  for (int i = start; i < s.length; i++) {
    final int digit = _decimalDigit(s.codeUnitAt(i));
    if (digit < 0) return null;
    if (result < limitBeforeMul) return null;
    result *= 10;
    if (result < limit + digit) return null;
    result -= digit;
  }
  return negative ? result : -result;
}

/// Java `Character.digit(c, 10)` for a UTF-16 code unit: 0..9 for a Unicode decimal digit (Nd), else -1. Every Nd
/// block is ten consecutive code points from zero to nine.
int _decimalDigit(int c) {
  if (c >= 0x30 && c <= 0x39) return c - 0x30;
  if (c < 0x80 || !KotlinChar.isDigit(c)) return -1;
  int zero = c;
  while (zero > 0 && KotlinChar.isDigit(zero - 1)) {
    zero--;
  }
  return (c - zero) % 10;
}

/// Kotlin `Int` arithmetic wraps at 32 bits: `toInt32(a + b)` where Kotlin relies on overflow.
int toInt32(int value) => value.toSigned(32);

/// Kotlin `abs(Int)` / `Math.abs(int)`: `abs(Int.MIN_VALUE)` stays negative.
int javaAbsInt(int value) {
  final int v = value.toSigned(32);
  return v < 0 ? (-v).toSigned(32) : v;
}

/// Equality the way a Kotlin data class compares Double properties (`Double.compare`): NaN equals NaN, and 0.0 does
/// NOT equal -0.0 (Dart's `==` says the opposite for both).
bool kotlinDoubleEquals(double? a, double? b) {
  if (a == null || b == null) return a == null && b == null;
  return a.compareTo(b) == 0;
}

/// Kotlin `coerceIn` / `coerceAtLeast` / `coerceAtMost` for doubles: plain comparisons, so NaN stays NaN and -0.0
/// stays -0.0 (Dart's `clamp(0.0, 1.0)` turns NaN into 1.0 and -0.0 into 0.0).
extension KotlinDouble on double {
  double coerceIn(double minimumValue, double maximumValue) {
    if (minimumValue > maximumValue) {
      throw ArgumentError('Cannot coerce value to an empty range: maximum $maximumValue is less than minimum $minimumValue.');
    }
    if (this < minimumValue) return minimumValue;
    if (this > maximumValue) return maximumValue;
    return this;
  }

  double coerceAtLeast(double minimumValue) => this < minimumValue ? minimumValue : this;

  double coerceAtMost(double maximumValue) => this > maximumValue ? maximumValue : this;
}

/// Kotlin `coerceIn` / `coerceAtLeast` / `coerceAtMost` for Int and Long.
extension KotlinInt on int {
  int coerceIn(int minimumValue, int maximumValue) {
    if (minimumValue > maximumValue) {
      throw ArgumentError('Cannot coerce value to an empty range: maximum $maximumValue is less than minimum $minimumValue.');
    }
    if (this < minimumValue) return minimumValue;
    if (this > maximumValue) return maximumValue;
    return this;
  }

  int coerceAtLeast(int minimumValue) => this < minimumValue ? minimumValue : this;

  int coerceAtMost(int maximumValue) => this > maximumValue ? maximumValue : this;
}

// =====================================================================================================================
// Hashing, normalization, URL encoding
// =====================================================================================================================

/// Java `String.hashCode()`: `s[0]*31^(n-1) + ... + s[n-1]` over UTF-16 code units, wrapping at 32 bits.
/// `javaStringHash('hello') == 99162322`. Stable across runs (Dart's `hashCode` is not).
int javaStringHash(String s) {
  int h = 0;
  for (int i = 0; i < s.length; i++) {
    h = (31 * h + s.codeUnitAt(i)).toSigned(32);
  }
  return h;
}

/// `java.text.Normalizer.normalize(s, Normalizer.Form.NFD)` (package unorm_dart, Unicode 18 data; JDK 21 has 15).
String normalizeNfd(String s) => unorm.nfd(s);

/// `java.text.Normalizer.normalize(s, Normalizer.Form.NFC)`.
String normalizeNfc(String s) => unorm.nfc(s);

/// `java.text.Normalizer.normalize(s, Normalizer.Form.NFKC)`. Added for the :importer port (the OkHttp host
/// mapping approximation in lib/importer/http_url.dart).
String normalizeNfkc(String s) => unorm.nfkc(s);

/// `java.net.URLEncoder.encode(s, Charsets.UTF_8)`: form encoding. Keeps `A-Z a-z 0-9 . - * _`, turns a space into
/// `+`, and percent-encodes every other UTF-8 byte in upper-case hex (so `~ ! ' ( )` are encoded, unlike Dart's
/// `Uri.encodeQueryComponent`). An unpaired surrogate is encoded as `?` (`%3F`), as Java does.
String javaUrlEncode(String s) {
  final StringBuffer out = StringBuffer();
  final String safe = s.replaceAllMapped(RegExp(r'[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]'), (_) => '?');
  for (final int b in utf8.encode(safe)) {
    final bool keep = (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x2E || b == 0x2D || b == 0x2A || b == 0x5F;
    if (keep) {
      out.writeCharCode(b);
    } else if (b == 0x20) {
      out.write('+');
    } else {
      out.write('%${b.toRadixString(16).toUpperCase().padLeft(2, '0')}');
    }
  }
  return out.toString();
}

// =====================================================================================================================
// Dates (java.time.LocalDate without time zones: always via DateTime.utc, so DST never shifts a day)
// =====================================================================================================================

/// `LocalDate.of(year, month, day).toEpochDay()`.
int epochDayOf(int year, int month, int day) => DateTime.utc(year, month, day).millisecondsSinceEpoch ~/ 86400000;

/// The UTC midnight `DateTime` of `LocalDate.ofEpochDay(epochDay)`.
DateTime dateOfEpochDay(int epochDay) => DateTime.utc(1970, 1, 1 + epochDay);

/// `java.time.DayOfWeek`; [value] is ISO (Monday = 1 .. Sunday = 7), the same numbering as `DateTime.weekday`.
enum DayOfWeek {
  monday('MONDAY', 'Mon', 'Monday'),
  tuesday('TUESDAY', 'Tue', 'Tuesday'),
  wednesday('WEDNESDAY', 'Wed', 'Wednesday'),
  thursday('THURSDAY', 'Thu', 'Thursday'),
  friday('FRIDAY', 'Fri', 'Friday'),
  saturday('SATURDAY', 'Sat', 'Saturday'),
  sunday('SUNDAY', 'Sun', 'Sunday');

  const DayOfWeek(this.wire, this.shortName, this.fullName);

  /// The Java enum name.
  final String wire;

  /// `getDisplayName(TextStyle.SHORT, Locale.US)`.
  final String shortName;

  /// `getDisplayName(TextStyle.FULL, Locale.US)`.
  final String fullName;

  /// ISO number, Monday = 1.
  int get value => index + 1;

  static DayOfWeek of(int value) {
    RangeError.checkValueInInterval(value, 1, 7, 'value');
    return DayOfWeek.values[value - 1];
  }

  @override
  String toString() => wire;
}

/// `java.time.LocalDate`: a calendar date with no time zone.
@immutable
final class LocalDate implements Comparable<LocalDate> {
  const LocalDate._(this.year, this.month, this.dayOfMonth);

  /// `LocalDate.of(year, month, dayOfMonth)`; throws [ArgumentError] for a date that does not exist (Feb 30).
  factory LocalDate.of(int year, int month, int dayOfMonth) {
    final DateTime d = DateTime.utc(year, month, dayOfMonth);
    if (month < 1 || month > 12 || d.year != year || d.month != month || d.day != dayOfMonth) {
      throw ArgumentError('Invalid date $year-$month-$dayOfMonth');
    }
    return LocalDate._(year, month, dayOfMonth);
  }

  /// `LocalDate.ofEpochDay(epochDay)`.
  factory LocalDate.ofEpochDay(int epochDay) {
    final DateTime d = dateOfEpochDay(epochDay);
    return LocalDate._(d.year, d.month, d.day);
  }

  /// The calendar date shown by [dateTime] in its own zone (local or UTC).
  factory LocalDate.fromDateTime(DateTime dateTime) => LocalDate._(dateTime.year, dateTime.month, dateTime.day);

  /// `LocalDate.now()` in the device's zone.
  factory LocalDate.now() => LocalDate.fromDateTime(DateTime.now());

  /// `LocalDate.parse("2026-11-24")` (ISO yyyy-MM-dd, as [toString] writes it).
  factory LocalDate.parse(String text) {
    final RegExpMatch? m = RegExp(r'^([+-]?\d{4,})-(\d{2})-(\d{2})$').firstMatch(text);
    if (m == null) throw FormatException('Text could not be parsed as a LocalDate', text);
    return LocalDate.of(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!));
  }

  final int year;

  /// 1..12.
  final int month;
  final int dayOfMonth;

  DateTime get _utc => DateTime.utc(year, month, dayOfMonth);

  /// `toEpochDay()`: days since 1970-01-01.
  int toEpochDay() => _utc.millisecondsSinceEpoch ~/ 86400000;

  DayOfWeek get dayOfWeek => DayOfWeek.of(_utc.weekday);

  int get dayOfYear => toEpochDay() - epochDayOf(year, 1, 1) + 1;

  int get lengthOfMonth => DateTime.utc(year, month + 1, 0).day;

  /// `getMonth().getDisplayName(TextStyle.SHORT, Locale.US)`: Jan .. Dec.
  String get monthShortName =>
      const <String>['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][month - 1];

  LocalDate plusDays(int days) => LocalDate.ofEpochDay(toEpochDay() + days);

  LocalDate minusDays(int days) => LocalDate.ofEpochDay(toEpochDay() - days);

  bool isBefore(LocalDate other) => compareTo(other) < 0;

  bool isAfter(LocalDate other) => compareTo(other) > 0;

  /// A UTC midnight `DateTime` for this date.
  DateTime toDateTimeUtc() => _utc;

  @override
  int compareTo(LocalDate other) {
    if (year != other.year) return year.compareTo(other.year);
    if (month != other.month) return month.compareTo(other.month);
    return dayOfMonth.compareTo(other.dayOfMonth);
  }

  @override
  bool operator ==(Object other) =>
      other is LocalDate && other.year == year && other.month == month && other.dayOfMonth == dayOfMonth;

  @override
  int get hashCode => Object.hash(year, month, dayOfMonth);

  /// ISO yyyy-MM-dd exactly as Java prints it ("0001-01-01", "-0001-01-01", "+10000-01-01").
  @override
  String toString() {
    final int absYear = year.abs();
    final String y;
    if (absYear < 1000) {
      y = '${year < 0 ? '-' : ''}${absYear.toString().padLeft(4, '0')}';
    } else {
      y = year > 9999 ? '+$year' : '$year';
    }
    return '$y-${month.toString().padLeft(2, '0')}-${dayOfMonth.toString().padLeft(2, '0')}';
  }
}

// =====================================================================================================================
// java.time beyond LocalDate: LocalTime, LocalDateTime, ZoneId, ZonedDateTime (ported for mealtrain's reminders).
// Whole seconds only (no nanos). All arithmetic is on epoch seconds and LocalDate, so DST never moves a date. There is
// no IANA database: ZoneId.systemDefault() reads the device zone through Dart's local DateTime, ZoneId.utc and
// ZoneId.ofOffsetSeconds are fixed, and ZoneId.posix builds a zone from a POSIX TZ rule.
// =====================================================================================================================

/// `java.time.LocalTime` to the second.
@immutable
final class LocalTime implements Comparable<LocalTime> {
  const LocalTime._(this.hour, this.minute, this.second);

  /// `LocalTime.of(hour, minute[, second])`; throws [RangeError] outside 0..23 / 0..59 / 0..59 (Java throws
  /// DateTimeException).
  factory LocalTime.of(int hour, int minute, [int second = 0]) {
    RangeError.checkValueInInterval(hour, 0, 23, 'hour');
    RangeError.checkValueInInterval(minute, 0, 59, 'minute');
    RangeError.checkValueInInterval(second, 0, 59, 'second');
    return LocalTime._(hour, minute, second);
  }

  /// `LocalTime.ofSecondOfDay(secondOfDay)`.
  factory LocalTime.ofSecondOfDay(int secondOfDay) {
    RangeError.checkValueInInterval(secondOfDay, 0, 86399, 'secondOfDay');
    return LocalTime._(secondOfDay ~/ 3600, secondOfDay ~/ 60 % 60, secondOfDay % 60);
  }

  final int hour;
  final int minute;
  final int second;

  int toSecondOfDay() => hour * 3600 + minute * 60 + second;

  @override
  int compareTo(LocalTime other) => toSecondOfDay().compareTo(other.toSecondOfDay());

  @override
  bool operator ==(Object other) =>
      other is LocalTime && other.hour == hour && other.minute == minute && other.second == second;

  @override
  int get hashCode => toSecondOfDay();

  /// Java's format: `18:00`, or `07:05:03` when the seconds are not zero.
  @override
  String toString() {
    String two(int v) => v.toString().padLeft(2, '0');
    return second == 0 ? '${two(hour)}:${two(minute)}' : '${two(hour)}:${two(minute)}:${two(second)}';
  }
}

/// `java.time.LocalDateTime` to the second.
@immutable
final class LocalDateTime implements Comparable<LocalDateTime> {
  const LocalDateTime._(this.date, this.time);

  /// `LocalDateTime.of(year, month, dayOfMonth, hour, minute[, second])`.
  factory LocalDateTime.of(int year, int month, int dayOfMonth, int hour, int minute, [int second = 0]) =>
      LocalDateTime._(LocalDate.of(year, month, dayOfMonth), LocalTime.of(hour, minute, second));

  /// `LocalDateTime.of(date, time)`.
  factory LocalDateTime.ofDateAndTime(LocalDate date, LocalTime time) => LocalDateTime._(date, time);

  /// `LocalDateTime.ofEpochSecond(epochSecond, 0, offset)`.
  factory LocalDateTime.ofEpochSecond(int epochSecond, int offsetSeconds) {
    final int local = epochSecond + offsetSeconds;
    final int secondOfDay = local % 86400; // Dart % is never negative for a positive divisor (floorMod)
    return LocalDateTime._(LocalDate.ofEpochDay((local - secondOfDay) ~/ 86400), LocalTime.ofSecondOfDay(secondOfDay));
  }

  final LocalDate date;
  final LocalTime time;

  int get year => date.year;
  int get month => date.month;
  int get dayOfMonth => date.dayOfMonth;
  int get hour => time.hour;
  int get minute => time.minute;
  int get second => time.second;

  LocalDate toLocalDate() => date;
  LocalTime toLocalTime() => time;

  /// `toEpochSecond(offset)`.
  int toEpochSecond(int offsetSeconds) => date.toEpochDay() * 86400 + time.toSecondOfDay() - offsetSeconds;

  LocalDateTime plusSeconds(int seconds) => LocalDateTime.ofEpochSecond(toEpochSecond(0) + seconds, 0);

  /// `atZone(zone)`: [ZonedDateTime.ofLocal].
  ZonedDateTime atZone(ZoneId zone) => ZonedDateTime.ofLocal(this, zone);

  @override
  int compareTo(LocalDateTime other) {
    final int c = date.compareTo(other.date);
    return c != 0 ? c : time.compareTo(other.time);
  }

  @override
  bool operator ==(Object other) => other is LocalDateTime && other.date == date && other.time == time;

  @override
  int get hashCode => Object.hash(date, time);

  /// `2026-03-03T18:00`.
  @override
  String toString() => '${date}T$time';
}

/// `java.time.ZoneId`: what [ZonedDateTime] needs, which is the offset in force at an instant. There is no IANA
/// database here (no `ZoneId.of("America/New_York")`): use [systemDefault] for the device's zone, [utc],
/// [ofOffsetSeconds], or [posix] with the zone's POSIX TZ rule.
abstract class ZoneId {
  const ZoneId();

  /// Java `getId()`.
  String get id;

  /// Offset from UTC, in seconds, in force at [epochSecond] (Java `getRules().getOffset(instant)`).
  int offsetSecondsAt(int epochSecond);

  /// True for a fixed `ZoneOffset`, which Java prints without a `[zone]` suffix.
  bool get isOffset => false;

  /// Java `ZoneId.of("UTC")`: a region whose offset is always zero (a ZonedDateTime prints as `...Z[UTC]`).
  static const ZoneId utc = _FixedZone('UTC', 0, isOffset: false);

  /// Java `ZoneOffset.ofTotalSeconds(totalSeconds)`, at most 18 hours either way; prints as `Z`, `+05:30`, `-04:00`.
  static ZoneId ofOffsetSeconds(int totalSeconds) {
    RangeError.checkValueInInterval(totalSeconds, -_maxOffset, _maxOffset, 'totalSeconds');
    return _FixedZone(offsetIdOf(totalSeconds), totalSeconds, isOffset: true);
  }

  /// Java `ZoneId.systemDefault()`: the device's zone, read through Dart's local `DateTime` (so the operating
  /// system's time-zone database decides DST). Its [id] is `SYSTEM`: Dart cannot name the IANA zone.
  static ZoneId systemDefault() => const _SystemZone();

  /// A zone from a POSIX TZ rule (the footer tzdata itself uses for every year after its last listed transition), for
  /// example `posix('America/New_York', 'EST5EDT,M3.2.0,M11.1.0')`. Correct only for years in which that rule is the
  /// zone's real rule. Throws [FormatException] for a rule it cannot read.
  static ZoneId posix(String id, String rule) => PosixZone(id, rule);

  /// Java `ZoneOffset.getId()`: `Z`, `+05:30`, `-04:00`, `+05:30:15`.
  static String offsetIdOf(int totalSeconds) {
    if (totalSeconds == 0) return 'Z';
    final int abs = totalSeconds.abs();
    String two(int v) => v.toString().padLeft(2, '0');
    final String hm = '${totalSeconds < 0 ? '-' : '+'}${two(abs ~/ 3600)}:${two(abs ~/ 60 % 60)}';
    return abs % 60 == 0 ? hm : '$hm:${two(abs % 60)}';
  }

  @override
  String toString() => id;
}

/// Java's limit on a zone offset: 18 hours.
const int _maxOffset = 18 * 3600;

final class _FixedZone extends ZoneId {
  const _FixedZone(this.id, this._seconds, {required this.isOffset});

  @override
  final String id;
  final int _seconds;
  @override
  final bool isOffset;

  @override
  int offsetSecondsAt(int epochSecond) => _seconds;

  @override
  bool operator ==(Object other) =>
      other is _FixedZone && other.id == id && other._seconds == _seconds && other.isOffset == isOffset;

  @override
  int get hashCode => Object.hash(id, _seconds, isOffset);
}

final class _SystemZone extends ZoneId {
  const _SystemZone();

  @override
  String get id => 'SYSTEM';

  @override
  int offsetSecondsAt(int epochSecond) =>
      DateTime.fromMillisecondsSinceEpoch(epochSecond * 1000).timeZoneOffset.inSeconds;

  @override
  bool operator ==(Object other) => other is _SystemZone;

  @override
  int get hashCode => 0x535953;
}

/// A zone defined by a POSIX TZ rule: `std offset [dst [offset] , start[/time] , end[/time]]`, where a name is three
/// or more letters or `<...>`, an offset is `[+-]hh[:mm[:ss]]` west of Greenwich (so `EST5` is UTC-5), the DST
/// offset defaults to one hour ahead of standard time, and a date is `Mm.w.d` (week 5 = last), `Jn` (1..365, never
/// counting Feb 29) or `n` (0..365). Times default to 02:00 and may be negative or past 24 hours (tzdata's
/// extension), the start in standard time and the end in daylight time. Southern-hemisphere rules (start after end)
/// and negative DST (Europe/Dublin's `IST-1GMT0,M10.5.0,M3.5.0/1`) work.
@immutable
final class PosixZone extends ZoneId {
  const PosixZone._(this.id, this.rule, this._std, this._dst, this._start, this._end);

  factory PosixZone(String id, String rule) {
    final _PosixReader r = _PosixReader(rule);
    r.name();
    final int std = -r.offset();
    if (r.atEnd) return PosixZone._(id, rule, std, null, null, null);
    r.name();
    final int dst = !r.atEnd && r.peek != ',' ? -r.offset() : std + 3600;
    if (r.atEnd) throw FormatException('POSIX TZ rule has a daylight name but no start and end rules', rule);
    r.expect(',');
    final _PosixDate start = r.date();
    r.expect(',');
    final _PosixDate end = r.date();
    if (!r.atEnd) throw FormatException('Unexpected text in POSIX TZ rule', rule, r.pos);
    return PosixZone._(id, rule, std, dst, start, end);
  }

  @override
  final String id;

  /// The POSIX TZ text this zone was built from.
  final String rule;
  final int _std;
  final int? _dst;
  final _PosixDate? _start;
  final _PosixDate? _end;

  @override
  int offsetSecondsAt(int epochSecond) {
    final int? dst = _dst;
    if (dst == null) return _std;
    final int local = epochSecond + _std;
    final int year = LocalDate.ofEpochDay((local - local % 86400) ~/ 86400).year;
    // The latest transition at or before the instant decides; three years cover rules whose times run past midnight.
    // A start and an end at the same instant (an all-year-DST rule such as "0/0,J365/25") resolve to daylight time.
    int? lastAt;
    int offset = _std;
    for (int y = year - 1; y <= year + 1; y++) {
      final int off = _end!.localSeconds(y) - dst; // back to standard time; the end time is daylight wall time
      if (off <= epochSecond && (lastAt == null || off > lastAt)) {
        lastAt = off;
        offset = _std;
      }
      final int on = _start!.localSeconds(y) - _std; // into daylight time; the start time is standard wall time
      if (on <= epochSecond && (lastAt == null || on >= lastAt)) {
        lastAt = on;
        offset = dst;
      }
    }
    return offset;
  }

  @override
  bool operator ==(Object other) => other is PosixZone && other.id == id && other.rule == rule;

  @override
  int get hashCode => Object.hash(id, rule);
}

final class _PosixDate {
  const _PosixDate(this.kind, this.a, this.b, this.c, this.time);

  /// 'M' (month a, week b, weekday c with 0 = Sunday), 'J' (day a in 1..365, no Feb 29) or 'n' (day a in 0..365).
  final String kind;
  final int a;
  final int b;
  final int c;

  /// Seconds after local midnight (may be negative or past a day).
  final int time;

  int localSeconds(int year) => _epochDay(year) * 86400 + time;

  int _epochDay(int year) {
    final int jan1 = epochDayOf(year, 1, 1);
    switch (kind) {
      case 'J':
        final bool leap = LocalDate.of(year, 2, 1).lengthOfMonth == 29;
        return jan1 + a - 1 + (leap && a >= 60 ? 1 : 0);
      case 'n':
        return jan1 + a;
      default:
        final int first = epochDayOf(year, a, 1);
        final int firstWeekday = DateTime.utc(year, a, 1).weekday % 7; // 0 = Sunday
        int day = (c - firstWeekday + 7) % 7 + (b - 1) * 7;
        final int length = LocalDate.of(year, a, 1).lengthOfMonth;
        while (day >= length) {
          day -= 7;
        }
        return first + day;
    }
  }
}

final class _PosixReader {
  _PosixReader(this.text);

  final String text;
  int pos = 0;

  bool get atEnd => pos >= text.length;

  String get peek => text[pos];

  Never _fail(String what) => throw FormatException('Bad POSIX TZ rule: $what', text, pos);

  void expect(String ch) {
    if (atEnd || text[pos] != ch) _fail("expected '$ch'");
    pos++;
  }

  void name() {
    if (!atEnd && peek == '<') {
      final int close = text.indexOf('>', pos);
      if (close < 0 || close - pos - 1 < 3) _fail('bad quoted name');
      pos = close + 1;
      return;
    }
    final int start = pos;
    while (!atEnd && ((text.codeUnitAt(pos) | 0x20) >= 0x61 && (text.codeUnitAt(pos) | 0x20) <= 0x7A)) {
      pos++; // ASCII letters only
    }
    if (pos - start < 3) _fail('a zone name needs at least three letters');
  }

  int _number(int maxValue) {
    final int start = pos;
    while (!atEnd && pos - start < 3 && '0123456789'.contains(peek)) {
      pos++;
    }
    if (pos == start) _fail('expected a number');
    final int v = int.parse(text.substring(start, pos));
    if (v > maxValue) _fail('number out of range');
    return v;
  }

  int _clock(int maxHours) {
    int sign = 1;
    if (!atEnd && (peek == '+' || peek == '-')) {
      if (peek == '-') sign = -1;
      pos++;
    }
    int seconds = _number(maxHours) * 3600;
    if (!atEnd && peek == ':') {
      pos++;
      seconds += _number(59) * 60;
      if (!atEnd && peek == ':') {
        pos++;
        seconds += _number(59);
      }
    }
    return sign * seconds;
  }

  /// A UTC offset in POSIX sign (positive = west), up to 24 hours.
  int offset() => _clock(24);

  _PosixDate date() {
    final _PosixDate d;
    if (!atEnd && peek == 'M') {
      pos++;
      final int month = _number(12);
      expect('.');
      final int week = _number(5);
      expect('.');
      final int weekday = _number(6);
      if (month < 1 || week < 1) _fail('bad M rule');
      d = _PosixDate('M', month, week, weekday, 7200);
    } else if (!atEnd && peek == 'J') {
      pos++;
      final int n = _number(365);
      if (n < 1) _fail('bad J rule');
      d = _PosixDate('J', n, 0, 0, 7200);
    } else {
      d = _PosixDate('n', _number(365), 0, 0, 7200);
    }
    if (!atEnd && peek == '/') {
      pos++;
      return _PosixDate(d.kind, d.a, d.b, d.c, _clock(167));
    }
    return d;
  }
}

/// `java.time.ZonedDateTime` to the second: a local date-time, the offset in force, and the zone.
@immutable
final class ZonedDateTime {
  const ZonedDateTime._(this._dateTime, this.offsetSeconds, this.zone);

  /// `ZonedDateTime.of(date, time, zone)`: [ofLocal].
  factory ZonedDateTime.of(LocalDate date, LocalTime time, ZoneId zone) =>
      ZonedDateTime.ofLocal(LocalDateTime.ofDateAndTime(date, time), zone);

  /// `ZonedDateTime.of(localDateTime, zone)` with Java's resolution: a time that occurs once takes its offset; a
  /// time repeated when the clocks go back takes the EARLIER offset (the one before the transition); a time skipped
  /// when the clocks go forward moves later by the length of the gap and takes the offset after it (02:30 on the US
  /// spring-forward day becomes 03:30 daylight time). Assumes at most one transition within 36 hours, which holds
  /// for every rule [PosixZone] reads and for real zones in practice.
  factory ZonedDateTime.ofLocal(LocalDateTime local, ZoneId zone) {
    final int l = local.toEpochSecond(0);
    final int before = zone.offsetSecondsAt(l - _maxOffset - 1);
    final int after = zone.offsetSecondsAt(l + _maxOffset);
    if (before == after) return ZonedDateTime._(local, before, zone);
    if (zone.offsetSecondsAt(l - before) == before) return ZonedDateTime._(local, before, zone);
    if (zone.offsetSecondsAt(l - after) == after) return ZonedDateTime._(local, after, zone);
    return ZonedDateTime._(local.plusSeconds(after - before), after, zone);
  }

  final LocalDateTime _dateTime;

  /// Java `getOffset().getTotalSeconds()`.
  final int offsetSeconds;

  /// Java `getZone()`.
  final ZoneId zone;

  LocalDateTime toLocalDateTime() => _dateTime;
  LocalDate toLocalDate() => _dateTime.date;
  LocalTime toLocalTime() => _dateTime.time;
  int get year => _dateTime.year;
  int get month => _dateTime.month;
  int get dayOfMonth => _dateTime.dayOfMonth;
  DayOfWeek get dayOfWeek => _dateTime.date.dayOfWeek;
  int get hour => _dateTime.hour;
  int get minute => _dateTime.minute;
  int get second => _dateTime.second;

  /// Java `getOffset().getId()`.
  String get offsetId => ZoneId.offsetIdOf(offsetSeconds);

  /// Java `toEpochSecond()`.
  int toEpochSecond() => _dateTime.toEpochSecond(offsetSeconds);

  /// Java `toInstant().toEpochMilli()`.
  int toEpochMilli() => toEpochSecond() * 1000;

  /// Java `equals`: the same local date-time, offset and zone.
  @override
  bool operator ==(Object other) =>
      other is ZonedDateTime && other._dateTime == _dateTime && other.offsetSeconds == offsetSeconds && other.zone == zone;

  @override
  int get hashCode => Object.hash(_dateTime, offsetSeconds, zone);

  /// Java's format: `2026-03-03T18:00-05:00[America/New_York]`; a fixed-offset zone has no `[...]`.
  @override
  String toString() => '$_dateTime$offsetId${zone.isOffset ? '' : '[${zone.id}]'}';
}

// =====================================================================================================================
// kotlin.random.Random
// =====================================================================================================================

/// `kotlin.random.Random`. `KotlinRandom(seed)` is `Random(seed: Int)`: a port of the stdlib's XorWowRandom
/// (Marsaglia xorwow, the 64 discarded warm-up values, and the stdlib's `nextInt(from, until)`, `nextDouble`,
/// `nextLong`, `nextBoolean` built on `nextBits`), so a seeded Dart run should draw the same numbers as Kotlin.
///
/// Verified 2026-11-24 against kotlin-stdlib 2.4.21 on JDK 21: 400 seeds (320 Int including 0, ±1, 42, Int.MIN/MAX;
/// 80 Long including Long.MIN/MAX and 1L shl 32) x 50 draws of nextInt(), nextInt(until) over 24 bounds,
/// nextInt(from, until) over 15 ranges (the Int.MIN_VALUE and rejection paths), nextLong, nextDouble (bit-exact),
/// nextBoolean, nextBits(0..32), an interleaved mix, shuffled() and invite draws: 340,000 values, 0 mismatches.
/// Re-run: tools/parity/port-harnesses/random/ (RandomSweep.kt + random_cmp.dart). Also pinned by
/// kotlin_compat_test.dart, week_fill_test.dart and groups_test.dart.
abstract class KotlinRandom {
  /// For subclasses (a test fake, say): implement [nextBits]; everything else is built on it, as in Kotlin.
  KotlinRandom.base();

  /// Kotlin `Random(seed: Int)`. For a Kotlin `Random(seed: Long)` (WelcomeScreen uses one) call [KotlinRandom.ofLong]:
  /// this factory would silently keep only the low 32 bits.
  factory KotlinRandom(int seed) {
    assert(seed == seed.toSigned(32), 'use KotlinRandom.ofLong for a Long seed');
    final int s = seed.toSigned(32);
    return XorWowRandom._seeded(s, s >> 31);
  }

  /// Kotlin `Random(seed: Long)`.
  factory KotlinRandom.ofLong(int seed) => XorWowRandom._seeded(seed.toSigned(32), (seed >> 32).toSigned(32));

  /// Kotlin `Random.Default` (not reproducible, like Kotlin's).
  static final KotlinRandom defaultRandom = _DartBackedRandom(math.Random());

  /// Security review (1.0.38): a cryptographically secure source, for anything that is a secret (invite codes, ids
  /// that act as one). Dart's plain Random() is not meant for secrets.
  static final KotlinRandom secureRandom = _DartBackedRandom(math.Random.secure());

  /// `nextBits(bitCount)`: [bitCount] (0..32) random bits as a non-negative int (signed when bitCount is 32).
  int nextBits(int bitCount);

  int _nextInt32() => nextBits(32);

  /// `nextInt()`, `nextInt(until)` or `nextInt(from, until)`, as in Kotlin: `nextInt(10)` is 0..9.
  int nextInt([int? fromOrUntil, int? until]) {
    if (fromOrUntil == null) return _nextInt32();
    if (until == null) return _nextIntRange(0, fromOrUntil);
    return _nextIntRange(fromOrUntil, until);
  }

  int _nextIntRange(int from, int until) {
    if (until <= from) throw ArgumentError('Random range is empty: [$from, $until).');
    final int n = (until - from).toSigned(32);
    if (n > 0 || n == intMinValue) {
      final int rnd;
      if ((n & (-n).toSigned(32)) == n) {
        rnd = nextBits(n < 0 ? 31 : n.bitLength - 1);
      } else {
        int v;
        int bits;
        do {
          bits = _ushr32(_nextInt32(), 1);
          v = bits % n;
        } while ((bits - v + (n - 1)).toSigned(32) < 0);
        rnd = v;
      }
      return (from + rnd).toSigned(32);
    }
    while (true) {
      final int rnd = _nextInt32();
      if (rnd >= from && rnd < until) return rnd;
    }
  }

  /// `nextLong()`.
  int nextLong() => (_nextInt32() << 32) + _nextInt32();

  /// `nextBoolean()`.
  bool nextBoolean() => nextBits(1) != 0;

  /// `nextDouble()`: 0.0 <= x < 1.0 from 53 random bits.
  double nextDouble() {
    final int hi26 = nextBits(26);
    final int low27 = nextBits(27);
    return ((hi26 << 27) + low27) / 9007199254740992.0;
  }
}

int _ushr32(int v, int n) => (v & 0xFFFFFFFF) >> n;

/// kotlin.random.XorWowRandom (see [KotlinRandom]).
final class XorWowRandom extends KotlinRandom {
  XorWowRandom._(this._x, this._y, this._z, this._w, this._v, this._addend) : super.base() {
    if ((_x | _y | _z | _w | _v) == 0) throw ArgumentError('Initial state must have at least one non-zero element.');
    for (int i = 0; i < 64; i++) {
      _nextInt32();
    }
  }

  factory XorWowRandom._seeded(int seed1, int seed2) =>
      XorWowRandom._(seed1, seed2, 0, 0, (~seed1).toSigned(32), ((seed1 << 10) ^ _ushr32(seed2, 4)).toSigned(32));

  int _x, _y, _z, _w, _v, _addend;

  @override
  int _nextInt32() {
    int t = _x;
    t = (t ^ _ushr32(t, 2)).toSigned(32);
    _x = _y;
    _y = _z;
    _z = _w;
    final int v0 = _v;
    _w = v0;
    t = (t ^ (t << 1) ^ v0 ^ (v0 << 4)).toSigned(32);
    _v = t;
    _addend = (_addend + 362437).toSigned(32);
    return (t + _addend).toSigned(32);
  }

  @override
  int nextBits(int bitCount) => (_ushr32(_nextInt32(), 32 - bitCount) & ((-bitCount) >> 31)).toSigned(32);
}

final class _DartBackedRandom extends KotlinRandom {
  _DartBackedRandom(this._random) : super.base();

  final math.Random _random;

  @override
  int nextBits(int bitCount) {
    if (bitCount <= 0) return 0;
    final int bits32 = (_random.nextInt(1 << 16) << 16) | _random.nextInt(1 << 16);
    return bitCount >= 32 ? bits32.toSigned(32) : bits32 >> (32 - bitCount);
  }
}

/// Kotlin `MutableList.shuffle(random)`: for i from lastIndex down to 1, swap i with `random.nextInt(i + 1)`.
void kotlinShuffle<T>(List<T> list, KotlinRandom random) {
  for (int i = list.length - 1; i >= 1; i--) {
    final int j = random.nextInt(i + 1);
    final T tmp = list[i];
    list[i] = list[j];
    list[j] = tmp;
  }
}

/// Kotlin `Iterable.shuffled(random)`.
List<T> kotlinShuffled<T>(Iterable<T> items, KotlinRandom random) {
  final List<T> out = List<T>.of(items);
  kotlinShuffle(out, random);
  return out;
}

// =====================================================================================================================
// Coroutines stand-ins: StateFlow and Mutex
// =====================================================================================================================

/// Read-only `StateFlow<T>`: a current [value] plus a [stream] of it.
abstract interface class StateFlow<T> {
  T get value;

  /// Emits the current value to each new listener, then every change (like collecting a StateFlow). Unlike a
  /// StateFlow collector, a slow listener still receives every intermediate value (no conflation).
  Stream<T> get stream;
}

/// `MutableStateFlow<T>`. Setting a value equal (`==`) to the current one emits nothing, as in Kotlin.
class MutableStateFlow<T> implements StateFlow<T> {
  MutableStateFlow(T initial) : _value = initial;

  T _value;
  final StreamController<T> _changes = StreamController<T>.broadcast();

  @override
  T get value => _value;

  set value(T newValue) {
    if (newValue == _value) return;
    _value = newValue;
    if (!_changes.isClosed) _changes.add(newValue);
  }

  /// Only the changes after listening (no initial value).
  Stream<T> get changes => _changes.stream;

  @override
  Stream<T> get stream => Stream<T>.multi((MultiStreamController<T> c) {
        c.add(_value);
        if (_changes.isClosed) {
          c.close();
          return;
        }
        final StreamSubscription<T> sub = _changes.stream.listen(c.add, onError: c.addError, onDone: c.close);
        c.onCancel = sub.cancel;
      });

  /// `compareAndSet(expect, update)`.
  bool compareAndSet(T expect, T update) {
    if (_value != expect) return false;
    value = update;
    return true;
  }

  /// `update { ... }`.
  void update(T Function(T) function) => value = function(_value);

  /// `updateAndGet { ... }`.
  T updateAndGet(T Function(T) function) {
    value = function(_value);
    return _value;
  }

  /// `asStateFlow()`.
  StateFlow<T> asStateFlow() => _ReadOnlyStateFlow<T>(this);

  /// Ends every [stream] and [changes] listener. Setting [value] afterwards still updates it.
  Future<void> close() => _changes.close();
}

final class _ReadOnlyStateFlow<T> implements StateFlow<T> {
  _ReadOnlyStateFlow(this._source);

  final MutableStateFlow<T> _source;

  @override
  T get value => _source.value;

  @override
  Stream<T> get stream => _source.stream;
}

/// `kotlinx.coroutines.sync.Mutex`: a fair (FIFO), non-reentrant async lock.
class Mutex {
  bool _locked = false;
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();

  bool get isLocked => _locked;

  /// `tryLock()`: takes the lock only if it is free.
  bool tryLock() {
    if (_locked) return false;
    _locked = true;
    return true;
  }

  /// `lock()`: completes once this caller holds the lock.
  Future<void> lock() {
    if (!_locked) {
      _locked = true;
      return Future<void>.value();
    }
    final Completer<void> c = Completer<void>();
    _waiters.add(c);
    return c.future;
  }

  /// `unlock()`: hands the lock to the next waiter, if any. Throws [StateError] when not locked.
  void unlock() {
    if (!_locked) throw StateError('This mutex is not locked');
    if (_waiters.isEmpty) {
      _locked = false;
    } else {
      _waiters.removeFirst().complete();
    }
  }

  /// `withLock { ... }`.
  Future<R> withLock<R>(FutureOr<R> Function() action) async {
    await lock();
    try {
      return await action();
    } finally {
      unlock();
    }
  }
}

// =====================================================================================================================
// java.lang stand-ins
// =====================================================================================================================

/// `java.lang.AutoCloseable`, which the remotes' `listen*` calls return (groups, cooktogether): [close] stops
/// listening.
abstract interface class AutoCloseable {
  /// Kotlin `AutoCloseable { ... }` (a SAM lambda).
  factory AutoCloseable(void Function() close) = _FunctionCloseable;

  void close();
}

final class _FunctionCloseable implements AutoCloseable {
  _FunctionCloseable(this._close);

  final void Function() _close;

  @override
  void close() => _close();
}

// =====================================================================================================================
// kotlinx.serialization JSON (decode strictly like `Json { ignoreUnknownKeys = true }`; encode like kotlinx)
// =====================================================================================================================

/// What kotlinx throws for a document it cannot decode (MissingFieldException / JsonDecodingException). Kotlin drops
/// the whole document then; so should callers.
class SerializationException extends FormatException {
  SerializationException(super.message);
}

/// Sentinel default for nullable `copyWith` parameters, so `copyWith(x: null)` sets null (Kotlin `copy`) while leaving
/// x out keeps the current value. Read it back with [copyArg].
const Object unset = _Unset();

final class _Unset {
  const _Unset();
}

/// `identical(arg, unset) ? current : arg as T`.
T copyArg<T>(Object? arg, T current) => identical(arg, unset) ? current : arg as T;

/// A value as Kotlin's `toString()` / string templates print it, for porting data-class `toString()`s: doubles via
/// [kotlinDoubleToString], lists and sets as `[a, b]`, maps as `{k=v, k2=v2}`, null as `null`, everything else via its
/// own `toString()` (so give ported enums a `toString()` that returns the Kotlin name).
String kotlinToString(Object? value) {
  if (value == null) return 'null';
  if (value is double) return kotlinDoubleToString(value);
  if (value is Map<Object?, Object?>) {
    return '{${value.entries.map((MapEntry<Object?, Object?> e) => '${kotlinToString(e.key)}=${kotlinToString(e.value)}').join(', ')}}';
  }
  if (value is Iterable<Object?>) return '[${value.map(kotlinToString).join(', ')}]';
  return value.toString();
}

/// A decoder for one JSON value; [path] names it in error messages.
typedef JsonDecode<T> = T Function(Object? value, String path);

/// Strict decoders with kotlinx's rules for a value already parsed by `jsonDecode` (or read from Firestore), plus
/// field helpers that apply Kotlin defaults. Unknown keys are simply never read.
///
/// Rules (kotlinx-serialization-json 1.13.0, as reviewed 2026-11-24): a String field takes only a string; an Int/Long
/// field takes an int (or a quoted integer such as "4"), never a double like 4.0; an Int must fit 32 bits; a Double
/// field takes any number (or a quoted one) but not NaN/Infinity; a Boolean takes a bool or "true"/"false" in any ASCII
/// case; an enum takes its exact name; null is accepted only by nullable fields, even when the field has a default.
/// Accepted deviations (PORTING.md "Accepted deviations"): kotlinx also reads a whole-valued exponent literal for
/// Int/Long (1e3, "1e3", 10e-1) and, on its tree path, a space-padded quoted int (" 4"); Dart refuses them, because
/// jsonDecode cannot tell 1e3 from 1000.0. Kotlin never writes either form.
abstract final class KotlinJson {
  static Never _fail(String path, String what, Object? value) =>
      throw SerializationException('$path: expected $what, got ${value is String ? '"$value"' : value}');

  static String decodeString(Object? value, String path) => value is String ? value : _fail(path, 'a string', value);

  static int decodeLong(Object? value, String path) {
    if (value is int) return value;
    if (value is String && RegExp(r'^-?[0-9]+$').hasMatch(value)) {
      final int? v = int.tryParse(value);
      if (v != null) return v;
    }
    return _fail(path, 'an integer', value);
  }

  static int decodeInt(Object? value, String path) {
    final int v = decodeLong(value, path);
    return v == v.toSigned(32) ? v : _fail(path, 'a 32-bit integer', value);
  }

  static double decodeDouble(Object? value, String path) {
    final double? v = value is num ? value.toDouble() : (value is String ? double.tryParse(value.trim()) : null);
    return v != null && v.isFinite ? v : _fail(path, 'a finite number', value);
  }

  static bool decodeBoolean(Object? value, String path) {
    if (value is bool) return value;
    // kotlinx takes a quoted boolean in any ASCII letter case ("TRUE", "False"): the streaming lexer's rule. Its tree
    // path also folds "falſe" (Java equalsIgnoreCase); one decoder serves both paths here, so that one is refused.
    if (value is String) {
      if (RegExp(r'^[Tt][Rr][Uu][Ee]$').hasMatch(value)) return true;
      if (RegExp(r'^[Ff][Aa][Ll][Ss][Ee]$').hasMatch(value)) return false;
    }
    return _fail(path, 'a boolean', value);
  }

  static Map<String, Object?> decodeObject(Object? value, String path) {
    if (value is Map<String, Object?>) return value;
    if (value is Map<Object?, Object?> && value.keys.every((Object? k) => k is String)) {
      return value.map((Object? k, Object? v) => MapEntry<String, Object?>(k! as String, v));
    }
    return _fail(path, 'an object', value);
  }

  static List<T> decodeList<T>(Object? value, String path, JsonDecode<T> element) {
    if (value is! List<Object?>) return _fail(path, 'an array', value);
    return List<T>.unmodifiable(<T>[for (int i = 0; i < value.length; i++) element(value[i], '$path[$i]')]);
  }

  /// An enum by its exact Kotlin name ([fromWire] returns null for unknown names, which fail like in kotlinx).
  static E decodeEnum<E>(Object? value, String path, E? Function(String wire) fromWire) {
    if (value is! String) return _fail(path, 'an enum name', value);
    return fromWire(value) ?? _fail(path, 'a known enum name', value);
  }

  /// A field with no default: missing or null throws.
  static T required<T>(Map<String, Object?> json, String key, JsonDecode<T> decode) {
    if (!json.containsKey(key)) throw SerializationException("Field '$key' is required, but it was missing");
    return decode(json[key], key);
  }

  /// A nullable field with no default: missing throws, null is null.
  static T? requiredNullable<T>(Map<String, Object?> json, String key, JsonDecode<T> decode) {
    if (!json.containsKey(key)) throw SerializationException("Field '$key' is required, but it was missing");
    final Object? v = json[key];
    return v == null ? null : decode(v, key);
  }

  /// A non-null field with a default: missing gives [orElse]; an explicit null throws (no coerceInputValues).
  static T optional<T>(Map<String, Object?> json, String key, JsonDecode<T> decode, T Function() orElse) =>
      json.containsKey(key) ? decode(json[key], key) : orElse();

  /// A nullable field with a default: missing gives [orElse] (null when not given); null is null.
  static T? nullable<T>(Map<String, Object?> json, String key, JsonDecode<T> decode, {T? Function()? orElse}) {
    if (!json.containsKey(key)) return orElse?.call();
    final Object? v = json[key];
    return v == null ? null : decode(v, key);
  }
}

/// JSON text exactly as kotlinx writes it (and as `JsonElement.toString()` prints it): no spaces, keys in map order,
/// doubles via [kotlinDoubleToString] (`1.0E7`, never `10000000.0`), ints plain, and strings escaped like kotlinx
/// (only `"`, `\` and U+0000..U+001F; `/`, U+007F, U+2028 and lone surrogates stay raw, which Dart's `jsonEncode` does
/// not do for lone surrogates). Throws [ArgumentError] for NaN/Infinity and for values that are not JSON.
String kotlinJsonEncode(Object? value) {
  final StringBuffer out = StringBuffer();
  _writeJson(out, value);
  return out.toString();
}

void _writeJson(StringBuffer out, Object? v) {
  if (v == null) {
    out.write('null');
  } else if (v is bool) {
    out.write(v ? 'true' : 'false');
  } else if (v is int) {
    out.write(v);
  } else if (v is double) {
    if (!v.isFinite) throw ArgumentError.value(v, 'value', 'NaN and Infinity are not JSON');
    out.write(kotlinDoubleToString(v));
  } else if (v is String) {
    _writeJsonString(out, v);
  } else if (v is Map<Object?, Object?>) {
    out.write('{');
    bool first = true;
    for (final MapEntry<Object?, Object?> e in v.entries) {
      final Object? k = e.key;
      if (k is! String) throw ArgumentError.value(k, 'key', 'JSON object keys must be strings');
      if (!first) out.write(',');
      first = false;
      _writeJsonString(out, k);
      out.write(':');
      _writeJson(out, e.value);
    }
    out.write('}');
  } else if (v is Iterable<Object?>) {
    out.write('[');
    bool first = true;
    for (final Object? e in v) {
      if (!first) out.write(',');
      first = false;
      _writeJson(out, e);
    }
    out.write(']');
  } else {
    throw ArgumentError.value(v, 'value', 'not a JSON value');
  }
}

void _writeJsonString(StringBuffer out, String s) {
  out.write('"');
  for (int i = 0; i < s.length; i++) {
    final int c = s.codeUnitAt(i);
    switch (c) {
      case 0x22:
        out.write(r'\"');
      case 0x5C:
        out.write(r'\\');
      case 0x0A:
        out.write(r'\n');
      case 0x0D:
        out.write(r'\r');
      case 0x09:
        out.write(r'\t');
      case 0x08:
        out.write(r'\b');
      case 0x0C:
        out.write(r'\f');
      default:
        if (c < 0x20) {
          out.write('\\u${c.toRadixString(16).padLeft(4, '0')}');
        } else {
          out.writeCharCode(c);
        }
    }
  }
  out.write('"');
}

// =====================================================================================================================
// Case mapping tables: where JDK 21 (Unicode 15.0, SpecialCasing) differs from Dart 3.13's String.toUpperCase /
// toLowerCase for a single code point. Generated 2026-11-24 by dumping every code point through both runtimes.
// Runs are flat quadruples [start, count, step, delta]: code points start, start+step, ... map to cp + delta.
// Multi tables are [cp, n, mapped_1 .. mapped_n] for one-to-many mappings.
// =====================================================================================================================

abstract final class _CaseTables {
  static Map<int, String>? _lowerString, _upperString;
  static Map<int, int>? _upperChar, _lowerChar;
  static Set<int>? _lowerTrigger, _upperTrigger;

  static Map<int, int> get upperChar => _upperChar ??= _charMap(_upperCharRuns);

  static Map<int, int> get lowerChar => _lowerChar ??= _charMap(_lowerCharRuns);

  static Map<int, int> _charMap(List<int> runs) {
    final Map<int, int> m = <int, int>{};
    for (int i = 0; i < runs.length; i += 4) {
      for (int k = 0; k < runs[i + 1]; k++) {
        final int cp = runs[i] + k * runs[i + 2];
        m[cp] = cp + runs[i + 3];
      }
    }
    return m;
  }

  static Map<int, String> _stringMap(List<int> runs, List<int> multi) {
    final Map<int, String> m = <int, String>{
      for (final MapEntry<int, int> e in _charMap(runs).entries) e.key: String.fromCharCode(e.value),
    };
    for (int i = 0; i < multi.length;) {
      final int cp = multi[i], n = multi[i + 1];
      m[cp] = String.fromCharCodes(multi.sublist(i + 2, i + 2 + n));
      i += 2 + n;
    }
    return m;
  }

  static String convert(String s, {required bool upper}) {
    final Map<int, String> table = upper
        ? (_upperString ??= _stringMap(_upperStringRuns, _upperStringMulti))
        : (_lowerString ??= _stringMap(_lowerStringRuns, _lowerStringMulti));
    final Set<int> trigger = upper
        ? (_upperTrigger ??= table.keys.where((int k) => k <= 0xFFFF).toSet())
        : (_lowerTrigger ??= <int>{0x3A3, ...table.keys.where((int k) => k <= 0xFFFF)});
    bool slow = false;
    for (int i = 0; i < s.length; i++) {
      final int c = s.codeUnitAt(i);
      if (c >= 0x80 && ((c >= 0xD800 && c <= 0xDFFF) || trigger.contains(c))) {
        slow = true;
        break;
      }
    }
    if (!slow) return upper ? s.toUpperCase() : s.toLowerCase();
    final List<int> cps = s.runes.toList();
    final StringBuffer out = StringBuffer();
    for (int i = 0; i < cps.length; i++) {
      final int cp = cps[i];
      if (!upper && cp == 0x3A3) {
        out.writeCharCode(_isFinalSigma(cps, i) ? 0x3C2 : 0x3C3);
        continue;
      }
      final String? mapped = table[cp];
      if (mapped != null) {
        out.write(mapped);
      } else {
        final String one = String.fromCharCode(cp);
        out.write(upper ? one.toUpperCase() : one.toLowerCase());
      }
    }
    return out.toString();
  }

  static final RegExp _cased = RegExp(r'[\p{Lowercase}\p{Uppercase}\p{Lt}]', unicode: true);
  static final RegExp _caseIgnorable = RegExp(
    "[\\p{Mn}\\p{Me}\\p{Cf}\\p{Lm}\\p{Sk}'.:\\u00B7\\u0387\\u055F\\u05F4\\u2018\\u2019\\u2024\\u2027\\uFE13\\uFE52\\uFE55\\uFF07\\uFF0E\\uFF1A]",
    unicode: true,
  );

  // Unicode Final_Sigma: a cased letter before (skipping case-ignorables) and none after. Java decides with word
  // boundaries instead; the two agree for ordinary text ("ΟΔΟΣ", "ΑΣ.", "Α.Σ", "ΑΣ1"), not for "Α1Σ".
  static bool _isFinalSigma(List<int> cps, int index) {
    bool test(RegExp rx, int cp) => rx.hasMatch(String.fromCharCode(cp));
    int i = index - 1;
    while (i >= 0 && test(_caseIgnorable, cps[i])) {
      i--;
    }
    if (i < 0 || !test(_cased, cps[i])) return false;
    int j = index + 1;
    while (j < cps.length && test(_caseIgnorable, cps[j])) {
      j++;
    }
    return j >= cps.length || !test(_cased, cps[j]);
  }
}

const List<int> _lowerStringRuns = <int>[
  0x37F, 0x1, 0x1, 0x74, 0x524, 0x6, 0x2, 0x1, 0x10C7, 0x1, 0x1, 0x1C60,
  0x10CD, 0x1, 0x1, 0x1C60, 0x13A0, 0x50, 0x1, 0x97D0, 0x13F0, 0x6, 0x1, 0x8,
  0x1C90, 0x2B, 0x1, -0xBC0, 0x1CBD, 0x3, 0x1, -0xBC0, 0x2C2F, 0x1, 0x1, 0x30,
  0x2C70, 0x1, 0x1, -0x2A1E, 0x2C7E, 0x2, 0x1, -0x2A3F, 0x2CEB, 0x2, 0x2, 0x1,
  0x2CF2, 0x1, 0x1, 0x1, 0xA660, 0x1, 0x1, 0x1, 0xA698, 0x2, 0x2, 0x1,
  0xA78D, 0x1, 0x1, -0xA528, 0xA790, 0x2, 0x2, 0x1, 0xA796, 0xA, 0x2, 0x1,
  0xA7AA, 0x1, 0x1, -0xA544, 0xA7AB, 0x1, 0x1, -0xA54F, 0xA7AC, 0x1, 0x1, -0xA54B,
  0xA7AD, 0x1, 0x1, -0xA541, 0xA7AE, 0x1, 0x1, -0xA544, 0xA7B0, 0x1, 0x1, -0xA512,
  0xA7B1, 0x1, 0x1, -0xA52A, 0xA7B2, 0x1, 0x1, -0xA515, 0xA7B3, 0x1, 0x1, 0x3A0,
  0xA7B4, 0x8, 0x2, 0x1, 0xA7C4, 0x1, 0x1, -0x30, 0xA7C5, 0x1, 0x1, -0xA543,
  0xA7C6, 0x1, 0x1, -0x8A38, 0xA7C7, 0x2, 0x2, 0x1, 0xA7D0, 0x1, 0x1, 0x1,
  0xA7D6, 0x2, 0x2, 0x1, 0xA7F5, 0x1, 0x1, 0x1, 0x104B0, 0x24, 0x1, 0x28,
  0x10570, 0xB, 0x1, 0x27, 0x1057C, 0xF, 0x1, 0x27, 0x1058C, 0x7, 0x1, 0x27,
  0x10594, 0x2, 0x1, 0x27, 0x10C80, 0x33, 0x1, 0x40, 0x118A0, 0x20, 0x1, 0x20,
  0x16E40, 0x20, 0x1, 0x20, 0x1E900, 0x22, 0x1, 0x22,
];

const List<int> _lowerStringMulti = <int>[
  0x130, 0x2, 0x69, 0x307,
];

const List<int> _upperStringRuns = <int>[
  0x23F, 0x2, 0x1, 0x2A3F, 0x252, 0x1, 0x1, 0x2A1E, 0x25C, 0x1, 0x1, 0xA54F,
  0x261, 0x1, 0x1, 0xA54B, 0x265, 0x1, 0x1, 0xA528, 0x266, 0x1, 0x1, 0xA544,
  0x26A, 0x1, 0x1, 0xA544, 0x26C, 0x1, 0x1, 0xA541, 0x282, 0x1, 0x1, 0xA543,
  0x287, 0x1, 0x1, 0xA52A, 0x29D, 0x1, 0x1, 0xA515, 0x29E, 0x1, 0x1, 0xA512,
  0x3F3, 0x1, 0x1, -0x74, 0x525, 0x6, 0x2, -0x1, 0x10D0, 0x2B, 0x1, 0xBC0,
  0x10FD, 0x3, 0x1, 0xBC0, 0x13F8, 0x6, 0x1, -0x8, 0x1C80, 0x1, 0x1, -0x186E,
  0x1C81, 0x1, 0x1, -0x186D, 0x1C82, 0x1, 0x1, -0x1864, 0x1C83, 0x2, 0x1, -0x1862,
  0x1C85, 0x1, 0x1, -0x1863, 0x1C86, 0x1, 0x1, -0x185C, 0x1C87, 0x1, 0x1, -0x1825,
  0x1C88, 0x1, 0x1, 0x89C2, 0x1D8E, 0x1, 0x1, 0x8A38, 0x2C5F, 0x1, 0x1, -0x30,
  0x2CEC, 0x2, 0x2, -0x1, 0x2CF3, 0x1, 0x1, -0x1, 0x2D27, 0x1, 0x1, -0x1C60,
  0x2D2D, 0x1, 0x1, -0x1C60, 0xA661, 0x1, 0x1, -0x1, 0xA699, 0x2, 0x2, -0x1,
  0xA791, 0x2, 0x2, -0x1, 0xA794, 0x1, 0x1, 0x30, 0xA797, 0xA, 0x2, -0x1,
  0xA7B5, 0x8, 0x2, -0x1, 0xA7C8, 0x2, 0x2, -0x1, 0xA7D1, 0x1, 0x1, -0x1,
  0xA7D7, 0x2, 0x2, -0x1, 0xA7F6, 0x1, 0x1, -0x1, 0xAB53, 0x1, 0x1, -0x3A0,
  0xAB70, 0x50, 0x1, -0x97D0, 0x104D8, 0x24, 0x1, -0x28, 0x10597, 0xB, 0x1, -0x27,
  0x105A3, 0xF, 0x1, -0x27, 0x105B3, 0x7, 0x1, -0x27, 0x105BB, 0x2, 0x1, -0x27,
  0x10CC0, 0x33, 0x1, -0x40, 0x118C0, 0x20, 0x1, -0x20, 0x16E60, 0x20, 0x1, -0x20,
  0x1E922, 0x22, 0x1, -0x22,
];

const List<int> _upperStringMulti = <int>[
  0xDF, 0x2, 0x53, 0x53, 0x149, 0x2, 0x2BC, 0x4E, 0x1F0, 0x2, 0x4A, 0x30C,
  0x390, 0x3, 0x399, 0x308, 0x301, 0x3B0, 0x3, 0x3A5, 0x308, 0x301, 0x587, 0x2,
  0x535, 0x552, 0x1E96, 0x2, 0x48, 0x331, 0x1E97, 0x2, 0x54, 0x308, 0x1E98, 0x2,
  0x57, 0x30A, 0x1E99, 0x2, 0x59, 0x30A, 0x1E9A, 0x2, 0x41, 0x2BE, 0x1F50, 0x2,
  0x3A5, 0x313, 0x1F52, 0x3, 0x3A5, 0x313, 0x300, 0x1F54, 0x3, 0x3A5, 0x313, 0x301,
  0x1F56, 0x3, 0x3A5, 0x313, 0x342, 0x1F80, 0x2, 0x1F08, 0x399, 0x1F81, 0x2, 0x1F09,
  0x399, 0x1F82, 0x2, 0x1F0A, 0x399, 0x1F83, 0x2, 0x1F0B, 0x399, 0x1F84, 0x2, 0x1F0C,
  0x399, 0x1F85, 0x2, 0x1F0D, 0x399, 0x1F86, 0x2, 0x1F0E, 0x399, 0x1F87, 0x2, 0x1F0F,
  0x399, 0x1F88, 0x2, 0x1F08, 0x399, 0x1F89, 0x2, 0x1F09, 0x399, 0x1F8A, 0x2, 0x1F0A,
  0x399, 0x1F8B, 0x2, 0x1F0B, 0x399, 0x1F8C, 0x2, 0x1F0C, 0x399, 0x1F8D, 0x2, 0x1F0D,
  0x399, 0x1F8E, 0x2, 0x1F0E, 0x399, 0x1F8F, 0x2, 0x1F0F, 0x399, 0x1F90, 0x2, 0x1F28,
  0x399, 0x1F91, 0x2, 0x1F29, 0x399, 0x1F92, 0x2, 0x1F2A, 0x399, 0x1F93, 0x2, 0x1F2B,
  0x399, 0x1F94, 0x2, 0x1F2C, 0x399, 0x1F95, 0x2, 0x1F2D, 0x399, 0x1F96, 0x2, 0x1F2E,
  0x399, 0x1F97, 0x2, 0x1F2F, 0x399, 0x1F98, 0x2, 0x1F28, 0x399, 0x1F99, 0x2, 0x1F29,
  0x399, 0x1F9A, 0x2, 0x1F2A, 0x399, 0x1F9B, 0x2, 0x1F2B, 0x399, 0x1F9C, 0x2, 0x1F2C,
  0x399, 0x1F9D, 0x2, 0x1F2D, 0x399, 0x1F9E, 0x2, 0x1F2E, 0x399, 0x1F9F, 0x2, 0x1F2F,
  0x399, 0x1FA0, 0x2, 0x1F68, 0x399, 0x1FA1, 0x2, 0x1F69, 0x399, 0x1FA2, 0x2, 0x1F6A,
  0x399, 0x1FA3, 0x2, 0x1F6B, 0x399, 0x1FA4, 0x2, 0x1F6C, 0x399, 0x1FA5, 0x2, 0x1F6D,
  0x399, 0x1FA6, 0x2, 0x1F6E, 0x399, 0x1FA7, 0x2, 0x1F6F, 0x399, 0x1FA8, 0x2, 0x1F68,
  0x399, 0x1FA9, 0x2, 0x1F69, 0x399, 0x1FAA, 0x2, 0x1F6A, 0x399, 0x1FAB, 0x2, 0x1F6B,
  0x399, 0x1FAC, 0x2, 0x1F6C, 0x399, 0x1FAD, 0x2, 0x1F6D, 0x399, 0x1FAE, 0x2, 0x1F6E,
  0x399, 0x1FAF, 0x2, 0x1F6F, 0x399, 0x1FB2, 0x2, 0x1FBA, 0x399, 0x1FB3, 0x2, 0x391,
  0x399, 0x1FB4, 0x2, 0x386, 0x399, 0x1FB6, 0x2, 0x391, 0x342, 0x1FB7, 0x3, 0x391,
  0x342, 0x399, 0x1FBC, 0x2, 0x391, 0x399, 0x1FC2, 0x2, 0x1FCA, 0x399, 0x1FC3, 0x2,
  0x397, 0x399, 0x1FC4, 0x2, 0x389, 0x399, 0x1FC6, 0x2, 0x397, 0x342, 0x1FC7, 0x3,
  0x397, 0x342, 0x399, 0x1FCC, 0x2, 0x397, 0x399, 0x1FD2, 0x3, 0x399, 0x308, 0x300,
  0x1FD3, 0x3, 0x399, 0x308, 0x301, 0x1FD6, 0x2, 0x399, 0x342, 0x1FD7, 0x3, 0x399,
  0x308, 0x342, 0x1FE2, 0x3, 0x3A5, 0x308, 0x300, 0x1FE3, 0x3, 0x3A5, 0x308, 0x301,
  0x1FE4, 0x2, 0x3A1, 0x313, 0x1FE6, 0x2, 0x3A5, 0x342, 0x1FE7, 0x3, 0x3A5, 0x308,
  0x342, 0x1FF2, 0x2, 0x1FFA, 0x399, 0x1FF3, 0x2, 0x3A9, 0x399, 0x1FF4, 0x2, 0x38F,
  0x399, 0x1FF6, 0x2, 0x3A9, 0x342, 0x1FF7, 0x3, 0x3A9, 0x342, 0x399, 0x1FFC, 0x2,
  0x3A9, 0x399, 0xFB00, 0x2, 0x46, 0x46, 0xFB01, 0x2, 0x46, 0x49, 0xFB02, 0x2,
  0x46, 0x4C, 0xFB03, 0x3, 0x46, 0x46, 0x49, 0xFB04, 0x3, 0x46, 0x46, 0x4C,
  0xFB05, 0x2, 0x53, 0x54, 0xFB06, 0x2, 0x53, 0x54, 0xFB13, 0x2, 0x544, 0x546,
  0xFB14, 0x2, 0x544, 0x535, 0xFB15, 0x2, 0x544, 0x53B, 0xFB16, 0x2, 0x54E, 0x546,
  0xFB17, 0x2, 0x544, 0x53D,
];

const List<int> _upperCharRuns = <int>[
  0x23F, 0x2, 0x1, 0x2A3F, 0x252, 0x1, 0x1, 0x2A1E, 0x25C, 0x1, 0x1, 0xA54F,
  0x261, 0x1, 0x1, 0xA54B, 0x265, 0x1, 0x1, 0xA528, 0x266, 0x1, 0x1, 0xA544,
  0x26A, 0x1, 0x1, 0xA544, 0x26C, 0x1, 0x1, 0xA541, 0x282, 0x1, 0x1, 0xA543,
  0x287, 0x1, 0x1, 0xA52A, 0x29D, 0x1, 0x1, 0xA515, 0x29E, 0x1, 0x1, 0xA512,
  0x3F3, 0x1, 0x1, -0x74, 0x525, 0x6, 0x2, -0x1, 0x10D0, 0x2B, 0x1, 0xBC0,
  0x10FD, 0x3, 0x1, 0xBC0, 0x13F8, 0x6, 0x1, -0x8, 0x1C80, 0x1, 0x1, -0x186E,
  0x1C81, 0x1, 0x1, -0x186D, 0x1C82, 0x1, 0x1, -0x1864, 0x1C83, 0x2, 0x1, -0x1862,
  0x1C85, 0x1, 0x1, -0x1863, 0x1C86, 0x1, 0x1, -0x185C, 0x1C87, 0x1, 0x1, -0x1825,
  0x1C88, 0x1, 0x1, 0x89C2, 0x1D8E, 0x1, 0x1, 0x8A38, 0x2C5F, 0x1, 0x1, -0x30,
  0x2CEC, 0x2, 0x2, -0x1, 0x2CF3, 0x1, 0x1, -0x1, 0x2D27, 0x1, 0x1, -0x1C60,
  0x2D2D, 0x1, 0x1, -0x1C60, 0xA661, 0x1, 0x1, -0x1, 0xA699, 0x2, 0x2, -0x1,
  0xA791, 0x2, 0x2, -0x1, 0xA794, 0x1, 0x1, 0x30, 0xA797, 0xA, 0x2, -0x1,
  0xA7B5, 0x8, 0x2, -0x1, 0xA7C8, 0x2, 0x2, -0x1, 0xA7D1, 0x1, 0x1, -0x1,
  0xA7D7, 0x2, 0x2, -0x1, 0xA7F6, 0x1, 0x1, -0x1, 0xAB53, 0x1, 0x1, -0x3A0,
  0xAB70, 0x50, 0x1, -0x97D0,
];

const List<int> _lowerCharRuns = <int>[
  0x37F, 0x1, 0x1, 0x74, 0x524, 0x6, 0x2, 0x1, 0x10C7, 0x1, 0x1, 0x1C60,
  0x10CD, 0x1, 0x1, 0x1C60, 0x13A0, 0x50, 0x1, 0x97D0, 0x13F0, 0x6, 0x1, 0x8,
  0x1C90, 0x2B, 0x1, -0xBC0, 0x1CBD, 0x3, 0x1, -0xBC0, 0x2C2F, 0x1, 0x1, 0x30,
  0x2C70, 0x1, 0x1, -0x2A1E, 0x2C7E, 0x2, 0x1, -0x2A3F, 0x2CEB, 0x2, 0x2, 0x1,
  0x2CF2, 0x1, 0x1, 0x1, 0xA660, 0x1, 0x1, 0x1, 0xA698, 0x2, 0x2, 0x1,
  0xA78D, 0x1, 0x1, -0xA528, 0xA790, 0x2, 0x2, 0x1, 0xA796, 0xA, 0x2, 0x1,
  0xA7AA, 0x1, 0x1, -0xA544, 0xA7AB, 0x1, 0x1, -0xA54F, 0xA7AC, 0x1, 0x1, -0xA54B,
  0xA7AD, 0x1, 0x1, -0xA541, 0xA7AE, 0x1, 0x1, -0xA544, 0xA7B0, 0x1, 0x1, -0xA512,
  0xA7B1, 0x1, 0x1, -0xA52A, 0xA7B2, 0x1, 0x1, -0xA515, 0xA7B3, 0x1, 0x1, 0x3A0,
  0xA7B4, 0x8, 0x2, 0x1, 0xA7C4, 0x1, 0x1, -0x30, 0xA7C5, 0x1, 0x1, -0xA543,
  0xA7C6, 0x1, 0x1, -0x8A38, 0xA7C7, 0x2, 0x2, 0x1, 0xA7D0, 0x1, 0x1, 0x1,
  0xA7D6, 0x2, 0x2, 0x1, 0xA7F5, 0x1, 0x1, 0x1,
];
