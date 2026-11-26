// Todd's change (1.0.17): the in-app browser's recipe detection, and the importer's start-from-HTML entry point.
import 'package:coquina/importer/impl.dart';
import 'package:coquina/importer/page_has_recipe.dart';
import 'package:coquina/importer/recipe_importer.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

String _page(String head, [String body = '<p>Hello</p>']) =>
    '<!doctype html><html><head><title>A page</title>$head</head><body>$body</body></html>';

String _ld(String json) => '<script type="application/ld+json">$json</script>';

/// Any request at all fails the test: the HTML entry point must not fetch.
class _NoNetwork extends http.BaseClient {
  int calls = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    calls++;
    throw StateError('no network in this test');
  }
}

void main() {
  group('pageHasRecipe', () {
    test('plain JSON-LD Recipe', () {
      expect(pageHasRecipe(_page(_ld('{"@context":"https://schema.org","@type":"Recipe","name":"Soup"}'))), isTrue);
    });

    test('JSON-LD Recipe inside @graph', () {
      expect(
        pageHasRecipe(_page(_ld('{"@context":"https://schema.org","@graph":['
            '{"@type":"WebSite","name":"Site"},{"@type":"Recipe","name":"Soup","recipeIngredient":["1 onion"]}]}'))),
        isTrue,
      );
    });

    test('JSON-LD array of nodes', () {
      expect(
        pageHasRecipe(_page(_ld('[{"@type":"BreadcrumbList"},{"@type":"Recipe","name":"Soup"}]'))),
        isTrue,
      );
    });

    test('JSON-LD @type list with Recipe in it', () {
      expect(pageHasRecipe(_page(_ld('{"@type":["Recipe","NewsArticle"],"name":"Soup"}'))), isTrue);
    });

    test('microdata itemtype .../Recipe', () {
      expect(
        pageHasRecipe(_page('', '<div itemscope itemtype="http://schema.org/Recipe"><h1 itemprop="name">Soup</h1>'
            '<li itemprop="recipeIngredient">1 onion</li></div>')),
        isTrue,
      );
    });

    test('no recipe data', () {
      expect(pageHasRecipe(_page(_ld('{"@type":"NewsArticle","headline":"News"}'), '<h1>Soup</h1><p>Text</p>')),
          isFalse);
      expect(pageHasRecipe(_page('', '<div itemscope itemtype="https://schema.org/Person">Me</div>')), isFalse);
      expect(pageHasRecipe(''), isFalse);
      expect(pageHasRecipe(_page(_ld('{ not json'))), isFalse);
    });
  });

  group('WebRecipeImporter.importHtml', () {
    test('parses the loaded page without fetching it', () {
      final _NoNetwork client = _NoNetwork();
      final WebRecipeImporter importer = WebRecipeImporter(client: WebClient(inner: client));
      final ImportResult r = importer.importHtml(
        _page(_ld('{"@type":"Recipe","name":"Onion soup","recipeIngredient":["1 onion","2 cups stock"],'
            '"recipeInstructions":["Chop.","Simmer."]}')),
        'https://example.test/onion-soup',
      );
      expect(client.calls, 0);
      expect(r, isA<ImportResultSuccess>());
      final ImportResultSuccess ok = r as ImportResultSuccess;
      expect(ok.finalUrl, 'https://example.test/onion-soup');
      expect(ok.parsed.draft.title, 'Onion soup');
      expect(ok.parsed.draft.ingredients, <String>['1 onion', '2 cups stock']);
      expect(ok.parsed.draft.sourceUrl, 'https://example.test/onion-soup');
      expect(ok.parsed.method, ParseMethod.jsonLd);
    });

    test('a page with nothing to read is NO_RECIPE', () {
      final WebRecipeImporter importer = WebRecipeImporter(client: WebClient(inner: _NoNetwork()));
      final ImportResult r = importer.importHtml('<html><head></head><body></body></html>', 'https://example.test/');
      expect(r, const ImportResultFailure(ImportError.noRecipe));
    });
  });
}
