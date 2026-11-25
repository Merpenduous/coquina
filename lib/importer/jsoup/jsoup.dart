// A small jsoup 1.24.1 compatibility layer over package:html (html5lib), for the :importer port.
//
// The Kotlin importer reads pages with jsoup. package:html builds the same HTML5 tree for almost every page (both
// follow the WHATWG tree construction rules), but its node API is the browser DOM's: `Element.text` is raw
// textContent, there is no `abs:` attribute, no jsoup selector semantics and no pretty printer. This file gives the
// importer the jsoup calls it uses, with jsoup's behaviour, on package:html nodes:
//
// | jsoup                                  | here                                                              |
// |----------------------------------------|-------------------------------------------------------------------|
// | `Jsoup.parse(html, baseUri)`           | [Jsoup.parse] (noscript re-parsed as markup, `<base href>` honoured) |
// | `Jsoup.parse(stream, null, baseUri)`   | [Jsoup.parseBytes] (BOM, then `<meta charset>`, else UTF-8)          |
// | `Parser.unescapeEntities(s, attr)`     | [Jsoup.unescapeEntities]                                          |
// | `Element.text()`                       | [JsoupElement.jText] (TextAccumulator: block/br/TextBoundary rules) |
// | `wholeText()`, `data()`, `html()`      | [JsoupElement.jWholeText], [JsoupElement.jData], [JsoupElement.jHtml] (Printer.Pretty) |
// | `attr(k)`, `attr("abs:k")`, `hasAttr`  | [JsoupElement.jAttr], [JsoupElement.jHasAttr] (keys ignore case)  |
// | `select(css)`, `selectFirst(css)`      | [JsoupElement.jSelect], [JsoupElement.jSelectFirst] (self included, jsoup value matching) |
// | `parents()`, `children()`, `allElements` | [JsoupElement.jParents], [JsoupElement.jChildren], [JsoupElement.jAllElements] |
// | `Document.title()`, `body()`           | [JsoupDocument.title], [JsoupDocument.body]                       |
//
// Tag facts (block, inline container, void, preserve-whitespace, data, text boundary, known) are copied from
// jsoup 1.24.1's `TagSet.initHtmlDefault` (read from its bytecode). A text node whose parent is a data tag (script,
// style, ...) is what jsoup calls a DataNode: it never counts as text.
//
// Known differences that are left (none seen in the fixtures or the parity corpus):
// - Attribute values: html5lib decodes a legacy entity followed by a non-ASCII letter (`&ampé` -> `&é`) where jsoup
//   1.24.1 keeps it. Text content is decoded identically (jsoup 1.24 also takes the longest legacy prefix there).
// - `<noscript>` inside `<head>`: jsoup moves what is not head content into the body; here it stays in the noscript.
// - `abs:` resolution uses the OkHttp port ([HttpUrl]) instead of java.net.URL. Every importer caller passes the
//   result through OkHttp again, which gives the same canonical URL for any http(s) link.
// - jsoup keeps a lone `\r` in text; html5lib turns CR and CRLF into LF. Every caller splits or collapses on both.
import 'dart:convert';
import 'dart:typed_data';

import 'package:html/dom.dart' as dom;
// ignore: implementation_imports
import 'package:html/src/constants.dart' as html_constants;
import 'package:html/parser.dart' as html_parser;

import '../../domain/kotlin_compat.dart';
import '../charsets.dart';
import '../http_url.dart';

/// The jsoup entry points used by the importer.
abstract final class Jsoup {
  static final Expando<String> _baseUris = Expando<String>('jsoupBaseUri');

  /// `Jsoup.parse(html, baseUri)`.
  static dom.Document parse(String html, [String baseUri = '']) {
    final dom.Document doc = html_parser.parse(html);
    _reparseNoscript(doc);
    String base = baseUri;
    // jsoup's HtmlTreeBuilder.maybeSetBaseUri: the first <base href> wins, resolved against the given base.
    for (final dom.Element el in doc.jAllElements) {
      if (el.jNormalName == 'base' && el.jHasAttr('href')) {
        final String href = _absolute(baseUri, el.jAttr('href'));
        if (href.isNotEmpty) base = href;
        break;
      }
    }
    _baseUris[doc] = base;
    return doc;
  }

  /// `Jsoup.parse(InputStream, null, baseUri)` (jsoup DataUtil): a byte-order mark decides the charset; otherwise the
  /// first 5 KB are read as UTF-8 and a `<meta http-equiv=content-type>` or `<meta charset>` there names it; else
  /// UTF-8. A charset Java does not know is ignored.
  static dom.Document parseBytes(Uint8List bytes, [String baseUri = '']) {
    final ({String name, int skip})? bom = _bom(bytes);
    if (bom != null) {
      final Encoding? enc = JavaCharsets.forName(bom.name);
      return parse(JavaCharsets.decode(bytes.sublist(bom.skip), enc!), baseUri);
    }
    final Uint8List head = bytes.length > 5120 ? bytes.sublist(0, 5120) : bytes;
    final dom.Document first = html_parser.parse(utf8.decode(head, allowMalformed: true));
    String? found;
    for (final dom.Element meta in first.jSelect('meta[http-equiv=content-type], meta[charset]')) {
      if (meta.jHasAttr('http-equiv')) found = charsetFromContentType(meta.jAttr('content'));
      if (found == null && meta.jHasAttr('charset')) found = meta.jAttr('charset');
      if (found != null) break;
    }
    if (found != null) {
      final String cleaned = found.kotlinTrim().replaceAll(RegExp('["\']'), '');
      final Encoding? enc = JavaCharsets.forName(cleaned);
      if (enc != null && enc is! Utf8Codec) return parse(JavaCharsets.decode(bytes, enc), baseUri);
    }
    return parse(utf8.decode(bytes, allowMalformed: true), baseUri);
  }

  static ({String name, int skip})? _bom(Uint8List b) {
    if (b.length >= 4 && b[0] == 0x00 && b[1] == 0x00 && b[2] == 0xFE && b[3] == 0xFF) return (name: 'UTF-32BE', skip: 4);
    if (b.length >= 4 && b[0] == 0xFF && b[1] == 0xFE && b[2] == 0x00 && b[3] == 0x00) return (name: 'UTF-32LE', skip: 4);
    if (b.length >= 2 && b[0] == 0xFE && b[1] == 0xFF) return (name: 'UTF-16BE', skip: 2);
    if (b.length >= 2 && b[0] == 0xFF && b[1] == 0xFE) return (name: 'UTF-16LE', skip: 2);
    if (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) return (name: 'UTF-8', skip: 3);
    return null;
  }

  static final RegExp _charsetPattern = RegExp(r'''\bcharset=\s*(?:["'])?([^\s,;"']*)''', caseSensitive: false);

  /// jsoup `DataUtil.getCharsetFromContentType`.
  static String? charsetFromContentType(String? contentType) {
    if (contentType == null) return null;
    final RegExpMatch? m = _charsetPattern.firstMatch(contentType);
    if (m == null) return null;
    String charset = m.group(1)!.kotlinTrim();
    charset = charset.replaceAll('charset=', '');
    return charset.isEmpty ? null : charset;
  }

  /// The base URI [doc] was parsed with (after any `<base href>`).
  static String baseUriOf(dom.Node node) {
    dom.Node n = node;
    while (n.parentNode != null) {
      n = n.parentNode!;
    }
    return n is dom.Document ? (_baseUris[n] ?? '') : '';
  }

  /// html5lib parses `<noscript>` as raw text (scripting enabled); jsoup parses its content as markup.
  static void _reparseNoscript(dom.Document doc) {
    bool isNoscript(dom.Element el) => el.jNormalName == 'noscript' && el.namespaceUri == _htmlNs;
    final List<dom.Element> work = <dom.Element>[
      for (final dom.Element el in doc.jAllElements)
        if (isNoscript(el)) el,
    ];
    // A noscript inside one is raw text again after the re-parse, so the new ones are queued too.
    while (work.isNotEmpty) {
      final dom.Element ns = work.removeLast();
      if (ns.nodes.isEmpty || ns.nodes.any((dom.Node n) => n is! dom.Text)) continue;
      final String raw = ns.nodes.map((dom.Node n) => (n as dom.Text).data).join();
      if (!raw.contains('<') && !raw.contains('&')) continue;
      final dom.DocumentFragment frag = html_parser.parseFragment(raw, container: 'div');
      ns.nodes.clear();
      for (final dom.Node n in frag.nodes.toList()) {
        ns.nodes.add(n.remove());
        if (n is dom.Element) work.addAll(n.jAllElements.where(isNoscript));
      }
    }
  }

  // ---- entities ---------------------------------------------------------------------------------------------------

  static Set<String>? _base;
  static Map<String, String>? _full;

  /// Names jsoup decodes without a ';' (its "base" set, the HTML legacy list).
  static Set<String> get baseEntities => _base ??= <String>{
        for (final String k in html_constants.entities.keys)
          if (!k.endsWith(';')) k,
      };

  /// Every named entity (without the ';') and its text.
  static Map<String, String> get namedEntities => _full ??= <String, String>{
        for (final MapEntry<String, String> e in html_constants.entities.entries)
          if (e.key.endsWith(';')) e.key.substring(0, e.key.length - 1): e.value,
      };

  static const List<int> _win1252 = <int>[
    0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, //
    0x017D, 0x008F, 0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, //
    0x0153, 0x009D, 0x017E, 0x0178,
  ];

  /// `Parser.unescapeEntities(s, inAttribute)` (jsoup Tokeniser.consumeCharacterReference): `&#N;`, `&#xN;`, a named
  /// entity with ';', a legacy name without one; outside attributes also the longest legacy prefix (`&notit;` ->
  /// `¬it;`). Anything else stays as written.
  static String unescapeEntities(String s, bool inAttribute) {
    if (!s.contains('&')) return s;
    final StringBuffer out = StringBuffer();
    int i = 0;
    final int n = s.length;
    while (i < n) {
      final int amp = s.indexOf('&', i);
      if (amp < 0) {
        out.write(s.substring(i));
        break;
      }
      out.write(s.substring(i, amp));
      i = amp + 1;
      final ({String text, int end})? ref = _charRef(s, i, inAttribute);
      if (ref == null) {
        out.write('&');
      } else {
        out.write(ref.text);
        i = ref.end;
      }
    }
    return out.toString();
  }

  static ({String text, int end})? _charRef(String s, int start, bool inAttribute) {
    final int n = s.length;
    if (start >= n) return null;
    final int c0 = s.codeUnitAt(start);
    if (c0 == 0x09 || c0 == 0x0A || c0 == 0x0D || c0 == 0x0C || c0 == 0x20 || c0 == 0x3C || c0 == 0x26) return null;
    int i = start;
    if (c0 == 0x23) {
      // '#'
      i++;
      bool hex = false;
      if (i < n && (s.codeUnitAt(i) == 0x78 || s.codeUnitAt(i) == 0x58)) {
        hex = true;
        i++;
      }
      final int digitsStart = i;
      while (i < n && (hex ? _isHex(s.codeUnitAt(i)) : _isAsciiDigit(s.codeUnitAt(i)))) {
        i++;
      }
      if (i == digitsStart) return null;
      final String num = s.substring(digitsStart, i);
      if (i < n && s.codeUnitAt(i) == 0x3B) i++;
      int charval = -1;
      final int? parsed = int.tryParse(num, radix: hex ? 16 : 10);
      if (parsed != null && parsed <= 0x7FFFFFFF) charval = parsed; // Integer.valueOf overflows past 2^31-1
      if (charval == -1 || charval > 0x10FFFF || charval == 0) return (text: '\uFFFD', end: i);
      // A surrogate code is kept as a lone surrogate, as jsoup's appendCodePoint does.
      if (charval >= 0x80 && charval < 0x80 + _win1252.length) charval = _win1252[charval - 0x80];
      return (text: String.fromCharCode(charval), end: i);
    }
    // Named: ASCII letters then ASCII digits (CharacterReader.consumeLetterThenDigitSequence).
    while (i < n && _isAsciiAlpha(s.codeUnitAt(i))) {
      i++;
    }
    while (i < n && _isAsciiDigit(s.codeUnitAt(i))) {
      i++;
    }
    String name = s.substring(start, i);
    final bool looksLegit = i < n && s.codeUnitAt(i) == 0x3B;
    final bool found = baseEntities.contains(name) || (namedEntities.containsKey(name) && looksLegit);
    if (!found) {
      if (inAttribute) return null;
      final String prefix = _findPrefix(name);
      if (prefix.isEmpty) return null;
      name = prefix;
      i = start + prefix.length;
    }
    if (inAttribute && i < n) {
      final int c = s.codeUnitAt(i);
      if (_isAsciiAlpha(c) || _isAsciiDigit(c) || c == 0x3D) return null;
    }
    if (i < n && s.codeUnitAt(i) == 0x3B) i++;
    final String text = namedEntities[name] ?? html_constants.entities[name]!;
    return (text: text, end: i);
  }

  /// jsoup `Entities.findPrefix`: the longest legacy entity name [name] starts with, or ''.
  static String _findPrefix(String name) {
    for (int len = name.length; len > 0; len--) {
      final String p = name.substring(0, len);
      if (baseEntities.contains(p)) return p;
    }
    return '';
  }

  static bool _isAsciiDigit(int c) => c >= 0x30 && c <= 0x39;
  static bool _isAsciiAlpha(int c) => (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);
  static bool _isHex(int c) => _isAsciiDigit(c) || (c >= 0x41 && c <= 0x46) || (c >= 0x61 && c <= 0x66);

  /// jsoup `StringUtil.resolve(base, rel)`, through the OkHttp port (see the header).
  static String _absolute(String base, String rel) {
    final String r = rel.replaceAll(RegExp(r'[\x00-\x1f]'), '');
    final String b = base.replaceAll(RegExp(r'[\x00-\x1f]'), '');
    final HttpUrl? baseUrl = HttpUrl.parse(b);
    if (baseUrl != null) {
      final HttpUrl? resolved = baseUrl.resolve(r);
      if (resolved != null) return resolved.toString();
    } else {
      final HttpUrl? abs = HttpUrl.parse(r);
      if (abs != null) return abs.toString();
    }
    // Java's URL failed: jsoup keeps a non-http absolute URI (tel:, mailto:) as written, anything else is "".
    final RegExpMatch? scheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+\-.]*:').firstMatch(r);
    if (scheme != null) {
      final String s = r.substring(0, r.indexOf(':'));
      if (!s.equalsIgnoreCase('http') && !s.equalsIgnoreCase('https')) return r;
    }
    return '';
  }
}

const String _htmlNs = 'http://www.w3.org/1999/xhtml';
const String _svgNs = 'http://www.w3.org/2000/svg';
const String _mathNs = 'http://www.w3.org/1998/Math/MathML';

/// jsoup 1.24.1 Tag options.
abstract final class JsoupTag {
  static const int known = 1, voidTag = 2, block = 4, inlineContainer = 8, preserveWhitespace = 64, rcData = 128;
  static const int data = 256, formSubmittable = 512, textBoundary = 1024;

  static const List<String> _blocks = <String>[
    'html', 'head', 'body', 'frameset', 'script', 'noscript', 'style', 'meta', 'link', 'title', 'frame', 'noframes', //
    'section', 'nav', 'aside', 'hgroup', 'header', 'footer', 'p', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'dialog', //
    'search', 'ul', 'ol', 'pre', 'div', 'blockquote', 'hr', 'address', 'figure', 'figcaption', 'form', 'fieldset', //
    'dl', 'dt', 'dd', 'li', 'table', 'caption', 'thead', 'tfoot', 'tbody', 'colgroup', 'col', 'tr', 'th', 'td', //
    'details', 'menu', 'plaintext', 'template', 'article', 'main', 'center', 'dir', 'applet', 'marquee', 'listing',
  ];
  static const List<String> _inline = <String>[
    'object', 'base', 'font', 'tt', 'i', 'b', 'u', 'big', 'small', 'em', 'strong', 'dfn', 'code', 'samp', 'kbd', //
    'var', 'cite', 'abbr', 'time', 'acronym', 'mark', 'ruby', 'rt', 'rp', 'rtc', 'a', 'img', 'wbr', 'map', 'q', //
    'sub', 'sup', 'bdo', 'iframe', 'embed', 'span', 'input', 'select', 'textarea', 'label', 'audio', 'video', //
    'canvas', 'optgroup', 'option', 'legend', 'datalist', 'keygen', 'output', 'progress', 'meter', 'area', 'param', //
    'source', 'track', 'summary', 'basefont', 'bgsound', 'data', 'bdi', 's', 'strike', 'nobr', 'ins', 'del', //
    'button', 'picture', 'slot', 'rb',
  ];
  static const List<String> _inlineContainers = <String>[
    'title', 'p', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'pre', 'address', 'li', 'th', 'td', 'script', 'style',
  ];
  static const List<String> _void = <String>[
    'meta', 'link', 'base', 'frame', 'img', 'br', 'wbr', 'embed', 'hr', 'input', 'keygen', 'col', 'area', //
    'basefont', 'bgsound', 'param', 'source', 'track',
  ];
  static const List<String> _preserve = <String>['pre', 'listing', 'plaintext', 'title', 'textarea', 'script'];
  static const List<String> _rcData = <String>['title', 'textarea'];
  static const List<String> _data = <String>['iframe', 'noembed', 'noframes', 'script', 'style', 'xmp'];
  static const List<String> _formSubmit = <String>['input', 'keygen', 'object', 'select', 'textarea'];
  static const List<String> _textBoundary = <String>[
    'button', 'input', 'select', 'textarea', 'option', 'output', 'progress', 'meter', 'img', 'picture', 'audio', //
    'video', 'canvas', 'object', 'embed', 'iframe',
  ];

  static final Map<String, int> _html = _build();

  static Map<String, int> _build() {
    final Map<String, int> m = <String, int>{};
    void set(List<String> names, int option) {
      for (final String n in names) {
        m[n] = (m[n] ?? 0) | option | known;
      }
    }

    set(_blocks, block);
    set(_inline, 0);
    set(_inlineContainers, inlineContainer);
    set(_void, voidTag);
    set(_preserve, preserveWhitespace);
    set(_rcData, rcData);
    set(_data, data);
    set(_formSubmit, formSubmittable);
    set(_textBoundary, textBoundary);
    return m;
  }

  static final Expando<int> _cache = Expando<int>('jsoupTagOptions');

  /// The jsoup options of [el]'s tag (0 for a tag jsoup does not know).
  static int of(dom.Element el) => _cache[el] ??= _compute(el);

  static int _compute(dom.Element el) {
    final String name = el.jNormalName;
    switch (el.namespaceUri) {
      case _htmlNs || null:
        return _html[name] ?? 0;
      case _svgNs:
        if (name == 'svg' || name == 'femerge' || name == 'femergenode') return known | block;
        if (name == 'text') return known;
        if (name == 'script') return known | data;
        return 0;
      case _mathNs:
        if (name == 'math') return known | block;
        if (const <String>{'mi', 'mo', 'msup', 'mn', 'mtext'}.contains(name)) return known;
        return 0;
    }
    return 0;
  }

  static bool isBlock(dom.Element el) => of(el) & block != 0;
  static bool isInline(dom.Element el) => of(el) & block == 0;
  static bool isKnown(dom.Element el) => of(el) & known != 0;
  static bool has(dom.Element el, int option) => of(el) & option != 0;
}

/// jsoup's node kinds, read off a package:html node.
abstract final class JsoupNode {
  /// A jsoup TextNode: text that is not inside a data tag.
  static bool isTextNode(dom.Node n) => n is dom.Text && !_inDataTag(n);

  /// A jsoup DataNode: the content of script, style and the other data tags.
  static bool isDataNode(dom.Node n) => n is dom.Text && _inDataTag(n);

  static bool _inDataTag(dom.Text t) {
    final dom.Node? p = t.parentNode;
    return p is dom.Element && JsoupTag.has(p, JsoupTag.data);
  }

  static dom.Node? nextSibling(dom.Node n) {
    final dom.Node? p = n.parentNode;
    if (p == null) return null;
    final int i = p.nodes.indexOf(n);
    return i >= 0 && i + 1 < p.nodes.length ? p.nodes[i + 1] : null;
  }

  static dom.Node? previousSibling(dom.Node n) {
    final dom.Node? p = n.parentNode;
    if (p == null) return null;
    final int i = p.nodes.indexOf(n);
    return i > 0 ? p.nodes[i - 1] : null;
  }

  /// jsoup `StringUtil.isBlank`: empty or only ' ', \t, \n, \f, \r.
  static bool isBlank(String s) {
    for (int i = 0; i < s.length; i++) {
      if (!isWhitespace(s.codeUnitAt(i))) return false;
    }
    return true;
  }

  /// jsoup `StringUtil.isWhitespace`.
  static bool isWhitespace(int c) => c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0C || c == 0x0D;

  /// jsoup `StringUtil.isActuallyWhitespace` (adds U+00A0).
  static bool isActuallyWhitespace(int c) => isWhitespace(c) || c == 0xA0;

  /// jsoup `TextNode.isBlank` on a text or data node.
  static bool isBlankText(dom.Node? n) => n != null && isTextNode(n) && isBlank((n as dom.Text).data);

  /// Java `String.trim()`: strips chars <= U+0020 from both ends.
  static String javaTrim(String s) {
    int start = 0;
    int end = s.length;
    while (start < end && s.codeUnitAt(start) <= 0x20) {
      start++;
    }
    while (end > start && s.codeUnitAt(end - 1) <= 0x20) {
      end--;
    }
    return start == 0 && end == s.length ? s : s.substring(start, end);
  }

  /// jsoup `StringUtil.appendNormalisedWhitespace`.
  static void appendNormalisedWhitespace(StringBuffer accum, String string, bool stripLeading) {
    bool lastWasWhite = false;
    bool reachedNonWhite = false;
    for (final int c in string.runes) {
      if (isActuallyWhitespace(c)) {
        if ((stripLeading && !reachedNonWhite) || lastWasWhite) continue;
        accum.write(' ');
        lastWasWhite = true;
      } else if (c != 0x200B && c != 0xAD) {
        accum.writeCharCode(c);
        lastWasWhite = false;
        reachedNonWhite = true;
      }
    }
  }

  /// jsoup `StringUtil.normaliseWhitespace`.
  static String normaliseWhitespace(String s) {
    final StringBuffer b = StringBuffer();
    appendNormalisedWhitespace(b, s, false);
    return b.toString();
  }
}

/// jsoup Element methods on a package:html element.
extension JsoupElement on dom.Element {
  /// jsoup `normalName()`: the lower-case tag name.
  String get jNormalName => (localName ?? '').toLowerCase();

  /// jsoup `tagName()` (the HTML parser lower-cases every tag name).
  String get jTagName => jNormalName;

  /// jsoup `parent()`: null at the top (the html element's parent is the document).
  dom.Element? get jParent => parent;

  /// jsoup `parents()`: every ancestor element, nearest first.
  List<dom.Element> get jParents {
    final List<dom.Element> out = <dom.Element>[];
    dom.Element? p = parent;
    while (p != null) {
      out.add(p);
      p = p.parent;
    }
    return out;
  }

  /// jsoup `children()`: child elements.
  List<dom.Element> get jChildren => <dom.Element>[
        for (final dom.Node n in nodes)
          if (n is dom.Element) n,
      ];

  /// jsoup `childrenSize()`.
  int get jChildrenSize => nodes.whereType<dom.Element>().length;

  /// jsoup `getAllElements()`: this element and every element under it, in document order.
  List<dom.Element> get jAllElements {
    final List<dom.Element> out = <dom.Element>[];
    _collect(this, out);
    return out;
  }

  /// jsoup `attr(key)` (key ignores case; "" when missing); `abs:key` resolves against the base URI.
  String jAttr(String key) {
    if (key.length > 4 && key.substring(0, 4).toLowerCase() == 'abs:') {
      final String k = key.substring(4);
      final String? raw = _attrIgnoreCase(this, k);
      if (raw == null) return '';
      return Jsoup._absolute(Jsoup.baseUriOf(this), raw);
    }
    return _attrIgnoreCase(this, key) ?? '';
  }

  /// jsoup `hasAttr(key)` (key ignores case; `abs:key` when the attribute resolves to something).
  bool jHasAttr(String key) {
    if (key.length > 4 && key.substring(0, 4).toLowerCase() == 'abs:') {
      final String k = key.substring(4);
      return _attrIgnoreCase(this, k) != null && jAttr(key).isNotEmpty;
    }
    return _attrIgnoreCase(this, key) != null;
  }

  /// jsoup `text()`.
  String get jText {
    final StringBuffer accum = StringBuffer();
    _TextAccumulator(accum).traverse(this);
    return JsoupNode.javaTrim(accum.toString());
  }

  /// jsoup `wholeText()`: every text node's text as written, a `<br>` as "\n".
  String get jWholeText {
    final StringBuffer b = StringBuffer();
    jsoupTraverse(this, (dom.Node n, int depth) {
      if (JsoupNode.isTextNode(n)) {
        b.write((n as dom.Text).data);
      } else if (n is dom.Element && n.jNormalName == 'br') {
        b.write('\n');
      }
      return true;
    }, (dom.Node n, int depth, dom.Node? next) {});
    return b.toString();
  }

  /// jsoup `data()`: the content of data nodes (script, style, ...) and comments under this element.
  String get jData {
    final StringBuffer b = StringBuffer();
    jsoupTraverse(this, (dom.Node n, int depth) {
      if (JsoupNode.isDataNode(n)) {
        b.write((n as dom.Text).data);
      } else if (n is dom.Comment) {
        b.write(n.data ?? '');
      }
      return true;
    }, (dom.Node n, int depth, dom.Node? next) {});
    return b.toString();
  }

  /// jsoup `hasText()`: a non-blank text node somewhere under this element.
  bool get jHasText {
    bool found = false;
    jsoupTraverse(this, (dom.Node n, int depth) {
      if (found) return false;
      if (JsoupNode.isTextNode(n) && !JsoupNode.isBlank((n as dom.Text).data)) found = true;
      return !found;
    }, (dom.Node n, int depth, dom.Node? next) {});
    return found;
  }

  /// jsoup `html()`: the inner HTML, pretty printed the way jsoup's default output settings print it, trimmed.
  String get jHtml {
    if (JsoupTag.has(this, JsoupTag.voidTag) && (namespaceUri == _htmlNs || namespaceUri == null)) return '';
    if (nodes.isEmpty) return '';
    final StringBuffer accum = StringBuffer();
    final _PrettyPrinter printer = _PrettyPrinter(nodes.first, accum);
    for (final dom.Node child in nodes.toList()) {
      printer.traverse(child);
    }
    return JsoupNode.javaTrim(accum.toString());
  }

  /// jsoup `select(css)`: matching elements under (and including) this one, in document order.
  List<dom.Element> jSelect(String css) => JsoupSelector.parse(css).select(this);

  /// jsoup `selectFirst(css)`.
  dom.Element? jSelectFirst(String css) => JsoupSelector.parse(css).selectFirst(this);

  /// jsoup `hasClass(name)` (ignores case).
  bool jHasClass(String name) {
    final String cls = _attrIgnoreCase(this, 'class') ?? '';
    for (final String c in cls.split(RegExp(r'[ \t\n\f\r]+'))) {
      if (c.isNotEmpty && c.equalsIgnoreCase(name)) return true;
    }
    return false;
  }

  /// jsoup `isBlock()`.
  bool get jIsBlock => JsoupTag.isBlock(this);
}

/// jsoup NodeTraversor, iterative: [head] on the way down, [tail] on the way up, [root] included. [head] returning
/// false skips the node's children and its tail (jsoup SKIP_ENTIRELY). [next] is the node's next sibling.
void jsoupTraverse(
  dom.Node root,
  bool Function(dom.Node node, int depth) head,
  void Function(dom.Node node, int depth, dom.Node? next) tail, {
  dom.Node? rootNext,
}) {
  final List<dom.Node> nodes = <dom.Node>[root];
  final List<int> index = <int>[-1];
  final List<dom.Node?> nexts = <dom.Node?>[rootNext];
  if (!head(root, 0)) return;
  while (nodes.isNotEmpty) {
    final dom.Node top = nodes.last;
    final int i = index.last + 1;
    final List<dom.Node> kids = top.nodes;
    if (i < kids.length) {
      index[index.length - 1] = i;
      final dom.Node child = kids[i];
      final dom.Node? next = i + 1 < kids.length ? kids[i + 1] : null;
      if (head(child, nodes.length)) {
        nodes.add(child);
        index.add(-1);
        nexts.add(next);
      }
    } else {
      nodes.removeLast();
      index.removeLast();
      tail(top, nodes.length, nexts.removeLast());
    }
  }
}

void _collect(dom.Element el, List<dom.Element> out) {
  // Iterative pre-order, so a deeply nested page cannot overflow the stack.
  final List<dom.Element> stack = <dom.Element>[el];
  while (stack.isNotEmpty) {
    final dom.Element e = stack.removeLast();
    out.add(e);
    final List<dom.Node> kids = e.nodes;
    for (int i = kids.length - 1; i >= 0; i--) {
      final dom.Node k = kids[i];
      if (k is dom.Element) stack.add(k);
    }
  }
}

String? _attrIgnoreCase(dom.Element el, String key) {
  final String? exact = el.attributes[key];
  if (exact != null) return exact;
  final String lower = key.toLowerCase();
  for (final MapEntry<Object, String> e in el.attributes.entries) {
    if (e.key.toString().toLowerCase() == lower) return e.value;
  }
  return null;
}

/// jsoup Document methods on a package:html document.
extension JsoupDocument on dom.Document {
  /// Every element in the document, in order.
  List<dom.Element> get jAllElements {
    final List<dom.Element> out = <dom.Element>[];
    for (final dom.Node n in nodes) {
      if (n is dom.Element) _collect(n, out);
    }
    return out;
  }

  /// jsoup `Document.select(css)`.
  List<dom.Element> jSelect(String css) {
    final JsoupSelector sel = JsoupSelector.parse(css);
    final List<dom.Element> out = <dom.Element>[];
    for (final dom.Element e in jAllElements) {
      if (sel.matches(e, null)) out.add(e);
    }
    return out;
  }

  /// jsoup `Document.selectFirst(css)`.
  dom.Element? jSelectFirst(String css) {
    final JsoupSelector sel = JsoupSelector.parse(css);
    for (final dom.Element e in jAllElements) {
      if (sel.matches(e, null)) return e;
    }
    return null;
  }

  dom.Element? get _htmlEl {
    for (final dom.Node n in nodes) {
      if (n is dom.Element && n.jNormalName == 'html') return n;
    }
    return null;
  }

  /// jsoup `Document.body()`: the html element's first body or frameset child (null only when there is no html
  /// element, which the HTML parser always makes).
  dom.Element? get jBody {
    final dom.Element? html = _htmlEl;
    if (html == null) return null;
    for (final dom.Element c in html.jChildren) {
      if (c.jNormalName == 'body' || c.jNormalName == 'frameset') return c;
    }
    return null;
  }

  /// jsoup `Document.title()`: the head's first title, whitespace normalised and trimmed; "" when there is none.
  String get jTitle {
    final dom.Element? html = _htmlEl;
    if (html == null) return '';
    dom.Element? head;
    for (final dom.Element c in html.jChildren) {
      if (c.jNormalName == 'head') {
        head = c;
        break;
      }
    }
    final dom.Element? title = head?.jSelectFirst('title');
    return title == null ? '' : JsoupNode.javaTrim(JsoupNode.normaliseWhitespace(title.jText));
  }

  /// jsoup `Document.text()`.
  String get jText {
    final dom.Element? html = _htmlEl;
    return html?.jText ?? '';
  }
}

/// jsoup Element.TextAccumulator (1.24.1).
final class _TextAccumulator {
  _TextAccumulator(this.accum);

  final StringBuffer accum;
  String _tail = ''; // the last char written, StringBuffer cannot be read back cheaply
  bool get _lastIsSpace => _tail == ' ';

  void _write(String s) {
    if (s.isEmpty) return;
    accum.write(s);
    _tail = s[s.length - 1];
  }

  void traverse(dom.Element root) {
    jsoupTraverse(root, (dom.Node n, int depth) {
      _head(n);
      return true;
      // The root's own next sibling only decides a trailing space, which every caller trims (jsoup's text() does too),
      // so it is not looked up: finding it is a scan of the parent's children, and asking for the text of every word of
      // a long paragraph made that quadratic.
    }, (dom.Node n, int depth, dom.Node? next) => _tailOf(n, next));
  }

  void _head(dom.Node node) {
    if (JsoupNode.isTextNode(node)) {
      final String text = (node as dom.Text).data;
      if (_preserveWhitespace(node.parentNode)) {
        _write(text);
      } else {
        final StringBuffer b = StringBuffer();
        JsoupNode.appendNormalisedWhitespace(b, text, accum.isEmpty ? false : _lastIsSpace);
        _write(b.toString());
      }
    } else if (node is dom.Element) {
      if (accum.isNotEmpty && _needsLeadingSeparator(node) && !_lastIsSpace) _write(' ');
    }
  }

  void _tailOf(dom.Node node, dom.Node? next) {
    if (node is! dom.Element) return;
    if (_needsTrailingSeparator(node) &&
        (next != null && (JsoupNode.isTextNode(next) || (next is dom.Element && JsoupTag.isInline(next)))) &&
        !_lastIsSpace) {
      _write(' ');
    }
  }

  static bool _needsLeadingSeparator(dom.Element el) =>
      JsoupTag.isBlock(el) ||
      el.jNormalName == 'br' ||
      (JsoupTag.has(el, JsoupTag.textBoundary) && el.nodes.isNotEmpty && el.jHasText);

  static bool _needsTrailingSeparator(dom.Element el) =>
      JsoupTag.has(el, JsoupTag.textBoundary) || !JsoupTag.isInline(el) || el.jChildren.any(JsoupTag.isBlock);

  /// jsoup `Element.preserveWhitespace(node)`: the node or one of its 5 nearest ancestors is pre, textarea, ...
  static bool _preserveWhitespace(dom.Node? node) {
    if (node is! dom.Element) return false;
    dom.Element? el = node;
    int i = 0;
    do {
      if (JsoupTag.has(el!, JsoupTag.preserveWhitespace)) return true;
      el = el.parent;
      i++;
    } while (i < 6 && el != null);
    return false;
  }
}

/// jsoup Printer.Pretty (1.24.1), the default `html()` output.
final class _PrettyPrinter {
  _PrettyPrinter(this.root, this.accum) {
    dom.Node? n = root;
    while (n != null) {
      if (n is dom.Element && JsoupTag.has(n, JsoupTag.preserveWhitespace)) {
        preserveWhitespace = true;
        break;
      }
      n = n.parentNode;
    }
  }

  final dom.Node root;
  final StringBuffer accum;
  bool preserveWhitespace = false;

  void traverse(dom.Node node) {
    jsoupTraverse(node, (dom.Node n, int depth) {
      _head(n, depth);
      return !(n is dom.Element && _isHtmlVoid(n)); // SKIP_ENTIRELY: no children, no tail
    }, (dom.Node n, int depth, dom.Node? next) {
      if (n is dom.Element) _addTail(n, depth);
    });
  }

  static bool _isHtmlVoid(dom.Element el) =>
      (el.namespaceUri == _htmlNs || el.namespaceUri == null) && JsoupTag.has(el, JsoupTag.voidTag);

  void _head(dom.Node node, int depth) {
    if (JsoupNode.isTextNode(node)) {
      _addText(node as dom.Text, 0, depth);
    } else if (node is dom.Element) {
      _addHead(node, depth);
    } else {
      if (_shouldIndent(node)) _indent(depth);
      _leafHtml(node);
    }
  }

  void _indent(int depth) {
    accum.write('\n');
    accum.write(' ' * (depth < 30 ? depth : 30));
  }

  void _addHead(dom.Element el, int depth) {
    if (_shouldIndent(el)) _indent(depth);
    _outerHtmlHead(el);
    if ((el.namespaceUri == _htmlNs || el.namespaceUri == null) &&
        const <String>{'pre', 'listing', 'textarea'}.contains(el.jNormalName) &&
        el.nodes.isNotEmpty &&
        JsoupNode.isTextNode(el.nodes.first)) {
      final String t = (el.nodes.first as dom.Text).data;
      if (t.startsWith('\n') || t.startsWith('\r')) accum.write('\n');
    }
    if (JsoupTag.has(el, JsoupTag.preserveWhitespace)) preserveWhitespace = true;
  }

  void _addTail(dom.Element el, int depth) {
    if (_shouldIndent(_nextNonBlank(el.nodes.isEmpty ? null : el.nodes.first))) _indent(depth);
    if (el.nodes.isNotEmpty) accum.write('</${el.jTagName}>');
    if (preserveWhitespace && JsoupTag.has(el, JsoupTag.preserveWhitespace)) {
      dom.Element? p = el.parent;
      while (p != null) {
        if (JsoupTag.has(p, JsoupTag.preserveWhitespace)) return;
        p = p.parent;
      }
      preserveWhitespace = false;
    }
  }

  void _addText(dom.Text node, int textOptions, int depth) {
    int options = textOptions;
    if (!preserveWhitespace) {
      options |= 4;
      options = _textTrim(node, options);
      if (!JsoupNode.isBlank(node.data) && _isBlockEl(node.parentNode) && _shouldIndent(node)) _indent(depth);
    }
    _escape(node.data, options | 1);
  }

  int _textTrim(dom.Text node, int options) {
    int o = options;
    if (!_isBlockEl(node.parentNode)) return o;
    final dom.Node? prev = JsoupNode.previousSibling(node);
    dom.Node? next = JsoupNode.nextSibling(node);
    if (!(prev is dom.Element && !_isBlockEl(prev))) {
      if (prev == null || (!JsoupNode.isTextNode(prev) && _shouldIndent(prev))) o |= 8;
    }
    if (next == null || (!JsoupNode.isTextNode(next) && _shouldIndent(next))) {
      o |= 16;
    } else {
      next = _nextNonBlank(next);
      if (next != null && JsoupNode.isTextNode(next)) {
        final String v = (next as dom.Text).data;
        if (v.isNotEmpty && JsoupNode.isWhitespace(v.runes.first)) o |= 16;
      }
    }
    return o;
  }

  bool _shouldIndent(dom.Node? node) {
    if (node == null || identical(node, root) || preserveWhitespace || JsoupNode.isBlankText(node)) return false;
    if (_isBlockEl(node)) return true;
    final dom.Node? prev = _previousNonBlank(node);
    if (_isBlockEl(prev)) return true;
    final dom.Node? parent = node.parentNode;
    if (!_isBlockEl(parent) ||
        (parent is dom.Element && JsoupTag.has(parent, JsoupTag.inlineContainer)) ||
        !_hasNonTextNodes(parent!)) {
      return false;
    }
    return prev == null || (!JsoupNode.isTextNode(prev) && (_isBlockEl(prev) || prev is! dom.Element));
  }

  static bool _isBlockEl(dom.Node? node) {
    if (node is! dom.Element) return false;
    if (node.jNormalName == 'br') return true;
    if (JsoupTag.isBlock(node)) return true;
    return !JsoupTag.isKnown(node) && (node.parentNode is dom.Document || _hasChildBlocks(node));
  }

  static bool _hasChildBlocks(dom.Element el) {
    int i = 0;
    for (final dom.Node c in el.nodes) {
      if (c is! dom.Element) continue;
      if (i >= 5) break;
      if (JsoupTag.isBlock(c) || !JsoupTag.isKnown(c)) return true;
      i++;
    }
    return false;
  }

  static bool _hasNonTextNodes(dom.Node el) {
    int i = 0;
    for (final dom.Node c in el.nodes) {
      if (i >= 5) break;
      if (!JsoupNode.isTextNode(c)) return true;
      i++;
    }
    return false;
  }

  static dom.Node? _previousNonBlank(dom.Node node) {
    dom.Node? p = JsoupNode.previousSibling(node);
    while (JsoupNode.isBlankText(p)) {
      p = JsoupNode.previousSibling(p!);
    }
    return p;
  }

  static dom.Node? _nextNonBlank(dom.Node? node) {
    dom.Node? n = node;
    while (JsoupNode.isBlankText(n)) {
      n = JsoupNode.nextSibling(n!);
    }
    return n;
  }

  static const Set<String> _booleanAttributes = <String>{
    'allowfullscreen', 'async', 'autofocus', 'checked', 'compact', 'declare', 'default', 'defer', 'disabled', //
    'formnovalidate', 'hidden', 'inert', 'ismap', 'itemscope', 'multiple', 'muted', 'nohref', 'noresize', //
    'noshade', 'novalidate', 'nowrap', 'open', 'readonly', 'required', 'reversed', 'seamless', 'selected', //
    'sortable', 'truespeed', 'typemustmatch',
  };

  void _outerHtmlHead(dom.Element el) {
    final String tag = el.jTagName;
    accum.write('<');
    accum.write(tag);
    for (final MapEntry<Object, String> a in el.attributes.entries) {
      final String key = a.key.toString();
      accum.write(' ');
      accum.write(key);
      final bool collapse =
          _booleanAttributes.contains(key.toLowerCase()) && (a.value.isEmpty || a.value.equalsIgnoreCase(key));
      if (!collapse) {
        accum.write('="');
        _escape(a.value, 2);
        accum.write('"');
      }
    }
    final bool isVoid = _isHtmlVoid(el);
    if (el.nodes.isEmpty || isVoid) {
      final bool foreign = !(el.namespaceUri == _htmlNs || el.namespaceUri == null);
      if (foreign && JsoupTag.isKnown(el)) {
        accum.write(' />');
      } else if (isVoid) {
        accum.write('>');
      } else {
        accum.write('></$tag>');
      }
    } else {
      accum.write('>');
    }
  }

  void _leafHtml(dom.Node node) {
    if (node is dom.Comment) {
      accum.write('<!--${node.data ?? ''}-->');
    } else if (node is dom.Text) {
      accum.write(node.data); // a data node is written as is
    } else if (node is dom.DocumentType) {
      accum.write('<!doctype ${node.name ?? ''}>');
    }
  }

  /// jsoup `Entities.escape` in base mode, UTF-8: options 1 text, 2 attribute, 4 normalise, 8 trim leading,
  /// 16 trim trailing.
  void _escape(String s, int options) {
    bool lastWasWhite = false;
    bool reachedNonWhite = false;
    bool pendingSpace = false;
    int i = 0;
    while (i < s.length) {
      final int c = _codePointAt(s, i);
      final int width = c > 0xFFFF ? 2 : 1;
      if (options & 4 != 0) {
        if (JsoupNode.isWhitespace(c)) {
          if (options & 8 != 0 && !reachedNonWhite) {
          } else if (lastWasWhite) {
          } else if (options & 16 != 0) {
            pendingSpace = true;
          } else {
            accum.write(' ');
            lastWasWhite = true;
          }
          i += width;
          continue;
        }
        lastWasWhite = false;
        reachedNonWhite = true;
        if (pendingSpace) {
          accum.write(' ');
          pendingSpace = false;
        }
      }
      _appendEscaped(c, options);
      i += width;
    }
  }

  static int _codePointAt(String s, int i) {
    final int c = s.codeUnitAt(i);
    if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
      final int d = s.codeUnitAt(i + 1);
      if (d >= 0xDC00 && d <= 0xDFFF) return 0x10000 + ((c - 0xD800) << 10) + (d - 0xDC00);
    }
    return c;
  }

  void _appendEscaped(int c, int options) {
    if (c >= 0x10000) {
      accum.writeCharCode(c);
      return;
    }
    switch (c) {
      case 0x26:
        accum.write('&amp;');
      case 0xA0:
        accum.write('&nbsp;');
      case 0x3C:
        accum.write('&lt;');
      case 0x3E:
        accum.write('&gt;');
      case 0x22:
        accum.write(options & 2 != 0 ? '&quot;' : '"');
      case 0x27:
        accum.write(options & 2 != 0 && options & 1 != 0 ? '&apos;' : "'");
      case 0x09 || 0x0A || 0x0D:
        accum.writeCharCode(c);
      default:
        if (c < 0x20 || (c >= 0xD800 && c <= 0xDFFF)) {
          accum.write('&#x${c.toRadixString(16)};');
        } else {
          accum.writeCharCode(c);
        }
    }
  }
}

/// The subset of jsoup's CSS selectors the importer uses: groups (`a, b`), descendant (` `) and child (`>`)
/// combinators, and compounds of `tag`, `*`, `.class`, `#id`, `[attr]`, `[attr=v]`, `[attr^=v]`, `[attr$=v]`,
/// `[attr*=v]`. Values match the jsoup way: `=` ignores case against the trimmed attribute, the others compare
/// lower-cased text; class names ignore case.
final class JsoupSelector {
  JsoupSelector._(this._groups);

  final List<List<_Step>> _groups;

  static final Map<String, JsoupSelector> _cache = <String, JsoupSelector>{};

  static JsoupSelector parse(String css) {
    final JsoupSelector? hit = _cache[css];
    if (hit != null) return hit;
    final List<List<_Step>> groups = <List<_Step>>[];
    for (final String group in _splitTop(css, ',')) {
      final List<_Step> steps = <_Step>[];
      final _Reader r = _Reader(group.trim());
      String combinator = '';
      while (!r.atEnd) {
        final bool hadSpace = r.skipSpaces();
        if (r.atEnd) break;
        if (r.peek == '>') {
          r.pos++;
          r.skipSpaces();
          combinator = '>';
        } else if (steps.isNotEmpty && hadSpace) {
          combinator = ' ';
        }
        steps.add(_Step(steps.isEmpty ? '' : combinator, _Compound.read(r)));
        combinator = '';
      }
      if (steps.isEmpty) throw FormatException('Empty selector', css);
      groups.add(steps);
    }
    final JsoupSelector sel = JsoupSelector._(groups);
    if (_cache.length < 256) _cache[css] = sel;
    return sel;
  }

  static List<String> _splitTop(String s, String sep) {
    final List<String> out = <String>[];
    int depth = 0;
    String? quote;
    int start = 0;
    for (int i = 0; i < s.length; i++) {
      final String c = s[i];
      if (quote != null) {
        if (c == quote) quote = null;
      } else if (c == '"' || c == "'") {
        quote = c;
      } else if (c == '[' || c == '(') {
        depth++;
      } else if (c == ']' || c == ')') {
        depth--;
      } else if (c == sep && depth == 0) {
        out.add(s.substring(start, i));
        start = i + 1;
      }
    }
    out.add(s.substring(start));
    return out;
  }

  /// Matches under (and including) [root], in document order.
  List<dom.Element> select(dom.Element root) {
    final List<dom.Element> out = <dom.Element>[];
    for (final dom.Element e in root.jAllElements) {
      if (matches(e, root)) out.add(e);
    }
    return out;
  }

  dom.Element? selectFirst(dom.Element root) {
    for (final dom.Element e in root.jAllElements) {
      if (matches(e, root)) return e;
    }
    return null;
  }

  /// [root] bounds the ancestors a combinator may use (null: the whole document).
  bool matches(dom.Element el, dom.Element? root) {
    for (final List<_Step> steps in _groups) {
      if (_matchFrom(steps, steps.length - 1, el, root)) return true;
    }
    return false;
  }

  static bool _matchFrom(List<_Step> steps, int index, dom.Element el, dom.Element? root) {
    final _Step step = steps[index];
    if (!step.compound.matches(el)) return false;
    if (index == 0) return true;
    if (step.combinator == '>') {
      if (identical(el, root)) return false;
      final dom.Element? p = el.parent;
      return p != null && _matchFrom(steps, index - 1, p, root);
    }
    if (identical(el, root)) return false;
    dom.Element? p = el.parent;
    while (p != null) {
      if (_matchFrom(steps, index - 1, p, root)) return true;
      if (identical(p, root)) break;
      p = p.parent;
    }
    return false;
  }
}

final class _Step {
  _Step(this.combinator, this.compound);

  final String combinator;
  final _Compound compound;
}

final class _Reader {
  _Reader(this.s);

  final String s;
  int pos = 0;

  bool get atEnd => pos >= s.length;
  String get peek => s[pos];

  bool skipSpaces() {
    final int start = pos;
    while (!atEnd && ' \t\n\r\f'.contains(peek)) {
      pos++;
    }
    return pos > start;
  }

  String readIdent() {
    final int start = pos;
    while (!atEnd && RegExp(r'[A-Za-z0-9_\-:|]').hasMatch(peek) || (!atEnd && peek.codeUnitAt(0) > 0x7F)) {
      pos++;
    }
    return s.substring(start, pos);
  }
}

final class _Attr {
  _Attr(this.key, this.op, this.value);

  final String key;
  final String op;
  final String value;

  bool matches(dom.Element el) {
    final String? v = _attrIgnoreCase(el, key);
    if (v == null) return false;
    switch (op) {
      case '':
        return true;
      case '=':
        return value.equalsIgnoreCase(JsoupNode.javaTrim(v));
      case '^=':
        return v.kotlinLowercase().startsWith(value);
      case r'$=':
        return v.kotlinLowercase().endsWith(value);
      case '*=':
        return v.kotlinLowercase().contains(value);
      case '!=':
        return !value.equalsIgnoreCase(JsoupNode.javaTrim(v));
    }
    return false;
  }
}

final class _Compound {
  _Compound(this.tag, this.classes, this.ids, this.attrs);

  final String? tag;
  final List<String> classes;
  final List<String> ids;
  final List<_Attr> attrs;

  static _Compound read(_Reader r) {
    String? tag;
    final List<String> classes = <String>[];
    final List<String> ids = <String>[];
    final List<_Attr> attrs = <_Attr>[];
    if (!r.atEnd && r.peek == '*') {
      r.pos++;
    } else if (!r.atEnd && RegExp('[A-Za-z]').hasMatch(r.peek)) {
      tag = r.readIdent().kotlinLowercase();
    }
    while (!r.atEnd) {
      final String c = r.peek;
      if (c == '.') {
        r.pos++;
        classes.add(r.readIdent());
      } else if (c == '#') {
        r.pos++;
        ids.add(r.readIdent());
      } else if (c == '[') {
        final int close = r.s.indexOf(']', r.pos);
        if (close < 0) throw FormatException('Unclosed [', r.s);
        attrs.add(_parseAttr(r.s.substring(r.pos + 1, close)));
        r.pos = close + 1;
      } else {
        break;
      }
    }
    if (tag == null && classes.isEmpty && ids.isEmpty && attrs.isEmpty && (r.atEnd || r.peek != '*')) {
      if (!r.atEnd && !' \t\n\r\f>'.contains(r.peek)) throw FormatException('Could not parse selector', r.s);
    }
    return _Compound(tag, classes, ids, attrs);
  }

  static _Attr _parseAttr(String body) {
    final RegExpMatch? m = RegExp(r'^\s*([^\s=^$*!~]+)\s*(?:([\^$*!]?=)\s*(.*?))?\s*$').firstMatch(body);
    if (m == null) throw FormatException('Bad attribute selector', body);
    final String key = m.group(1)!.kotlinTrim().kotlinLowercase();
    final String op = m.group(2) ?? '';
    String value = m.group(3) ?? '';
    if (value.length >= 2 &&
        ((value.startsWith('"') && value.endsWith('"')) || (value.startsWith("'") && value.endsWith("'")))) {
      value = value.substring(1, value.length - 1);
    }
    // jsoup normalises the value: trimmed and lower-cased (for '=', compared ignoring case anyway).
    value = op == '=' || op == '!=' ? JsoupNode.javaTrim(value) : JsoupNode.javaTrim(value).kotlinLowercase();
    return _Attr(key, op, value);
  }

  bool matches(dom.Element el) {
    if (tag != null && el.jNormalName != tag) return false;
    for (final String c in classes) {
      if (!el.jHasClass(c)) return false;
    }
    for (final String id in ids) {
      if ((_attrIgnoreCase(el, 'id') ?? '') != id) return false;
    }
    for (final _Attr a in attrs) {
      if (!a.matches(el)) return false;
    }
    return true;
  }
}
