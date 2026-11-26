// Todd's change (1.0.17): the in-app browser's address bar, link rules and page read-back.
import 'package:coquina/features/add/browser/browser_logic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('addressToUrl: addresses load, other text searches', () {
    expect(addressToUrl('https://www.allrecipes.com/recipe/1'), 'https://www.allrecipes.com/recipe/1');
    expect(addressToUrl('  allrecipes.com/recipe/1 '), 'https://allrecipes.com/recipe/1');
    expect(addressToUrl('localhost:8080'), 'https://localhost:8080');
    expect(addressToUrl('onion soup'), 'https://www.google.com/search?q=onion+soup');
    expect(addressToUrl('soup'), 'https://www.google.com/search?q=soup');
    expect(addressToUrl('mailto:me@example.test'), startsWith(browserSearchUrl));
    expect(addressToUrl('   '), isNull);
  });

  test('navigationFor: web pages load, tel/mailto go outside, the rest is blocked', () {
    expect(navigationFor('https://example.test/a'), BrowserNavigation.allow);
    expect(navigationFor('http://example.test/a'), BrowserNavigation.allow);
    expect(navigationFor('about:blank'), BrowserNavigation.allow);
    expect(navigationFor('tel:+15555550100'), BrowserNavigation.openOutside);
    expect(navigationFor('mailto:me@example.test'), BrowserNavigation.openOutside);
    expect(navigationFor('intent://scan/#Intent;scheme=zxing;end'), BrowserNavigation.block);
    expect(navigationFor('javascript:alert(1)'), BrowserNavigation.block);
    expect(navigationFor('file:///etc/hosts'), BrowserNavigation.block);
    expect(navigationFor('market://details?id=x'), BrowserNavigation.block);
  });

  test('decodePageHtml: JSON-encoded (Android) and plain (iOS)', () {
    expect(decodePageHtml('"<html>\\"a\\"\\n</html>"'), '<html>"a"\n</html>');
    expect(decodePageHtml('<html></html>'), '<html></html>');
    expect(decodePageHtml('null'), isNull);
    expect(decodePageHtml(null), isNull);
    expect(decodePageHtml(42), isNull);
  });
}
