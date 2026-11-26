// Port of importer/Impl.kt: JsoupRecipeParser (JSON-LD incl. @graph, arrays of @type, HowToSection/HowToStep;
// microdata; heuristic fallback) and WebRecipeImporter (one GET, mapped to ImportError, never throws).
//
// OkHttp becomes package:http. [WebClient] carries OkHttp's settings (redirects, connect/read/call timeouts) and does
// what OkHttp does with them: it follows redirects itself (up to OkHttp's 20 follow-ups, http <-> https allowed, the
// Location resolved the OkHttp way), times out a wait for headers or for the next body chunk after the read timeout,
// and the whole exchange after the call timeout. Accepted difference: OkHttp also retries a 408 once and a 503 that
// says `Retry-After: 0`; this client returns them.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:html/dom.dart' as dom;
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart' as http_io;
import 'package:meta/meta.dart';

import '../domain/contracts.dart';
import '../domain/kotlin_compat.dart';
import 'charsets.dart';
import 'extracted.dart';
import 'heuristic_extractor.dart';
import 'http_url.dart';
import 'json_ld_extractor.dart';
import 'jsoup/jsoup.dart';
import 'microdata_extractor.dart';
import 'recipe_importer.dart';
import 'text_utils.dart';
import 'work.dart';

/// Kotlin `JsoupRecipeParser`.
final class JsoupRecipeParser implements RecipeHtmlParser {
  const JsoupRecipeParser();

  @override
  ParsedRecipe? parse(String html, String pageUrl) {
    final dom.Document doc = Jsoup.parse(html, pageUrl);
    return parseDocument(doc, pageUrl);
  }

  /// Kotlin's internal `parse(doc, pageUrl, work)`.
  ParsedRecipe? parseDocument(dom.Document doc, String pageUrl, [Work? work]) {
    final Work w = work ?? Work();
    final Extracted? jsonLd = attempt(() => JsonLdExtractor.extract(doc, pageUrl, w));
    if (jsonLd != null && jsonLd.hasBody) return _build(jsonLd, ParseMethod.jsonLd, doc, pageUrl);

    final Extracted? micro = attempt(() => MicrodataExtractor.extract(doc, pageUrl, w));
    if (micro != null && micro.hasBody) return _build(_fillFrom(micro, jsonLd), ParseMethod.microdata, doc, pageUrl);

    final Extracted? h = attempt(() => HeuristicExtractor.extract(doc, pageUrl, w));
    if (h != null) {
      // The page's <title> is a guess; a structured name, when there is one, is the real title.
      final String title = (jsonLd != null && jsonLd.title.isNotEmpty) ? jsonLd.title : h.title;
      return _build(_fillFrom(h.copyWith(title: title), jsonLd), ParseMethod.heuristic, doc, pageUrl);
    }

    // A JSON-LD recipe with a name but no body is still better than nothing: the check screen names what's missing.
    if (jsonLd != null && jsonLd.title.isNotEmpty) return _build(jsonLd, ParseMethod.jsonLd, doc, pageUrl);
    return null;
  }

  /// Fallback methods borrow the bits a body-less JSON-LD node did have (title, photo, times).
  static Extracted _fillFrom(Extracted e, Extracted? other) {
    if (other == null) return e;
    return e.copyWith(
      title: e.title.isEmpty ? other.title : e.title,
      description: e.description.isEmpty ? other.description : e.description,
      image: e.image ?? other.image,
      prepMinutes: e.prepMinutes ?? other.prepMinutes,
      cookMinutes: e.cookMinutes ?? other.cookMinutes,
      totalMinutes: e.totalMinutes ?? other.totalMinutes,
      servings: e.servings ?? other.servings,
      yieldText: e.yieldText ?? other.yieldText,
      tags: e.tags.isEmpty ? other.tags : e.tags,
      publisherName: e.publisherName ?? other.publisherName,
    );
  }

  static ParsedRecipe _build(Extracted e, ParseMethod method, dom.Document doc, String pageUrl) {
    final String title =
        e.title.isNotEmpty ? e.title : TextUtils.clean(HeuristicExtractor.meta(doc, 'og:title') ?? doc.jTitle);
    final String? image = e.image ?? TextUtils.resolveUrl(HeuristicExtractor.meta(doc, 'og:image'), pageUrl);
    final String? siteName = HeuristicExtractor.meta(doc, 'og:site_name');
    final String? cleanedSite = siteName == null ? null : TextUtils.clean(siteName);
    final String? sourceName = (cleanedSite != null && cleanedSite.isNotEmpty ? cleanedSite : null) ??
        e.publisherName ??
        TextUtils.hostName(pageUrl);
    final RecipeDraft draft = RecipeDraft(
      title: title,
      description: e.description,
      servings: e.servings,
      yieldText: e.yieldText,
      prepMinutes: e.prepMinutes,
      cookMinutes: e.cookMinutes,
      totalMinutes: e.totalMinutes,
      ingredients: e.ingredients,
      steps: e.steps,
      sourceUrl: pageUrl.kotlinIsBlank ? null : pageUrl,
      sourceName: sourceName,
      photo: image,
      tags: e.tags,
    );
    final Set<RecipePart> missing = <RecipePart>{
      if (draft.title.kotlinIsBlank) RecipePart.title,
      if (draft.ingredients.isEmpty) RecipePart.ingredients,
      if (draft.steps.isEmpty) RecipePart.steps,
      if (draft.photo == null) RecipePart.photo,
      if (draft.prepMinutes == null && draft.cookMinutes == null && draft.totalMinutes == null) RecipePart.times,
      if (draft.servings == null && draft.yieldText == null) RecipePart.servings,
    };
    return ParsedRecipe(
      draft,
      method,
      missing,
      ingredientSections: _padTo(e.ingredientSections, e.ingredients.length),
      stepSections: _padTo(e.stepSections, e.steps.length),
    );
  }

  static List<String?> _padTo(List<String?> xs, int n) =>
      xs.length == n ? xs : List<String?>.generate(n, (int i) => i < xs.length ? xs[i] : null);

  static const List<String> _paywallPhrases = <String>[
    'subscribe to continue', 'subscribe to read', 'sign in to read', 'sign in to continue', //
    'log in to continue', 'log in to read', 'create a free account to continue', //
    'this content is for subscribers', 'subscribers only', 'already a subscriber',
  ];

  /// A login wall or paywall rather than a page without a recipe.
  static bool looksBlocked(dom.Document doc) {
    if (doc.jSelect('input[type=password]').isNotEmpty) return true;
    final dom.Element? body = doc.jBody;
    if (body == null) return false;
    final String text = body.jText.kotlinLowercase();
    return _paywallPhrases.any(text.contains);
  }
}

/// The OkHttpClient settings the importer uses, carried with the package:http client that does the I/O.
final class WebClient {
  /// [inner] does the requests (a fake in tests); null builds a dart:io client with [connectTimeoutMillis]. Zero
  /// means no timeout, as in OkHttp. The defaults are OkHttp's own (10 s connect and read, no call timeout).
  WebClient({
    this.inner,
    this.followRedirects = true,
    this.followSslRedirects = true,
    this.connectTimeoutMillis = 10000,
    this.readTimeoutMillis = 10000,
    this.callTimeoutMillis = 0,
  });

  /// The injected client, or null for the dart:io one this object builds.
  final http.Client? inner;
  final bool followRedirects;
  final bool followSslRedirects;
  final int connectTimeoutMillis;
  final int readTimeoutMillis;
  final int callTimeoutMillis;

  http.Client? _built;

  http.Client get client => inner ?? (_built ??= http_io.IOClient(HttpClient()
    ..connectionTimeout = connectTimeoutMillis > 0 ? Duration(milliseconds: connectTimeoutMillis) : null
    ..userAgent = null));

  /// Closes the client this object built (an injected one belongs to the caller).
  void close() {
    _built?.close();
    _built = null;
  }
}

/// OkHttp `MediaType`: the parts of a Content-Type the importer reads.
@immutable
final class MediaType {
  const MediaType._(this._text, this.type, this.subtype, this._params);

  final String _text;
  final String type;
  final String subtype;
  final List<String> _params;

  static const String _token = r"[a-zA-Z0-9\-!#$%&'*+.^_`{|}~]+";
  static final RegExp _typeSubtype = RegExp('($_token)/($_token)');
  static final RegExp _parameter =
      RegExp(';${JavaRegex.whitespace}*(?:($_token)=(?:($_token)|"([^"]*)"))?');

  /// Kotlin `String.toMediaTypeOrNull()`.
  static MediaType? parse(String text) {
    final Match? ts = _typeSubtype.matchAsPrefix(text);
    if (ts == null) return null;
    final List<String> params = <String>[];
    int s = ts.end;
    while (s < text.length) {
      final Match? p = _parameter.matchAsPrefix(text, s);
      if (p == null) return null;
      final String? name = p.group(1);
      if (name != null) {
        final String? token = p.group(2);
        String value;
        if (token == null) {
          value = p.group(3)!;
        } else if (token.startsWith("'") && token.endsWith("'") && token.length > 2) {
          value = token.substring(1, token.length - 1);
        } else {
          value = token;
        }
        params
          ..add(name)
          ..add(value);
      }
      s = p.end;
    }
    return MediaType._(text, ts.group(1)!.toLowerCase(), ts.group(2)!.toLowerCase(), params);
  }

  String? parameter(String name) {
    for (int i = 0; i < _params.length; i += 2) {
      if (_params[i].equalsIgnoreCase(name)) return _params[i + 1];
    }
    return null;
  }

  /// OkHttp `MediaType.charset()`: the named charset, or null when it is missing or unknown.
  Encoding? charset() => JavaCharsets.forName(parameter('charset'));

  @override
  String toString() => _text;
}

/// Fetches with package:http: follows redirects, mobile Chrome user agent, 15 s timeouts, 20 s per call, 5 MB cap.
/// Maps failures to [ImportError]; never throws.
final class WebRecipeImporter implements RecipeImporter, HtmlRecipeImporter {
  WebRecipeImporter({WebClient? client, RecipeHtmlParser? parser})
      : _client = client ?? defaultClient(),
        _parser = parser ?? const JsoupRecipeParser();

  final WebClient _client;
  final RecipeHtmlParser _parser;

  /// 5 MB: real recipe pages are 100 KB to 2 MB; anything bigger is not a recipe page.
  static const int maxBytes = 5 * 1024 * 1024;

  static const String userAgent = 'Mozilla/5.0 (Linux; Android 15; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/131.0.0.0 Mobile Safari/537.36';

  static final RegExp _charsetMeta =
      RegExp('<meta[^>]+charset${JavaRegex.whitespace}*=${JavaRegex.whitespace}*["\']?([A-Za-z0-9_\\-:.]+)', caseSensitive: false);
  static final RegExp _scheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.\-]*:');
  static final RegExp _hostPort = RegExp(r'^[^/]+:\d+');

  static WebClient defaultClient() => WebClient(
        followRedirects: true,
        followSslRedirects: true,
        connectTimeoutMillis: 15000,
        readTimeoutMillis: 15000,
        callTimeoutMillis: 20000,
      );

  /// [isCancelled] stands in for the coroutine job: parsing checks it now and then and stops with a
  /// [CancellationException], which is not reported as a failure.
  @override
  Future<ImportResult> import(String url, {bool Function()? isCancelled}) async {
    final HttpUrl? target = normalise(url);
    if (target == null) return const ImportResultFailure(ImportError.invalidUrl);
    try {
      return await _fetchAndParse(target, Work(check: () {
        if (isCancelled != null && isCancelled()) throw const CancellationException();
      }));
    } on CancellationException {
      rethrow; // cooperative cancellation is not a failure to report
    } on Object catch (e) {
      return _failureFor(e);
    }
  }

  Future<ImportResult> _fetchAndParse(HttpUrl url, Work work) async {
    final _Fetched response = await _Exchange(_client).run(url, <String, String>{
      'User-Agent': userAgent,
      'Accept': 'text/html,application/xhtml+xml;q=0.9,*/*;q=0.5',
      'Accept-Language': 'en-US,en;q=0.8',
    });
    switch (response.code) {
      case 404 || 410:
        await response.discard();
        return ImportResultFailure(ImportError.notFound, 'HTTP ${response.code}');
      case 401 || 402 || 403 || 451:
        await response.discard();
        return ImportResultFailure(ImportError.blocked, 'HTTP ${response.code}');
    }
    if (response.code < 200 || response.code > 299) {
      await response.discard();
      return ImportResultFailure(ImportError.unknown, 'HTTP ${response.code}');
    }

    final String? header = response.contentTypeHeader;
    final MediaType? contentType = header == null ? null : MediaType.parse(header);
    if (contentType != null && !_isHtmlLike(contentType.type, contentType.subtype)) {
      await response.discard();
      return ImportResultFailure(ImportError.noRecipe, 'Not a web page ($contentType)');
    }

    final Uint8List? bytes = await response.readAtMost(maxBytes);
    if (bytes == null) return const ImportResultFailure(ImportError.tooLarge);

    final Encoding charset = contentType?.charset() ?? _sniffCharset(bytes) ?? utf8;
    final String html = JavaCharsets.decode(bytes, charset);
    final String finalUrl = response.url.toString();

    return _parsePage(html, finalUrl, work);
  }

  /// Todd's change (1.0.17): the in-app browser hands over the page it already shows; parsed exactly as a fetched page
  /// is, with [pageUrl] as the final URL. Never throws.
  @override
  ImportResult importHtml(String html, String pageUrl) {
    try {
      return _parsePage(html, pageUrl, Work());
    } on Object catch (e) {
      return _failureFor(e);
    }
  }

  ImportResult _parsePage(String html, String finalUrl, Work work) {
    final dom.Document doc = Jsoup.parse(html, finalUrl);
    final RecipeHtmlParser p = _parser;
    final ParsedRecipe? parsed = p is JsoupRecipeParser ? p.parseDocument(doc, finalUrl, work) : p.parse(html, finalUrl);
    if (parsed == null) {
      return JsoupRecipeParser.looksBlocked(doc)
          ? const ImportResultFailure(ImportError.blocked)
          : const ImportResultFailure(ImportError.noRecipe);
    }
    return ImportResultSuccess(parsed.copyWith(draft: parsed.draft.copyWith(sourceUrl: finalUrl)), finalUrl);
  }

  static bool _isHtmlLike(String type, String subtype) {
    final String t = type.kotlinLowercase();
    final String s = subtype.kotlinLowercase();
    return s.contains('html') || (t == 'text' && s == 'plain') || (t == 'application' && s == 'xml') || (t == 'text' && s == 'xml');
  }

  static Encoding? _sniffCharset(Uint8List bytes) {
    final String head = latin1.decode(bytes.length > 4096 ? bytes.sublist(0, 4096) : bytes);
    final String? name = _charsetMeta.firstMatch(head)?.group(1);
    return name == null ? null : JavaCharsets.forName(name);
  }

  static ImportResultFailure _failureFor(Object e) {
    final String detail = _messageOf(e);
    if (e is TimeoutException) return ImportResultFailure(ImportError.timeout, detail);
    if (e is SocketException) {
      final String m = '${e.message} ${e.osError?.message ?? ''}'.toLowerCase();
      final int code = e.osError?.errorCode ?? 0;
      if (m.contains('timed out')) return ImportResultFailure(ImportError.timeout, detail);
      if (m.contains('failed host lookup') ||
          m.contains('refused') ||
          m.contains('unreachable') ||
          m.contains('no route') ||
          const <int>{111, 61, 10061, 113, 65, 10065, 101, 51, 10051}.contains(code)) {
        return ImportResultFailure(ImportError.noNetwork, detail);
      }
    }
    return ImportResultFailure(ImportError.unknown, detail);
  }

  static String _messageOf(Object e) => switch (e) {
        final SocketException s => s.message,
        final http.ClientException c => c.message,
        final TimeoutException t => t.message ?? 'TimeoutException',
        _ => e.toString(),
      };

  /// Trim, add https:// when there is no scheme, accept only http(s) with a real-looking host.
  @visibleForTesting
  static HttpUrl? normalise(String input) {
    final String trimmed = input.kotlinTrim();
    if (trimmed.isEmpty || trimmed.codeUnits.any(KotlinChar.isWhitespace)) return null;
    final String withScheme;
    if (trimmed.startsWith('//')) {
      withScheme = 'https:$trimmed';
    } else if (_scheme.hasMatch(trimmed) && !_hostPort.hasMatch(trimmed)) {
      withScheme = trimmed;
    } else {
      withScheme = 'https://$trimmed';
    }
    final HttpUrl? url = HttpUrl.parse(withScheme);
    if (url == null) return null;
    if (url.scheme != 'http' && url.scheme != 'https') return null;
    final String host = url.host;
    final bool looksReal = host.contains('.') || host == 'localhost' || host.contains(':');
    return looksReal ? url : null;
  }
}

/// A response whose body has not been read yet.
final class _Fetched {
  _Fetched(this.url, this.code, this.contentTypeHeader, this._stream, this._exchange);

  final HttpUrl url;
  final int code;
  final String? contentTypeHeader;
  final Stream<List<int>> _stream;
  final _Exchange _exchange;

  /// The body, or null when it is longer than [max] bytes (reading stops there).
  Future<Uint8List?> readAtMost(int max) async {
    final BytesBuilder out = BytesBuilder(copy: false);
    final Completer<bool> done = Completer<bool>();
    late StreamSubscription<List<int>> sub;
    Timer? idle;
    void armIdle() {
      idle?.cancel();
      final Duration? d = _exchange.nextWait();
      if (d != null) {
        idle = Timer(d, () {
          if (!done.isCompleted) done.completeError(TimeoutException('timeout'));
          sub.cancel();
          _exchange.abort();
        });
      }
    }

    sub = _stream.listen((List<int> chunk) {
      out.add(chunk);
      if (out.length > max) {
        idle?.cancel();
        sub.cancel();
        _exchange.abort();
        if (!done.isCompleted) done.complete(false);
        return;
      }
      armIdle();
    }, onError: (Object e, StackTrace st) {
      idle?.cancel();
      if (!done.isCompleted) done.completeError(e, st);
    }, onDone: () {
      idle?.cancel();
      if (!done.isCompleted) done.complete(true);
    }, cancelOnError: true);
    armIdle();
    final bool complete = await done.future;
    return complete ? out.takeBytes() : null;
  }

  Future<void> discard() async {
    _exchange.abort();
  }
}

/// One call: the request, its redirects, and the timeouts OkHttp would apply.
final class _Exchange {
  _Exchange(this._client) : _started = Stopwatch()..start();

  final WebClient _client;
  final Stopwatch _started;
  Completer<void>? _abort;

  /// How long the next wait may last: the read timeout, cut to what is left of the call timeout.
  Duration? nextWait() {
    int? ms = _client.readTimeoutMillis > 0 ? _client.readTimeoutMillis : null;
    if (_client.callTimeoutMillis > 0) {
      final int left = _client.callTimeoutMillis - _started.elapsedMilliseconds;
      ms = ms == null || left < ms ? (left < 1 ? 1 : left) : ms;
    }
    return ms == null ? null : Duration(milliseconds: ms);
  }

  void abort() {
    final Completer<void>? a = _abort;
    if (a != null && !a.isCompleted) a.complete();
  }

  /// OkHttp's RetryAndFollowUpInterceptor allows 20 follow-ups.
  static const int _maxFollowUps = 20;

  Future<_Fetched> run(HttpUrl first, Map<String, String> headers) async {
    HttpUrl url = first;
    int followUps = 0;
    while (true) {
      _abort = Completer<void>();
      final http.AbortableRequest request = http.AbortableRequest('GET', Uri.parse(url.toString()),
          abortTrigger: _abort!.future)
        ..followRedirects = false
        ..headers.addAll(headers);
      final Future<http.StreamedResponse> sent = _client.client.send(request);
      final Duration? wait = nextWait();
      final http.StreamedResponse response;
      try {
        response = wait == null ? await sent : await sent.timeout(wait);
      } on TimeoutException {
        abort();
        rethrow;
      }
      final int code = response.statusCode;
      final String? location = response.headers['location'];
      if (_client.followRedirects && const <int>{300, 301, 302, 303, 307, 308}.contains(code) && location != null) {
        final HttpUrl? next = url.resolve(location);
        if (next != null && (next.scheme == url.scheme || _client.followSslRedirects)) {
          abort();
          unawaited(response.stream.listen(null).cancel());
          if (++followUps > _maxFollowUps) throw http.ClientException('Too many follow-up requests: $followUps');
          url = next;
          continue;
        }
      }
      return _Fetched(url, code, response.headers['content-type'], response.stream, this);
    }
  }
}
