// Port of importer/MicrodataExtractor.kt: schema.org Recipe written as HTML microdata
// (`itemscope itemtype=".../Recipe"`).
import 'package:html/dom.dart' as dom;

import '../domain/kotlin_compat.dart';
import 'extracted.dart';
import 'jsoup/jsoup.dart';
import 'text_utils.dart';
import 'work.dart';

/// Kotlin `MicrodataExtractor`.
abstract final class MicrodataExtractor {
  static Extracted? extract(dom.Document doc, String pageUrl, [Work? work]) {
    final Work w = work ?? Work();
    dom.Element? scope;
    for (final dom.Element el in doc.jSelect('[itemscope][itemtype]')) {
      final bool isRecipe = el.jAttr('itemtype').split(' ').any((String t) {
        final String lower = t.kotlinTrim().kotlinLowercase().trimEndChars('/');
        return lower.endsWith('schema.org/recipe');
      });
      if (isRecipe) {
        scope = el;
        break;
      }
    }
    if (scope == null) return null;
    final dom.Element sc = scope;

    // A property nested in another of the same name is read once for each, so what is read is counted.
    String counted(String s) {
      w.spend(s.length);
      return s;
    }

    final dom.Element? nameEl = _first(sc, 'name');
    final String title = TextUtils.clean(nameEl == null ? null : _value(nameEl));
    final List<String> ingredients = <String>[
      for (final dom.Element it in <dom.Element>[..._props(sc, 'recipeIngredient'), ..._props(sc, 'ingredients')])
        if (TextUtils.clean(counted(it.jText.kotlinIsBlank ? _value(it) : it.jText)) case final String c
            when c.isNotEmpty)
          c,
    ];

    final List<String> steps = <String>[];
    final List<String?> sections = <String?>[];
    for (final dom.Element el in _props(sc, 'recipeInstructions')) {
      w.checkNow();
      final List<dom.Element> lis = el.jSelect('li');
      final List<dom.Element> ps = el.jSelect('p');
      final dom.Element? sectionEl = el.jSelectFirst('[itemprop=name]');
      final String? section = sectionEl != null && el.jHasAttr('itemscope') && lis.isNotEmpty
          ? TextUtils.clean(sectionEl.jText).trimEndChars(':')
          : null;
      final List<String> pieces;
      if (lis.isNotEmpty) {
        pieces = <String>[
          for (final dom.Element li in lis)
            if (!li.jParents.any((dom.Element it) => it.jTagName == 'li')) counted(li.jText),
        ];
      } else if (ps.length >= 2) {
        pieces = <String>[for (final dom.Element p in ps) counted(p.jText)];
      } else if (el.jHasAttr('itemscope')) {
        pieces = <String>[counted(el.jSelectFirst('[itemprop=text]')?.jText ?? el.jText)];
      } else {
        pieces = TextUtils.splitInstructions(el.jTagName == 'meta' ? el.jAttr('content') : counted(el.jHtml));
      }
      for (final String p in pieces) {
        final String s = TextUtils.stripStepNumber(TextUtils.clean(p));
        if (s.isEmpty) continue;
        steps.add(s);
        sections.add(section);
      }
    }

    final List<TextUtilsYield> yieldInfo = <TextUtilsYield>[
      for (final dom.Element it in _props(sc, 'recipeYield')) TextUtils.yieldOf(_value(it)),
    ];
    final List<String> tagSources = <String>[
      for (final String k in const <String>['recipeCategory', 'recipeCuisine', 'keywords'])
        for (final dom.Element it in _props(sc, k)) _value(it),
    ];
    final dom.Element? publisherEl = _first(sc, 'publisher');
    String? publisher;
    if (publisherEl != null) {
      final dom.Element? pName = publisherEl.jSelectFirst('[itemprop=name]');
      publisher = pName != null ? _value(pName) : _value(publisherEl);
    }
    final String? publisherClean = publisher == null ? null : TextUtils.clean(publisher);

    String? image;
    for (final dom.Element it in _props(sc, 'image')) {
      image = TextUtils.resolveUrl(_imageValue(it), pageUrl);
      if (image != null) break;
    }
    final dom.Element? description = _first(sc, 'description');
    final dom.Element? prep = _first(sc, 'prepTime');
    final dom.Element? cook = _first(sc, 'cookTime');
    final dom.Element? total = _first(sc, 'totalTime');

    return Extracted(
      title: title,
      description: TextUtils.clean(description == null ? null : _value(description)),
      ingredients: ingredients,
      ingredientSections: List<String?>.filled(ingredients.length, null),
      steps: steps,
      stepSections: sections,
      image: image,
      prepMinutes: prep == null ? null : TextUtils.minutes(_value(prep)),
      cookMinutes: cook == null ? null : TextUtils.minutes(_value(cook)),
      totalMinutes: total == null ? null : TextUtils.minutes(_value(total)),
      servings: yieldInfo.map((TextUtilsYield it) => it.servings).nonNulls.firstOrNull,
      yieldText: yieldInfo.map((TextUtilsYield it) => it.yieldText).nonNulls.firstOrNull,
      tags: TextUtils.tags(tagSources, title),
      publisherName: publisherClean == null || publisherClean.isEmpty ? null : publisherClean,
    );
  }

  /// Properties that belong to [scope] itself, not to an item nested inside it (an author's name, a review).
  static List<dom.Element> _props(dom.Element scope, String name) => <dom.Element>[
        for (final dom.Element el in scope.jSelect('[itemprop]'))
          if (el.jAttr('itemprop').split(' ').any((String it) => it.equalsIgnoreCase(name)) &&
              identical(_owner(el), scope))
            el,
      ];

  static dom.Element? _first(dom.Element scope, String name) => _props(scope, name).firstOrNull;

  static dom.Element? _owner(dom.Element el) {
    for (final dom.Element p in el.jParents) {
      if (p.jHasAttr('itemscope')) return p;
    }
    return null;
  }

  static String _ifEmpty(String s, String Function() other) => s.isEmpty ? other() : s;

  static String _value(dom.Element el) {
    switch (el.jTagName) {
      case 'meta':
        return el.jAttr('content');
      case 'img' || 'audio' || 'video' || 'source' || 'embed' || 'iframe':
        return _ifEmpty(el.jAttr('abs:src'), () => el.jAttr('src'));
      case 'a' || 'link' || 'area':
        return _ifEmpty(el.jAttr('abs:href'), () => el.jAttr('href'));
      case 'time':
        return _ifEmpty(el.jAttr('datetime'), () => el.jText);
      case 'data' || 'meter':
        return _ifEmpty(el.jAttr('value'), () => el.jText);
      default:
        return _ifEmpty(el.jAttr('content'), () => el.jText);
    }
  }

  static String? _imageValue(dom.Element el) {
    String? v;
    if (el.jTagName == 'img') {
      v = _ifEmpty(_ifEmpty(el.jAttr('abs:src'), () => el.jAttr('src')), () => el.jAttr('data-src'));
    } else if (el.jHasAttr('itemscope')) {
      final dom.Element? u = el.jSelectFirst('[itemprop=url],[itemprop=contentUrl]');
      v = u != null ? _value(u) : el.jSelectFirst('img')?.jAttr('abs:src');
    } else {
      v = _value(el);
    }
    return v == null || v.kotlinIsBlank ? null : v;
  }
}
