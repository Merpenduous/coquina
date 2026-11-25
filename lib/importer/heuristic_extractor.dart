// Port of importer/HeuristicExtractor.kt: last resort for blogs with no structured data. An "Ingredients" heading
// followed by a list, and an "Instructions / Directions / Method" heading followed by a list or paragraphs.
import 'package:html/dom.dart' as dom;

import '../domain/kotlin_compat.dart';
import 'extracted.dart';
import 'jsoup/jsoup.dart';
import 'text_utils.dart';
import 'work.dart';

/// Kotlin `HeuristicExtractor`.
abstract final class HeuristicExtractor {
  // Inline (?i): ASCII folding only; Java's \b.
  static String _ci(String text) => text.replaceAllMapped(RegExp('[a-z]'), (Match m) {
        final String c = m.group(0)!;
        return '[$c${c.toUpperCase()}]';
      });
  static const String _wb = JavaRegex.wordBoundary;

  static final RegExp _ingredientWord = RegExp('$_wb${_ci('ingredients?')}$_wb', unicode: true);
  static final RegExp _stepsWord =
      RegExp('$_wb(${_ci('instructions?|directions?|method|preparation|steps')})$_wb', unicode: true);
  static final RegExp _stopWord = RegExp(
      '^(${_ci('notes?|nutrition|tips?|equipment|comments?|related|you may also like|reviews?')})$_wb',
      unicode: true);
  static const Set<String> _headingTags = <String>{'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};
  static const int _maxItems = 100;
  static const int _maxHeading = 60;

  static Extracted? extract(dom.Document doc, String pageUrl, [Work? work]) {
    final Work w = work ?? Work();
    final dom.Element? body = doc.jBody;
    if (body == null) return null;
    final List<dom.Element> all = body.jAllElements;
    bool isHeadingLike(dom.Element el) => _isHeadingLike(el, w);
    dom.Element? ingredientHeading;
    for (final dom.Element it in all) {
      if (isHeadingLike(it) && _ingredientWord.hasMatch(it.jText)) {
        ingredientHeading = it;
        break;
      }
    }
    dom.Element? stepsHeading;
    for (final dom.Element it in all) {
      if (isHeadingLike(it) && _stepsWord.hasMatch(it.jText) && !_ingredientWord.hasMatch(it.jText)) {
        stepsHeading = it;
        break;
      }
    }

    final (List<String>, List<String?>) ing = ingredientHeading != null
        ? _collect(all, ingredientHeading, w, false, (dom.Element h) => _stepsWord.hasMatch(h.jText))
        : (const <String>[], const <String?>[]);
    final (List<String>, List<String?>) st = stepsHeading != null
        ? _collect(all, stepsHeading, w, true, (dom.Element h) => _ingredientWord.hasMatch(h.jText))
        : (const <String>[], const <String?>[]);
    final List<String> ingredients = ing.$1;
    final List<String> steps = st.$1;

    if (ingredients.length < 2 && steps.length < 2) return null;

    final String title = TextUtils.clean(meta(doc, 'og:title') ?? doc.jSelectFirst('h1')?.jText ?? doc.jTitle);
    return Extracted(
      title: title,
      description: TextUtils.clean(meta(doc, 'og:description') ?? meta(doc, 'description')),
      ingredients: ingredients,
      ingredientSections: ing.$2,
      steps: <String>[
        for (final String s in steps)
          if (TextUtils.stripStepNumber(s) case final String t when t.isNotEmpty) t,
      ],
      stepSections: st.$2,
      image: TextUtils.resolveUrl(meta(doc, 'og:image') ?? meta(doc, 'twitter:image'), pageUrl),
    );
  }

  /// Kotlin `HeuristicExtractor.meta`: a `<meta property|name=key>`'s content, null when missing or blank.
  static String? meta(dom.Document doc, String key) {
    final String? content = doc.jSelectFirst('meta[property=$key], meta[name=$key]')?.jAttr('content');
    return content != null && content.kotlinIsNotBlank ? content : null;
  }

  static bool _inList(dom.Element el) {
    dom.Element? p = el.jParent;
    while (p != null) {
      final String t = p.jTagName;
      if (t == 'li' || t == 'ul' || t == 'ol') return true;
      p = p.jParent;
    }
    return false;
  }

  static const int _maxShortNodes = 300;
  static const int _maxShortChars = 3000;

  /// Small enough to be a label. Looks at a bounded part only, so asking for every element of a page stays linear.
  static bool _isShort(dom.Element el, Work work) {
    int nodes = 0;
    int chars = 0;
    int words = 0;
    bool small = true;
    // jsoup's NodeFilter STOP ends the whole walk. jsoupTraverse can only skip a node's children, so it would still
    // step over every remaining sibling: a <p> of 100,000 bold words made each of its words cost the whole paragraph.
    bool visit(dom.Node node) {
      nodes++;
      if (node is dom.Text && JsoupNode.isTextNode(node)) {
        final String t = node.data;
        chars += t.length;
        if (chars <= _maxShortChars) {
          for (int i = 0; i < t.length; i++) {
            if (!KotlinChar.isWhitespace(t.codeUnitAt(i))) words++;
          }
        }
      }
      small = nodes <= _maxShortNodes && chars <= _maxShortChars && words <= _maxHeading;
      return small;
    }

    if (visit(el)) {
      final List<dom.Node> stack = <dom.Node>[el];
      final List<int> index = <int>[-1];
      while (stack.isNotEmpty) {
        final List<dom.Node> kids = stack.last.nodes;
        final int i = index.last + 1;
        if (i >= kids.length) {
          stack.removeLast();
          index.removeLast();
          continue;
        }
        index[index.length - 1] = i;
        if (!visit(kids[i])) break;
        stack.add(kids[i]);
        index.add(-1);
      }
    }
    work.spend(nodes + 1);
    return small;
  }

  static const Set<String> _labelTags = <String>{'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'strong', 'b', 'p'};

  /// h1-h6, or a short strong/b/p standing alone as a label.
  static bool _isHeadingLike(dom.Element el, Work work) {
    work.spend();
    if (!_labelTags.contains(el.jTagName) || !_isShort(el, work)) return false;
    final String text = el.jText.kotlinTrim();
    if (text.isEmpty || text.length > _maxHeading) return false;
    switch (el.jTagName) {
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        return true;
      case 'strong' || 'b':
        final dom.Element? parent = el.jParent;
        return parent != null && _isShort(parent, work) && parent.jText.kotlinTrim() == text && !_inList(el);
      case 'p':
        final List<dom.Element> children = el.jChildren;
        return ((children.length == 1 &&
                    const <String>{'strong', 'b'}.contains(children[0].jTagName) &&
                    children[0].jText.kotlinTrim() == text) ||
                (text.endsWith(':') && text.split(' ').length <= 6)) &&
            !_inList(el);
      default:
        return false;
    }
  }

  static bool _isSectionLabel(dom.Element el) {
    final String t = el.jText.kotlinTrim();
    if (_stopWord.hasMatch(t)) return false;
    if (t.kotlinLowercase().startsWith('you')) return false; // "You will need:" introduces the list, it is not a section
    return t.endsWith(':') || t.kotlinLowercase().startsWith('for ') || t.kotlinLowercase().startsWith('to make');
  }

  /// Walk the document after [start] in order, gathering list items (or paragraphs) until the content ends.
  static (List<String>, List<String?>) _collect(
    List<dom.Element> all,
    dom.Element start,
    Work work,
    bool allowParagraphs,
    bool Function(dom.Element) isOtherHeading,
  ) {
    final List<String> items = <String>[];
    final List<String?> sections = <String?>[];
    String? section;
    _Mode mode = _Mode.none;
    dom.Element? consumed = start;
    final int startIndex = all.indexOf(start);
    if (startIndex < 0) return (items, sections);

    for (int i = startIndex + 1; i < all.length; i++) {
      if (items.length >= _maxItems) break;
      final dom.Element el = all[i];
      work.spend();
      if (consumed != null && el.jParents.any((dom.Element p) => identical(p, consumed))) continue;
      final String tag = el.jTagName;
      if (tag == 'li') {
        if (mode == _Mode.paragraphs) break;
        if (el.jParents.any((dom.Element it) => it.jTagName == 'li')) continue;
        consumed = el;
        final String text = TextUtils.clean(el.jText);
        if (text.isNotEmpty) {
          items.add(text);
          sections.add(section);
          mode = _Mode.list;
        }
      } else if (tag == 'ul' || tag == 'ol') {
        if (mode == _Mode.paragraphs) break;
      } else if (_isHeadingLike(el, work) && !_inList(el)) {
        if (isOtherHeading(el)) break;
        if (_isSectionLabel(el)) {
          consumed = el;
          section = TextUtils.clean(el.jText).trimEndChars(':').kotlinTrim();
        } else if (items.isNotEmpty || _headingTags.contains(tag)) {
          break;
        } else {
          consumed = el;
        }
      } else if (tag == 'p') {
        consumed = el;
        final String text = TextUtils.clean(el.jText);
        if (text.isEmpty) continue;
        if (allowParagraphs && mode != _Mode.list) {
          items.add(text);
          sections.add(section);
          mode = _Mode.paragraphs;
        } else if (items.isNotEmpty) {
          break;
        }
        // else: an intro line before the list
      } else if (const <String>{'table', 'form', 'footer', 'aside', 'nav'}.contains(tag)) {
        if (items.isNotEmpty) break;
      }
    }
    return (items, sections);
  }
}

enum _Mode { none, list, paragraphs }
