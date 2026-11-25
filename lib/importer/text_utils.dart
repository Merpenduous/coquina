// Port of importer/TextUtils.kt: small text helpers shared by the three web extractors. Pure functions, no state.
//
// Regex notes (see lib/domain/PORTING.md): Java `\s` is ASCII-only, so it is spelled out; `RegexOption.IGNORE_CASE`
// letters go through `JavaRegex.ignoreCase` (ASCII letters also match ſ, the Kelvin sign and İ/ı, as on the JVM);
// an inline `(?i)` folds ASCII only, so those letters are spelled `[sS]`; Java `\b` is Unicode-aware
// (`JavaRegex.wordBoundary`, needs `unicode: true`).
import 'package:meta/meta.dart';

import '../domain/kotlin_compat.dart';
import 'http_url.dart';
import 'jsoup/jsoup.dart';

/// Kotlin `TextUtils`.
abstract final class TextUtils {
  static const String _s = JavaRegex.whitespace;

  /// `[\s\u00A0\u2007\u202F\uFEFF]+`.
  static final RegExp _whitespace = RegExp('[${JavaRegex.whitespaceChars}\u00A0\u2007\u202F\uFEFF]+');

  static final Set<String> _htmlTags = ('a abbr acronym address article aside b base big blockquote body br button '
          'center cite code col colgroup data dd del details dfn dir div dl dt em embed fieldset figcaption figure font '
          'footer form h1 h2 h3 h4 h5 h6 head header hr html i iframe img input ins kbd label legend li link main map mark '
          'menu meta nav nobr noscript object ol optgroup option p param picture pre q s samp script section select small '
          'source span strike strong style sub summary sup svg table tbody td textarea tfoot th thead time title tr track '
          'tt u ul var video wbr')
      .split(' ')
      .toSet();

  /// Everything after one of these is swallowed unless it is closed.
  static const Set<String> _swallowing = <String>{
    'script', 'style', 'title', 'textarea', 'noscript', 'iframe', 'select', 'svg', //
  };
  static const Set<String> _bareAttributes = <String>{
    'hidden', 'disabled', 'checked', 'selected', 'readonly', 'nowrap', 'noshade', 'compact', 'itemscope', 'async', //
    'defer', 'controls', 'open', 'reversed',
  };

  static int _nameEnd(String s, int from) {
    int i = from;
    while (i < s.length && i - from < 40) {
      final int c = s.codeUnitAt(i);
      if (!(KotlinChar.isLetterOrDigit(c) || c == 0x2D || c == 0x3A)) break;
      i++;
    }
    return i;
  }

  static int _afterSpace(String s, int from) {
    int i = from;
    while (i < s.length && KotlinChar.isWhitespace(s.codeUnitAt(i))) {
      i++;
    }
    return i;
  }

  static int? _charAt(String s, int i) => i >= 0 && i < s.length ? s.codeUnitAt(i) : null;

  static bool _regionIgnoreCase(String s, int start, String prefix) =>
      start + prefix.length <= s.length && s.substring(start, start + prefix.length).equalsIgnoreCase(prefix);

  /// [s] with each `<` that starts no tag escaped, or null when there is no tag: `1 egg <large or x-large>` is words.
  /// Linear.
  static String? _markup(String s) {
    final int lastEnd = s.lastIndexOf('>');
    final int start = s.indexOf('<');
    if (start < 0 || start > lastEnd) return null;
    final int lastComment = s.lastIndexOf('-->');
    final Set<String> closed = <String>{};
    int at = s.indexOf('</');
    while (at >= 0) {
      closed.add(s.substring(at + 2, _nameEnd(s, at + 2)).kotlinLowercase());
      at = s.indexOf('</', at + 2);
    }
    bool isTag(int i) {
      if (i + 2 >= s.length || i > lastEnd) return false;
      switch (s.codeUnitAt(i + 1)) {
        case 0x21: // '!'
          return s.startsWith('<!--', i)
              ? i + 3 < lastComment
              : _regionIgnoreCase(s, i, '<!doctype') || s.startsWith('<![CDATA[', i);
        case 0x2F: // '/'
          final int e = _nameEnd(s, i + 2);
          return e > i + 2 && _charAt(s, _afterSpace(s, e)) == 0x3E;
      }
      final int c1 = s.codeUnitAt(i + 1);
      if (!((c1 >= 0x61 && c1 <= 0x7A) || (c1 >= 0x41 && c1 <= 0x5A))) return false;
      final int e = _nameEnd(s, i + 1);
      final String name = s.substring(i + 1, e).kotlinLowercase();
      if (!closed.contains(name) && (_swallowing.contains(name) || (!_htmlTags.contains(name) && !name.contains(':')))) {
        return false;
      }
      final int j = _afterSpace(s, e);
      final int? cj = _charAt(s, j);
      if (cj == null) return false;
      if (cj == 0x3E) return true;
      if (cj == 0x2F) return _charAt(s, _afterSpace(s, j + 1)) == 0x3E;
      if (j == e) return false;
      int k = j;
      while (k < s.length && k - j < 60) {
        final int c = s.codeUnitAt(k);
        if (!(KotlinChar.isLetterOrDigit(c) || '-_:.@'.contains(s[k]))) break;
        k++;
      }
      if (k == j) return false;
      return _charAt(s, _afterSpace(s, k)) == 0x3D || _bareAttributes.contains(s.substring(j, k).kotlinLowercase());
    }

    final StringBuffer out = StringBuffer();
    bool any = false;
    for (int i = 0; i < s.length; i++) {
      final int c = s.codeUnitAt(i);
      if (c != 0x3C) {
        out.writeCharCode(c);
      } else if (isTag(i)) {
        out.write('<');
        any = true;
      } else {
        out.write('&lt;');
      }
    }
    return any ? out.toString() : null;
  }

  /// Decode entities, strip tags, collapse whitespace.
  static String clean(String? raw) {
    if (raw == null || raw.kotlinIsBlank) return '';
    String s = raw;
    // Entities can be double-encoded ("&amp;frac12;"): decode until stable (at most twice).
    for (int k = 0; k < 2; k++) {
      if (s.contains('&')) s = Jsoup.unescapeEntities(s, false);
    }
    final String? m = _markup(s);
    if (m != null) s = Jsoup.parse(m).jText;
    return s.replaceAll(_whitespace, ' ').kotlinTrim();
  }

  static final RegExp _lineBreaks = RegExp('<br$_s{0,9}/?>|</p$_s{0,9}>|</li$_s{0,9}>|</h[1-6]$_s{0,9}>|</div$_s{0,9}>',
      caseSensitive: false);

  /// Turn block-level HTML into newlines, then clean each line. Used for free-text instruction blobs.
  static List<String> linesOf(String? raw) {
    if (raw == null || raw.kotlinIsBlank) return const <String>[];
    String s = raw;
    for (int k = 0; k < 2; k++) {
      if (s.contains('&')) s = Jsoup.unescapeEntities(s, false);
    }
    if (s.contains('<')) s = s.replaceAll(_lineBreaks, '\n');
    return <String>[
      for (final String line in s.split(RegExp('[\n\r]')))
        if (clean(line) case final String c when c.isNotEmpty) c,
    ];
  }

  // "10 - 12 minutes" is an amount, so a hyphen only counts after the word "step".
  static final RegExp _leadingNumber = RegExp(
      '^(?:(?:${JavaRegex.ignoreCase('step')}$_s*)?\\d{1,2}$_s*[.):]|${JavaRegex.ignoreCase('step')}$_s*\\d{1,2}$_s*-)$_s+');
  static final RegExp _inlineNumbered = RegExp('(?:^|$_s)(\\d{1,2})[.)]$_s+(?=${JavaRegex.nonWhitespace})');

  /// Split one instruction string into steps: on newlines, else on "1. ... 2. ..." numbering.
  static List<String> splitInstructions(String? raw) {
    final List<String> lines = linesOf(raw);
    final List<String> pieces = lines.length == 1 ? _splitNumbered(lines[0]) : lines;
    return <String>[
      for (final String p in pieces)
        if (stripStepNumber(p) case final String t when t.isNotEmpty) t,
    ];
  }

  static List<String> _splitNumbered(String line) {
    final List<RegExpMatch> matches = _inlineNumbered.allMatches(line).toList();
    // Only treat as numbered when it reads 1, 2, 3 ... in order and starts at the front.
    if (matches.length < 2) return <String>[line];
    final List<int> numbers = <int>[for (final RegExpMatch m in matches) int.parse(m.group(1)!)];
    for (int i = 0; i < numbers.length; i++) {
      if (numbers[i] != i + 1) return <String>[line];
    }
    if (line.substring(0, matches.first.start).kotlinIsNotBlank) return <String>[line];
    final List<String> out = <String>[];
    for (int i = 0; i < matches.length; i++) {
      final int start = matches[i].end;
      final int end = i + 1 < matches.length ? matches[i + 1].start : line.length;
      out.add(line.substring(start, end).kotlinTrim());
    }
    return out;
  }

  static String stripStepNumber(String s) => s.kotlinTrim().replaceAll(_leadingNumber, '').kotlinTrim();

  static const String _dec = r'(\d+(?:\.\d+)?)';
  static final RegExp _isoDuration = RegExp('^${JavaRegex.ignoreCase('p')}(?:$_dec${JavaRegex.ignoreCase('y')})?'
      '(?:$_dec${JavaRegex.ignoreCase('m')})?(?:$_dec${JavaRegex.ignoreCase('w')})?(?:$_dec${JavaRegex.ignoreCase('d')})?'
      '(?:${JavaRegex.ignoreCase('t')}(?:$_dec${JavaRegex.ignoreCase('h')})?(?:$_dec${JavaRegex.ignoreCase('m')})?'
      '(?:$_dec${JavaRegex.ignoreCase('s')})?)?\$');
  static final RegExp _humanHours = RegExp(
      '$_dec$_s*(?:${JavaRegex.ignoreCase('h|hr|hrs|hour|hours')})${JavaRegex.wordBoundary}',
      unicode: true);
  static final RegExp _humanMinutes = RegExp(
      '$_dec$_s*(?:${JavaRegex.ignoreCase('m|min|mins|minute|minutes')})${JavaRegex.wordBoundary}',
      unicode: true);

  /// ISO-8601 duration (PT1H15M, PT90M, P0DT1H30M, PT0.5H), a bare number of minutes, or "1 hr 15 mins".
  static int? minutes(String? raw) {
    if (raw == null || raw.length > 200) return null; // no duration is that long, and the patterns are not linear
    final String s = raw.kotlinTrim().replaceAll(' ', '');
    if (s.isEmpty) return null;
    if (s.kotlinMatches(_isoDuration)) return exactMinutes(s);
    final int? exact = exactMinutes(raw);
    if (exact != null) return exact;
    final String text = raw.kotlinTrim();
    // Half of "1/2 hour" would be read as 2 hours.
    if (_fraction.hasMatch(text)) return null;
    final double h = _toDoubleOrNull(_humanHours.firstMatch(text)?.group(1)) ?? 0.0;
    final double mm = _toDoubleOrNull(_humanMinutes.firstMatch(text)?.group(1)) ?? 0.0;
    final int r = kotlinRoundToInt(h * 60 + mm);
    return r > 0 ? r : null;
  }

  static const String _glyphs = '½⅓⅔¼¾⅛⅜⅝⅞';
  static final RegExp _fraction = RegExp('\\d$_s?[/⁄]$_s?\\d|[$_glyphs]');
  static final RegExp _plainNumber = RegExp(r'\d{1,7}(?:\.\d{1,6})?');
  static const List<double> _glyphValues = <double>[1 / 2.0, 1 / 3.0, 2 / 3.0, 1 / 4.0, 3 / 4.0, 1 / 8.0, 3 / 8.0, 5 / 8.0, 7 / 8.0];
  static const String _number = '(\\d{1,4}(?:\\.\\d{1,3})?|\\d{1,2} \\d{1,2}/\\d{1,2}|\\d{1,2}/\\d{1,2}|\\d{0,2} ?[$_glyphs])';
  static final RegExp _hoursRx =
      RegExp('$_number ?(?:hours?|hrs?|h)\\.?(?:,? ?(?:and |& ?)?$_number ?(minutes?|mins?|m)?\\.?)?');
  static final RegExp _minutesRx = RegExp('$_number ?(?:minutes?|mins?|m)\\.?');

  /// Kotlin `String.toDoubleOrNull()` for the digit strings these patterns capture.
  static double? _toDoubleOrNull(String? s) {
    if (s == null || s.isEmpty) return null;
    if (!RegExp(r'^[+-]?(\d+\.?\d*|\.\d+)$').hasMatch(s)) return null;
    return double.parse(s);
  }

  static double? _numberOf(String s) {
    final int glyph = s.isEmpty ? -1 : _glyphs.indexOf(s[s.length - 1]);
    if (glyph >= 0) {
      final String whole = s.substring(0, s.length - 1).kotlinTrim();
      final double? v = _toDoubleOrNull(whole.isEmpty ? '0' : whole);
      if (v == null) return null;
      return v + _glyphValues[glyph];
    }
    if (!s.contains('/')) return _toDoubleOrNull(s);
    final double bottom = double.parse(s.substringAfter('/'));
    if (!(bottom > 0)) return null;
    final List<String> top = s.substringBefore('/').split(' ');
    return top.length == 2 ? double.parse(top[0]) + double.parse(top[1]) / bottom : double.parse(top[0]) / bottom;
  }

  static int? _whole(double? v) {
    if (v == null || !(v < 1e8)) return null;
    final int r = kotlinRoundToInt(v);
    return r > 0 ? r : null;
  }

  /// Minutes when ALL of [raw] is one time; null for a range, days, "overnight" or any other words.
  static int? exactMinutes(String? raw) {
    if (raw == null || raw.length > 100) return null;
    final String t = raw.replaceAll(_whitespace, ' ').kotlinTrim().kotlinLowercase().replaceAll('⁄', '/');
    if (t.kotlinMatches(_plainNumber)) return _whole(_toDoubleOrNull(t));
    final RegExpMatch? iso = t.replaceAll(' ', '').kotlinMatchEntire(_isoDuration);
    if (iso != null) {
      double g(int i) => _toDoubleOrNull(iso.group(i)) ?? 0.0;
      return _whole(g(3) * 7 * 1440 + g(4) * 1440 + g(5) * 60 + g(6) + g(7) / 60.0);
    }
    final RegExpMatch? mins = t.kotlinMatchEntire(_minutesRx);
    if (mins != null) return _whole(_numberOf(mins.group(1)!));
    final RegExpMatch? m = t.kotlinMatchEntire(_hoursRx);
    if (m == null) return null;
    final double? hours = _numberOf(m.group(1)!);
    if (hours == null) return null;
    final String rest = m.group(2) ?? '';
    if (rest.isEmpty) return _whole(hours * 60);
    final double? extra = _numberOf(rest);
    if (extra == null) return null;
    // "1 hr 30": without a word it must look like minutes.
    if ((m.group(3) ?? '').isEmpty && (extra >= 60 || rest.codeUnits.any((int c) => !KotlinChar.isDigit(c)))) {
      return null;
    }
    return _whole(hours * 60 + extra);
  }

  static final RegExp _firstNumber = RegExp(r'\d+');

  /// An inline `(?i)` (no UNICODE_CASE) folds ASCII letters only.
  static String _ci(String text) => text.replaceAllMapped(RegExp('[a-z]'), (Match m) {
        final String c = m.group(0)!;
        return '[$c${c.toUpperCase()}]';
      });

  static const String _wb = JavaRegex.wordBoundary;
  static final RegExp _servingWords =
      RegExp('$_wb(${_ci('serves|serving|servings|people|persons|portions?|guests')})$_wb', unicode: true);
  static final RegExp _makesPrefix = RegExp('^(${_ci('makes|yields?|yield:|makes:')})$_s*:?$_s*');

  static final RegExp _servesBefore = RegExp(
      '$_wb(?:${_ci('serves|servings?|feeds|portions?')})$_wb[:${JavaRegex.whitespaceChars}]{0,4}'
      '(?:${_ci('about |approx\\.? |up to ')})?(\\d{1,3})(?!\\d|/|\\.\\d)',
      unicode: true);
  static final RegExp _servesAfter = RegExp(
      '(?<![\\d./])(\\d{1,3})(?: ?(?:-|–|${_ci('to|or')}) ?\\d{1,3})? ?'
      '(?:(?:${_ci('large|small|generous|hearty|big|main|side|adult')}) )?'
      '(?:${_ci('servings?|people|persons?|portions?|guests')})$_wb',
      unicode: true);

  /// The number that stands with the serving word: 8 in "Makes 2 loaves (serves 8)".
  static int? servingsIn(String s) {
    final RegExpMatch? m = _servesAfter.firstMatch(s) ?? _servesBefore.firstMatch(s);
    final int? n = m == null ? null : kotlinToIntOrNull(m.group(1)!);
    return n != null && n >= 1 && n <= 999 ? n : null;
  }

  static final RegExp _wholeNumber = RegExp(r'\d+(?:\.0+)?');

  /// "4", "4 servings", "Serves 6", "4-6 servings" -> servings; "Makes 24 cookies" / "24 cookies" -> yieldText.
  static TextUtilsYield yieldOf(String? raw) {
    final String s = clean(raw);
    if (s.isEmpty) return const TextUtilsYield(null, null);
    final String? first = _firstNumber.firstMatch(s)?.group(0);
    final int? parsed = first == null ? null : kotlinToIntOrNull(first);
    final int? n = parsed != null && parsed >= 1 && parsed <= 999 ? parsed : null;
    if (s.kotlinMatches(_wholeNumber)) return TextUtilsYield(n, null);
    if (_servingWords.hasMatch(s)) return TextUtilsYield(servingsIn(s) ?? n, null);
    if (n == null) return TextUtilsYield(null, s.length <= 60 ? s : null);
    final String rest = s.replaceAll(_makesPrefix, '');
    // A number followed by a noun ("24 cookies", "1 loaf"): it is a yield, not servings.
    return TextUtilsYield(null, 'Makes $rest');
  }

  static const Set<String> _smallWords = <String>{'and', 'or', 'of', 'with', 'the', 'a', 'an', 'in', 'on', 'for', 'to'};

  static String titleCase(String s) {
    final List<String> words = s.split(' ').where((String w) => w.isNotEmpty).toList();
    final List<String> out = <String>[];
    for (int i = 0; i < words.length; i++) {
      final String w = words[i];
      if (w.length >= 2 && w.length <= 4 && w.codeUnits.every(KotlinChar.isUpperCase)) {
        out.add(w); // BBQ, USA
      } else if (i > 0 && _smallWords.contains(w.kotlinLowercase())) {
        out.add(w.kotlinLowercase());
      } else {
        out.add(replaceFirstCharTitlecase(w.kotlinLowercase()));
      }
    }
    return out.join(' ');
  }

  /// Kotlin `replaceFirstChar { it.titlecase() }` (Char.titlecase: 'ǆ' -> 'ǅ', 'ß' -> "Ss").
  static String replaceFirstCharTitlecase(String s) {
    if (s.isEmpty) return s;
    final int c = s.codeUnitAt(0);
    final String upper = String.fromCharCode(c).kotlinUppercase();
    String first;
    if (upper.length > 1) {
      first = c == 0x149 ? upper : upper[0] + upper.substring(1).kotlinLowercase();
    } else {
      first = String.fromCharCode(_titlecaseChar(c));
    }
    return first + s.substring(1);
  }

  /// Java `Character.toTitleCase(char)`.
  static int _titlecaseChar(int c) {
    switch (c) {
      case 0x01C4 || 0x01C5 || 0x01C6:
        return 0x01C5;
      case 0x01C7 || 0x01C8 || 0x01C9:
        return 0x01C8;
      case 0x01CA || 0x01CB || 0x01CC:
        return 0x01CB;
      case 0x01F1 || 0x01F2 || 0x01F3:
        return 0x01F2;
    }
    // Georgian Mkhedruli has an upper case (Mtavruli) but titlecases to itself.
    if ((c >= 0x10D0 && c <= 0x10FA) || (c >= 0x10FD && c <= 0x10FF)) return c;
    return KotlinChar.uppercaseChar(c);
  }

  static const Set<String> _junkTags = <String>{
    'recipe', 'recipes', 'easy recipe', 'main', 'uncategorized', 'uncategorised', 'other', 'food', 'none', //
  };

  /// Up to 3 tidy tags: deduped, title case, no URLs, no long phrases, no junk words.
  static List<String> tags(List<String> raw, String title) {
    final Map<String, String> seen = <String, String>{};
    final String titleLower = title.kotlinLowercase();
    for (final String piece in raw.expand((String it) => it.split(RegExp('[,;|]')))) {
      final String t = clean(piece).trimChars('# .');
      final String lower = t.kotlinLowercase();
      if (t.length < 2 || t.length > 24) continue;
      if (t.split(' ').length > 3) continue;
      if (_junkTags.contains(lower) || lower == titleLower) continue;
      if (lower.contains('http') || lower.contains('www.') || lower.contains('/')) continue;
      if (!t.codeUnits.any(KotlinChar.isLetter)) continue;
      if (lower.endsWith(' recipe') || lower.endsWith(' recipes')) continue;
      seen.putIfAbsent(lower, () => titleCase(t));
      if (seen.length == 3) break;
    }
    return seen.values.toList();
  }

  /// Resolve [url] against [base]; keeps absolute http(s) URLs as is; null for data: and junk.
  static String? resolveUrl(String? url, String base) {
    final String? trimmed = url?.kotlinTrim();
    if (trimmed == null || trimmed.isEmpty) return null;
    if (trimmed.startsWithIgnoreCase('data:') || trimmed.startsWithIgnoreCase('javascript:')) return null;
    final HttpUrl? abs = HttpUrl.parse(trimmed);
    if (abs != null) return abs.toString();
    return HttpUrl.parse(base)?.resolve(trimmed)?.toString();
  }

  static String? hostName(String pageUrl) {
    final String? host = HttpUrl.parse(pageUrl)?.host.removePrefix('www.');
    return host == null || host.isEmpty ? null : host;
  }
}

/// Kotlin `TextUtils.Yield`.
@immutable
final class TextUtilsYield {
  const TextUtilsYield(this.servings, this.yieldText);

  final int? servings;
  final String? yieldText;

  @override
  bool operator ==(Object other) => other is TextUtilsYield && other.servings == servings && other.yieldText == yieldText;

  @override
  int get hashCode => Object.hash(servings, yieldText);

  @override
  String toString() => 'Yield(servings=$servings, yieldText=$yieldText)';
}
