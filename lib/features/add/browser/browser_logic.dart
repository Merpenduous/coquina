// Todd's change (1.0.17): "Add a browser where there's an overlay button that says add to recipe box." The pure rules
// behind the in-app browser: what the address bar loads, which links it follows, and how the page's HTML comes back.
import 'dart:convert';

/// The default search engine: anything typed that is not a web address is searched here.
const String browserSearchUrl = 'https://www.google.com/search?q=';

/// What the address bar loads for [input]: a web address as typed (https:// added when there is no scheme), anything
/// else as a search. Null for an empty bar.
String? addressToUrl(String input) {
  final String text = input.trim();
  if (text.isEmpty) return null;
  final bool oneWord = !RegExp(r'\s').hasMatch(text);
  if (oneWord) {
    final String lower = text.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      final Uri? uri = Uri.tryParse(text);
      if (uri != null && uri.host.isNotEmpty) return text;
    } else if (!lower.contains(':') || RegExp(r'^[^/]+:\d+(/|$)').hasMatch(lower)) {
      // "allrecipes.com/recipe/1" or "localhost:8080": a host with a dot (or a port) is an address.
      final Uri? uri = Uri.tryParse('https://$text');
      final String host = uri?.host ?? '';
      if (host.contains('.') && !host.startsWith('.') && !host.endsWith('.')) return 'https://$text';
      if (host == 'localhost') return 'https://$text';
    }
  }
  return '$browserSearchUrl${Uri.encodeQueryComponent(text)}';
}

/// What the browser does with a link.
enum BrowserNavigation {
  /// Load it here (http and https; about:blank and similar frames).
  allow,

  /// Hand it to the phone (tel: and mailto:), staying on this page.
  openOutside,

  /// Ignore it (app links, intent:, javascript:, file:, anything else).
  block,
}

/// Only web pages load in the browser; phone numbers and email addresses go to the phone's own apps.
BrowserNavigation navigationFor(String url) {
  final String scheme = (Uri.tryParse(url.trim())?.scheme ?? '').toLowerCase();
  return switch (scheme) {
    'http' || 'https' || 'about' => BrowserNavigation.allow,
    'tel' || 'mailto' => BrowserNavigation.openOutside,
    _ => BrowserNavigation.block,
  };
}

/// The one script the browser runs: it only reads the page.
const String readPageScript = 'document.documentElement.outerHTML';

/// `runJavaScriptReturningResult` answers a string JSON-encoded on Android (quotes and escapes around it) and as-is on iOS. Null when
/// there is nothing usable.
String? decodePageHtml(Object? result) {
  if (result is! String) return null;
  final String s = result;
  if (s.length >= 2 && s.startsWith('"') && s.endsWith('"')) {
    try {
      final Object? decoded = jsonDecode(s);
      if (decoded is String) return decoded;
    } on FormatException {
      // not JSON after all: use it as it is
    }
  }
  if (s == 'null' || s.isEmpty) return null;
  return s;
}
