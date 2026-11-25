// Not a Kotlin port: pins the accepted differences between the jsoup adapter (package:html underneath) and jsoup
// 1.24.1, so a package:html upgrade that changes them is noticed. The values jsoup gives are in the comments (from
// tools/parity/port-harnesses/importer-web); everything the importer reads matches (importer_web_parity_test.dart).
import 'package:coquina/importer/jsoup/jsoup.dart';
import 'package:coquina/importer/text_utils.dart';
import 'package:html/dom.dart' as dom;
import 'package:test/test.dart';

void main() {
  test('a noscript straight inside a table is foster-parented (jsoup keeps it in the table)', () {
    final dom.Document doc = Jsoup.parse('<table> <noscript itemprop="name">x</noscript></table>');
    // jsoup: "<table>\n <noscript itemprop=\"name\">x</noscript>\n</table>"
    expect(doc.jBody!.jHtml, '<noscript itemprop="name">x</noscript>\n<table></table>');
    expect(doc.jBody!.jText, 'x');
  });

  test('noscript content is parsed as markup, as jsoup (scripting off) does', () {
    final dom.Document doc = Jsoup.parse('<p>x</p><noscript><img src="x.jpg"><b>a</b></noscript>Text');
    expect(doc.jSelect('img').length, 1);
    expect(doc.jBody!.jText, 'x a Text');
  });

  test('a noscript in the head keeps its content there (jsoup moves what is not head content to the body)', () {
    final dom.Document doc = Jsoup.parse('<noscript><img src="x.jpg"><b>a</b></noscript>Text');
    // jsoup: body text "a Text"
    expect(doc.jBody!.jText, 'Text');
    expect(doc.jSelect('img').length, 1);
  });

  test('text around a dropped tag is one node here, two in jsoup: html() differs by a space only', () {
    final dom.Document doc = Jsoup.parse('<a> <td>\n10 min</td></a>');
    // jsoup: "<a>  10 min</a>"
    expect(doc.jBody!.jHtml, '<a> 10 min</a>');
    expect(TextUtils.linesOf(doc.jBody!.jHtml), <String>['10 min']);
  });

  test('CR LF becomes LF while reading (jsoup keeps the CR)', () {
    final dom.Document doc = Jsoup.parse('<pre>a\r\nb</pre>');
    // jsoup: "a\r\nb"
    expect(doc.jBody!.jWholeText, 'a\nb');
    expect(TextUtils.linesOf(doc.jBody!.jHtml), <String>['a', 'b']);
  });

  test('a surrogate character reference', () {
    // Parser.unescapeEntities keeps the lone surrogate, as jsoup does; the HTML parser gives U+FFFD (jsoup: lone).
    expect(Jsoup.unescapeEntities('&#xD800;', false), '\uD800');
    expect(Jsoup.parse('<p>&#xD800;</p>').jSelectFirst('p')!.jText, '\uFFFD');
  });

  test('<base href> sets the base for abs: attributes', () {
    final dom.Document doc =
        Jsoup.parse('<head><base href="/media/"></head><img src="a.jpg">', 'https://site.test/recipes/pie');
    expect(doc.jSelectFirst('img')!.jAttr('abs:src'), 'https://site.test/media/a.jpg');
    expect(doc.jSelectFirst('img')!.jAttr('src'), 'a.jpg');
  });

  test('select includes the element itself and matches attribute values the jsoup way', () {
    final dom.Document doc = Jsoup.parse('<p itemprop=" NAME ">x<p itemprop="recipeNutCalories" class="A b">y');
    final dom.Element p = doc.jSelectFirst('p')!;
    expect(p.jSelect('p'), <dom.Element>[p]);
    expect(doc.jSelect('[itemprop=name]').length, 1); // trimmed, ignoring case
    expect(doc.jSelect('[itemprop^=recipenut]').length, 1); // lower-cased prefix
    expect(doc.jSelect('p.a').length, 1); // class ignores case
    expect(doc.jSelect('meta[property=og:title], p[itemprop=name]').length, 1);
  });
}
