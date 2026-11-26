// Todd's change (1.0.17): does a page carry schema.org Recipe data? The in-app browser lights its "Add to recipe box"
// button when it does. Uses the URL importer's own readers, so the answer matches what an import would find.
import 'package:html/dom.dart' as dom;

import 'json_ld_extractor.dart';
import 'jsoup/jsoup.dart';
import 'microdata_extractor.dart';

/// True when [html] has a schema.org Recipe: JSON-LD `@type` Recipe (also inside `@graph`, arrays, or a type list
/// such as `["Recipe", "NewsArticle"]`), or microdata `itemtype=".../Recipe"`. Never throws.
bool pageHasRecipe(String html, [String pageUrl = '']) {
  try {
    final dom.Document doc = Jsoup.parse(html, pageUrl);
    if (JsonLdExtractor.extract(doc, pageUrl) != null) return true;
    return MicrodataExtractor.extract(doc, pageUrl) != null;
  } on Object {
    return false;
  }
}
