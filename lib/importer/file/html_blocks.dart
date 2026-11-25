// A stand-in for jsoup's StreamParser.selectNext(css) as HtmlFormats uses it: each finished block of a page, one at a
// time, without building the page.
//
// jsoup builds the page as it reads and hands over an element as soon as the tree builder closes it; HtmlFormats then
// drops everything before it and empties it, so memory is one recipe, not the file. package:html cannot parse
// incrementally, so this reads the page with a small HTML tokenizer (tags, attributes, comments, raw-text elements
// such as script and style, so a "</div>" in a script or comment never closes anything), keeps the stack of open
// elements with the HTML5 rules that decide when a div is closed (an end tag closes it only when it is in scope,
// "special" elements stop an unmatched end tag, formatting end tags such as </b> never close a block, </body> and
// </html> close nothing, unknown table parts outside a table are ignored), and cuts each block's text out of the
// stream when it closes. That text alone is then parsed with package:html ([Jsoup.parse]) and the block element is
// returned. A block inside another one is handed over first; the outer one then holds the inner one emptied and
// nothing that came before it, as after jsoup's removals.
//
// Known differences from jsoup's tree builder (none seen in real exports): foster parenting in tables and the adoption
// agency's re-parenting are not modelled, so badly misnested markup around a block can end the block at a different
// place; and a block's own text is parsed on its own, not in the context of the page around it.
import 'dart:typed_data';

import 'package:html/dom.dart' as dom;

import '../jsoup/jsoup.dart';
import 'java_io.dart';

/// One open element.
final class _Open {
  _Open(this.name, this.isBlock, this.startTag, this.offset);

  final String name;
  final bool isBlock;

  /// The start tag as written, when the element is inside a block (null outside).
  final String? startTag;

  /// Where [startTag] begins in the block text.
  int offset;
}

/// Kotlin's `StreamParser(Parser.htmlParser()).parse(reader, "")` + `selectNext(css)` for a `tag.class` selector.
final class HtmlBlockStream {
  HtmlBlockStream(this._reader, String css) {
    final int dot = css.indexOf('.');
    _tag = css.substring(0, dot).toLowerCase();
    _cls = css.substring(dot + 1);
    _css = css;
  }

  final Reader _reader;
  late final String _tag;
  late final String _cls;
  late final String _css;
  final Uint16List _buf = Uint16List(32 * 1024);
  bool _eof = false;
  final List<String> _done = <String>[];

  final List<_Open> _stack = <_Open>[];
  int _blocks = 0; // open blocks
  StringBuffer _text = StringBuffer(); // the outermost open block's text so far

  // tokenizer state
  int _state = _data;
  final StringBuffer _tagText = StringBuffer();
  final StringBuffer _name = StringBuffer();
  bool _endTag = false;
  bool _selfClosing = false;
  final StringBuffer _attrName = StringBuffer();
  final StringBuffer _attrValue = StringBuffer();
  String? _classValue;
  bool _attrIsClass = false;
  String? _rawEnd; // in script, style, ...: the end tag that ends it
  final StringBuffer _rawEndBuf = StringBuffer();
  int _dashes = 0;

  static const int _data = 0, _tagOpen = 1, _endTagOpen = 2, _tagName = 3, _beforeAttr = 4, _attrNameS = 5;
  static const int _afterAttrName = 6, _beforeValue = 7, _valueDq = 8, _valueSq = 9, _valueUq = 10, _afterValue = 11;
  static const int _selfClosingS = 12, _markup = 13, _commentStart = 14, _comment = 15, _bogus = 16, _raw = 17;
  static const int _rawLt = 18, _rawEndOpen = 19, _plaintext = 20, _markupDash = 21;

  /// The next finished block, or null at the end of the page.
  dom.Element? next() {
    while (_done.isEmpty) {
      if (_eof) return null;
      final int n = _reader.read(_buf, 0, _buf.length);
      if (n < 0) {
        _eof = true;
        _finish();
      } else {
        _scan(String.fromCharCodes(_buf, 0, n));
      }
    }
    final String html = _done.removeAt(0);
    final dom.Element? body = Jsoup.parse(html).body;
    if (body == null) return next();
    for (final dom.Node n in body.nodes) {
      if (n is dom.Element && JsoupSelector.parse(_css).matches(n, null)) return n;
    }
    return body.jSelectFirst(_css) ?? next();
  }

  bool _isSpace(int c) => c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0C || c == 0x0D;

  bool _isAlpha(int c) => (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);

  void _scan(String s) {
    int flushFrom = 0;
    for (int i = 0; i < s.length; i++) {
      final int c = s.codeUnitAt(i);
      switch (_state) {
        case _data:
          if (c == 0x3C) {
            _state = _tagOpen;
            _tagText
              ..clear()
              ..writeCharCode(c);
          }
        case _plaintext:
          break;
        case _tagOpen:
          _tagText.writeCharCode(c);
          if (c == 0x21) {
            _state = _markup;
          } else if (c == 0x2F) {
            _state = _endTagOpen;
          } else if (_isAlpha(c)) {
            _startToken(false, c);
          } else if (c == 0x3F) {
            _state = _bogus;
          } else {
            _state = _data;
            if (c == 0x3C) {
              _state = _tagOpen;
              _tagText
                ..clear()
                ..writeCharCode(c);
            }
          }
        case _endTagOpen:
          _tagText.writeCharCode(c);
          if (_isAlpha(c)) {
            _startToken(true, c);
          } else if (c == 0x3E) {
            _state = _data;
          } else {
            _state = _bogus;
          }
        case _tagName:
          _tagText.writeCharCode(c);
          if (_isSpace(c)) {
            _state = _beforeAttr;
          } else if (c == 0x2F) {
            _state = _selfClosingS;
          } else if (c == 0x3E) {
            flushFrom = _emitTag(s, i, flushFrom);
          } else {
            _name.writeCharCode(c >= 0x41 && c <= 0x5A ? c + 0x20 : c);
          }
        case _beforeAttr:
          _tagText.writeCharCode(c);
          if (_isSpace(c)) {
            // stay
          } else if (c == 0x2F) {
            _state = _selfClosingS;
          } else if (c == 0x3E) {
            flushFrom = _emitTag(s, i, flushFrom);
          } else {
            _newAttr(c);
          }
        case _attrNameS:
          _tagText.writeCharCode(c);
          if (_isSpace(c)) {
            _endAttrName();
            _state = _afterAttrName;
          } else if (c == 0x2F) {
            _endAttrName();
            _state = _selfClosingS;
          } else if (c == 0x3D) {
            _endAttrName();
            _state = _beforeValue;
          } else if (c == 0x3E) {
            _endAttrName();
            flushFrom = _emitTag(s, i, flushFrom);
          } else {
            _attrName.writeCharCode(c >= 0x41 && c <= 0x5A ? c + 0x20 : c);
          }
        case _afterAttrName:
          _tagText.writeCharCode(c);
          if (_isSpace(c)) {
            // stay
          } else if (c == 0x2F) {
            _state = _selfClosingS;
          } else if (c == 0x3D) {
            _state = _beforeValue;
          } else if (c == 0x3E) {
            flushFrom = _emitTag(s, i, flushFrom);
          } else {
            _newAttr(c);
          }
        case _beforeValue:
          _tagText.writeCharCode(c);
          if (_isSpace(c)) {
            // stay
          } else if (c == 0x22) {
            _state = _valueDq;
          } else if (c == 0x27) {
            _state = _valueSq;
          } else if (c == 0x3E) {
            _endAttrValue();
            flushFrom = _emitTag(s, i, flushFrom);
          } else {
            _attrChar(c);
            _state = _valueUq;
          }
        case _valueDq || _valueSq:
          _tagText.writeCharCode(c);
          if ((_state == _valueDq && c == 0x22) || (_state == _valueSq && c == 0x27)) {
            _endAttrValue();
            _state = _afterValue;
          } else {
            _attrChar(c);
          }
        case _valueUq:
          _tagText.writeCharCode(c);
          if (_isSpace(c)) {
            _endAttrValue();
            _state = _beforeAttr;
          } else if (c == 0x3E) {
            _endAttrValue();
            flushFrom = _emitTag(s, i, flushFrom);
          } else {
            _attrChar(c);
          }
        case _afterValue:
          _tagText.writeCharCode(c);
          if (_isSpace(c)) {
            _state = _beforeAttr;
          } else if (c == 0x2F) {
            _state = _selfClosingS;
          } else if (c == 0x3E) {
            flushFrom = _emitTag(s, i, flushFrom);
          } else {
            _newAttr(c);
          }
        case _selfClosingS:
          _tagText.writeCharCode(c);
          if (c == 0x3E) {
            _selfClosing = true;
            flushFrom = _emitTag(s, i, flushFrom);
          } else {
            _state = _beforeAttr;
            if (!_isSpace(c) && c != 0x2F) _newAttr(c);
          }
        case _markup:
          if (c == 0x2D) {
            _state = _markupDash;
          } else {
            _state = c == 0x3E ? _data : _bogus;
          }
        case _markupDash:
          _state = c == 0x2D ? _commentStart : (c == 0x3E ? _data : _bogus);
        case _commentStart:
          // "<!-->" and "<!--->" end at once.
          if (c == 0x3E) {
            _state = _data;
          } else if (c == 0x2D) {
            _dashes = 1;
            _state = _comment;
          } else {
            _dashes = 0;
            _state = _comment;
          }
        case _comment:
          if (c == 0x2D) {
            _dashes++;
          } else if (c == 0x3E && _dashes >= 2) {
            _state = _data;
          } else if (c == 0x21 && _dashes >= 2) {
            // "--!>" ends it too; keep the count for the next character
          } else {
            _dashes = 0;
          }
        case _bogus:
          if (c == 0x3E) _state = _data;
        case _raw:
          if (c == 0x3C) _state = _rawLt;
        case _rawLt:
          if (c == 0x2F) {
            _state = _rawEndOpen;
            _rawEndBuf.clear();
            _tagText
              ..clear()
              ..write('</');
          } else if (c != 0x3C) {
            _state = _raw;
          }
        case _rawEndOpen:
          final String want = _rawEnd!;
          final int at = _rawEndBuf.length;
          if (at < want.length && (c | 0x20) == want.codeUnitAt(at)) {
            _rawEndBuf.writeCharCode(c);
            _tagText.writeCharCode(c);
          } else if (at == want.length && (_isSpace(c) || c == 0x2F || c == 0x3E)) {
            _tagText.writeCharCode(c);
            _endTag = true;
            _selfClosing = false;
            _classValue = null;
            _name
              ..clear()
              ..write(want);
            _rawEnd = null;
            if (c == 0x3E) {
              flushFrom = _emitTag(s, i, flushFrom);
            } else {
              _state = c == 0x2F ? _selfClosingS : _beforeAttr;
            }
          } else {
            _state = c == 0x3C ? _rawLt : _raw;
          }
      }
    }
    if (_blocks > 0 && flushFrom < s.length) _text.write(s.substring(flushFrom));
  }

  void _startToken(bool end, int c) {
    _endTag = end;
    _selfClosing = false;
    _classValue = null;
    _name
      ..clear()
      ..writeCharCode(c >= 0x41 && c <= 0x5A ? c + 0x20 : c);
    _state = _tagName;
  }

  void _newAttr(int c) {
    _attrName
      ..clear()
      ..writeCharCode(c >= 0x41 && c <= 0x5A ? c + 0x20 : c);
    _attrValue.clear();
    _attrIsClass = false;
    _state = _attrNameS;
  }

  void _endAttrName() {
    _attrIsClass = !_endTag && _attrName.toString() == 'class' && _classValue == null;
    if (_attrIsClass) _classValue = '';
  }

  void _attrChar(int c) {
    if (_attrIsClass) _attrValue.writeCharCode(c);
  }

  void _endAttrValue() {
    if (_attrIsClass) _classValue = Jsoup.unescapeEntities(_attrValue.toString(), true);
    _attrIsClass = false;
  }

  static const Set<String> _void = <String>{
    'area', 'base', 'basefont', 'bgsound', 'br', 'col', 'embed', 'frame', 'hr', 'image', 'img', 'input', 'keygen', //
    'link', 'meta', 'param', 'source', 'track', 'wbr',
  };
  static const Set<String> _rawText = <String>{'script', 'style', 'xmp', 'iframe', 'noembed', 'noframes', 'textarea', 'title'};
  static const Set<String> _special = <String>{
    'address', 'applet', 'area', 'article', 'aside', 'base', 'basefont', 'bgsound', 'blockquote', 'body', 'br', //
    'button', 'caption', 'center', 'col', 'colgroup', 'dd', 'details', 'dir', 'div', 'dl', 'dt', 'embed', 'fieldset', //
    'figcaption', 'figure', 'footer', 'form', 'frame', 'frameset', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'head', //
    'header', 'hgroup', 'hr', 'html', 'iframe', 'img', 'input', 'keygen', 'li', 'link', 'listing', 'main', 'marquee', //
    'menu', 'meta', 'nav', 'noembed', 'noframes', 'noscript', 'object', 'ol', 'p', 'param', 'plaintext', 'pre', //
    'script', 'search', 'section', 'select', 'source', 'style', 'summary', 'table', 'tbody', 'td', 'template', //
    'textarea', 'tfoot', 'th', 'thead', 'title', 'tr', 'track', 'ul', 'wbr', 'xmp',
  };
  static const Set<String> _scopeLimits = <String>{
    'applet', 'caption', 'html', 'table', 'td', 'th', 'marquee', 'object', 'template', 'svg', 'math',
  };
  static const Set<String> _formatting = <String>{
    'a', 'b', 'big', 'code', 'em', 'font', 'i', 'nobr', 's', 'small', 'strike', 'strong', 'tt', 'u',
  };
  static const Set<String> _closesP = <String>{
    'address', 'article', 'aside', 'blockquote', 'center', 'details', 'dialog', 'dir', 'div', 'dl', 'fieldset', //
    'figcaption', 'figure', 'footer', 'header', 'hgroup', 'main', 'menu', 'nav', 'ol', 'p', 'search', 'section', //
    'summary', 'ul', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'pre', 'listing', 'form', 'plaintext', 'table', 'hr', 'xmp',
  };
  static const Set<String> _tableParts = <String>{'caption', 'col', 'colgroup', 'tbody', 'td', 'tfoot', 'th', 'thead', 'tr'};
  static const Set<String> _headings = <String>{'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};

  /// The index of the nearest open [name] within [limits] (scope), or -1.
  int _inScope(bool Function(String name) match, Set<String> limits) {
    for (int i = _stack.length - 1; i >= 0; i--) {
      final String n = _stack[i].name;
      if (match(n)) return i;
      if (limits.contains(n)) return -1;
    }
    return -1;
  }

  bool get _inForeign => _stack.any((_Open o) => o.name == 'svg' || o.name == 'math');

  /// Handles the tag that ends at [i]; returns where the block text still to be copied starts.
  int _emitTag(String s, int i, int flushFrom) {
    _state = _data;
    final String name = _name.toString();
    final String tagText = _tagText.toString();
    int from = flushFrom;
    // The text up to and including this tag belongs to every open block.
    if (_blocks > 0) {
      _text.write(s.substring(from, i + 1));
      from = i + 1;
    }
    if (_endTag) {
      _end(name, tagText.length);
    } else {
      final bool wasIn = _blocks > 0;
      _start(name, tagText);
      if (!wasIn && _blocks > 0) from = i + 1; // the block's text began with its start tag
    }
    if (!_endTag) {
      if (name == 'plaintext') {
        _state = _plaintext;
      } else if (_rawText.contains(name)) {
        _rawEnd = name;
        _state = _raw;
      }
    }
    return from;
  }

  /// Pops down to and including [index]. The element at [index] is the one the tag names; a block above it is closed
  /// by an end tag that is not its own, so that tag ([dropTail] characters) is not part of the block.
  void _popTo(int index, {int dropTail = 0}) {
    while (_stack.length > index) {
      final bool target = _stack.length - 1 == index;
      final _Open o = _stack.removeLast();
      if (o.isBlock) _closeBlock(o, target ? 0 : dropTail);
    }
  }

  void _start(String name, String tagText) {
    if (name == 'html' || name == 'body' || name == 'head') return;
    if (_tableParts.contains(name) && !_stack.any((_Open o) => o.name == 'table')) return;
    if (_closesP.contains(name)) {
      final int p = _inScope((String n) => n == 'p', <String>{..._scopeLimits, 'button'});
      if (p >= 0) _popTo(p);
    }
    if (_headings.contains(name) && _stack.isNotEmpty && _headings.contains(_stack.last.name)) _popTo(_stack.length - 1);
    if (name == 'li' || name == 'dd' || name == 'dt') {
      final Set<String> same = name == 'li' ? const <String>{'li'} : const <String>{'dd', 'dt'};
      for (int k = _stack.length - 1; k >= 0; k--) {
        final String n = _stack[k].name;
        if (same.contains(n)) {
          _popTo(k);
          break;
        }
        if (_special.contains(n) && n != 'address' && n != 'div' && n != 'p') break;
      }
    }
    if ((name == 'option' || name == 'optgroup') && _stack.isNotEmpty && _stack.last.name == 'option') {
      _popTo(_stack.length - 1);
    }
    if (_void.contains(name)) return;
    if (_selfClosing && (_inForeign || name == 'svg' || name == 'math')) return;
    final bool isBlock = name == _tag && _hasClass(_classValue);
    if (isBlock) {
      if (_blocks == 0) {
        _text = StringBuffer(tagText);
      }
      _blocks++;
    }
    final bool inside = _blocks > 0;
    _stack.add(_Open(name, isBlock, inside ? tagText : null, inside ? _text.length - tagText.length : 0));
  }

  bool _hasClass(String? value) {
    if (value == null) return false;
    for (final String c in value.split(RegExp('[ \t\n\f\r]+'))) {
      if (c.isNotEmpty && c.toLowerCase() == _cls.toLowerCase()) return true;
    }
    return false;
  }

  void _end(String name, int tagLength) {
    if (name == 'html' || name == 'body' || name == 'br') return;
    if (name == 'p') {
      final int p = _inScope((String n) => n == 'p', <String>{..._scopeLimits, 'button'});
      if (p >= 0) _popTo(p, dropTail: tagLength);
      return;
    }
    if (name == 'li') {
      final int k = _inScope((String n) => n == 'li', <String>{..._scopeLimits, 'ol', 'ul'});
      if (k >= 0) _popTo(k, dropTail: tagLength);
      return;
    }
    if (_headings.contains(name)) {
      final int k = _inScope(_headings.contains, _scopeLimits);
      if (k >= 0) _popTo(k, dropTail: tagLength);
      return;
    }
    if (_formatting.contains(name)) {
      final int k = _inScope((String n) => n == name, _scopeLimits);
      if (k < 0) return;
      // A special element above it (a block, say) stays open: the formatting element alone goes.
      final bool furthestBlock = _stack.sublist(k + 1).any((_Open o) => _special.contains(o.name));
      if (furthestBlock) {
        _stack.removeAt(k);
      } else {
        _popTo(k, dropTail: tagLength);
      }
      return;
    }
    if (_special.contains(name)) {
      final Set<String> limits = name == 'table' ? const <String>{'html', 'table', 'template'} : _scopeLimits;
      final int k = _inScope((String n) => n == name, limits);
      if (k >= 0) _popTo(k, dropTail: tagLength);
      return;
    }
    // Any other end tag: the nearest open element of that name, unless a special one stands before it.
    for (int k = _stack.length - 1; k >= 0; k--) {
      final String n = _stack[k].name;
      if (n == name) {
        _popTo(k, dropTail: tagLength);
        return;
      }
      if (_special.contains(n)) return;
    }
  }

  /// [o] has just been closed; [dropTail]: the last that many characters of the text are the end tag that closed an
  /// element further out, not this one's own.
  void _closeBlock(_Open o, int dropTail) {
    final String all = _text.toString();
    _done.add(all.substring(o.offset, all.length - dropTail));
    _blocks--;
    if (_blocks == 0) {
      _text = StringBuffer();
      return;
    }
    // The outer block keeps this one, emptied, and nothing that came before it: the start tags of the elements between
    // the outermost block and this one stay, their earlier contents go.
    final StringBuffer rebuilt = StringBuffer();
    for (final _Open e in _stack) {
      final String? tag = e.startTag;
      if (tag == null) continue;
      e.offset = rebuilt.length;
      rebuilt.write(tag);
    }
    rebuilt
      ..write(o.startTag)
      ..write('</$_tag>')
      // The end tag that closed it from further out still closes that element in the outer block's text.
      ..write(all.substring(all.length - dropTail));
    _text = rebuilt;
  }

  void _finish() {
    // Whatever was cut off inside a tag is text of the open blocks already.
    _popTo(0);
  }
}
