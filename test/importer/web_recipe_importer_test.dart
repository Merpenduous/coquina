// Port of importer/src/test/.../WebRecipeImporterTest.kt: same test names, inputs and expected values.
//
// OkHttp's MockWebServer becomes [_MockWebServer], a real dart:io server on the loopback interface, so redirects,
// timeouts, oversized bodies and a refused connection go through the same client code the app uses.
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:coquina/importer/impl.dart';
import 'package:coquina/importer/recipe_importer.dart';
import 'package:test/test.dart';

String fixture(String name) => File('test/importer/fixtures/$name').readAsStringSync();

final class _MockResponse {
  _MockResponse({this.code = 200, Map<String, String>? headers, List<int>? body, this.headersDelay})
      : headers = headers ?? <String, String>{},
        body = body ?? const <int>[];

  final int code;
  final Map<String, String> headers;
  final List<int> body;
  final Duration? headersDelay;
}

final class _RecordedRequest {
  _RecordedRequest(this.path, this.headers);

  final String path;
  final HttpHeaders headers;

  String? header(String name) => headers.value(name);
}

/// The parts of okhttp3.mockwebserver.MockWebServer the Kotlin test uses.
final class _MockWebServer {
  HttpServer? _server;
  final Queue<_MockResponse> _queue = Queue<_MockResponse>();
  final Queue<_RecordedRequest> _requests = Queue<_RecordedRequest>();
  int requestCount = 0;
  late int port;

  Future<void> start() async {
    final HttpServer server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    port = server.port;
    server.autoCompress = false;
    server.listen(_handle);
  }

  Future<void> _handle(HttpRequest request) async {
    requestCount++;
    _requests.add(_RecordedRequest(request.uri.toString(), request.headers));
    await request.drain<void>();
    final _MockResponse r = _queue.isEmpty ? _MockResponse(code: 404) : _queue.removeFirst();
    try {
      if (r.headersDelay != null) await Future<void>.delayed(r.headersDelay!);
      request.response.statusCode = r.code;
      r.headers.forEach(request.response.headers.set);
      request.response.contentLength = r.body.length;
      const int chunk = 64 * 1024;
      for (int i = 0; i < r.body.length; i += chunk) {
        request.response.add(r.body.sublist(i, i + chunk > r.body.length ? r.body.length : i + chunk));
        await request.response.flush();
      }
      await request.response.close();
    } on Object {
      // The client hung up (too large, timed out): nothing to do.
    }
  }

  void enqueue(_MockResponse response) => _queue.add(response);

  String url(String path) => 'http://127.0.0.1:$port$path';

  _RecordedRequest takeRequest() => _requests.removeFirst();

  Future<void> shutdown() async {
    await _server?.close(force: true);
    _server = null;
  }
}

void main() {
  late _MockWebServer server;
  final WebRecipeImporter importer = WebRecipeImporter();

  _MockResponse html(String body, [int code = 200]) => _MockResponse(
        code: code,
        headers: <String, String>{'Content-Type': 'text/html; charset=utf-8'},
        body: utf8.encode(body),
      );

  setUp(() async {
    server = _MockWebServer();
    await server.start();
  });

  tearDown(() async {
    await server.shutdown();
  });

  ImportResultFailure failure(ImportResult result) {
    expect(result, isA<ImportResultFailure>(), reason: 'expected failure, got $result');
    return result as ImportResultFailure;
  }

  test('success_followsRedirect_andReportsFinalUrl', () async {
    final String finalUrl = server.url('/recipes/lemon-chicken/');
    server.enqueue(_MockResponse(code: 301, headers: <String, String>{'Location': finalUrl}));
    server.enqueue(html(fixture('yoast-graph.html')));

    final ImportResult result = await importer.import(server.url('/r/abc'));

    expect(result, isA<ImportResultSuccess>(), reason: 'got $result');
    final ImportResultSuccess success = result as ImportResultSuccess;
    expect(success.finalUrl, finalUrl);
    expect(success.parsed.draft.sourceUrl, finalUrl);
    expect(success.parsed.draft.title, 'Weeknight Lemon Chicken');
    expect(server.requestCount, 2);
    final _RecordedRequest first = server.takeRequest();
    expect(first.header('User-Agent')!.contains('Mobile'), isTrue);
    expect(first.header('Accept')!.contains('text/html'), isTrue);
  });

  test('notFound', () async {
    server.enqueue(html('gone', 404));
    expect(failure(await importer.import(server.url('/x'))).error, ImportError.notFound);
    server.enqueue(html('gone', 410));
    expect(failure(await importer.import(server.url('/y'))).error, ImportError.notFound);
  });

  test('forbidden_isBlocked', () async {
    server.enqueue(html('no', 403));
    expect(failure(await importer.import(server.url('/x'))).error, ImportError.blocked);
  });

  test('serverError_isUnknownWithCode', () async {
    server.enqueue(html('oops', 503));
    final ImportResultFailure f = failure(await importer.import(server.url('/x')));
    expect(f.error, ImportError.unknown);
    expect(f.detail, 'HTTP 503');
  });

  test('oversizedBody_isTooLarge', () async {
    final List<int> chunk = List<int>.filled(64 * 1024, 'a'.codeUnitAt(0));
    final List<int> big = <int>[];
    while (big.length <= WebRecipeImporter.maxBytes) {
      big.addAll(chunk);
    }
    server.enqueue(_MockResponse(headers: <String, String>{'Content-Type': 'text/html'}, body: big));
    expect(failure(await importer.import(server.url('/big'))).error, ImportError.tooLarge);
  });

  test('nonHtmlContentType_isNoRecipe', () async {
    server.enqueue(_MockResponse(headers: <String, String>{'Content-Type': 'image/jpeg'}, body: utf8.encode('ÿØÿ')));
    expect(failure(await importer.import(server.url('/photo.jpg'))).error, ImportError.noRecipe);
    server.enqueue(_MockResponse(headers: <String, String>{'Content-Type': 'application/pdf'}, body: utf8.encode('%PDF-1.7')));
    expect(failure(await importer.import(server.url('/doc.pdf'))).error, ImportError.noRecipe);
  });

  test('pageWithoutRecipe_isNoRecipe', () async {
    server.enqueue(html(fixture('no-recipe.html')));
    expect(failure(await importer.import(server.url('/about'))).error, ImportError.noRecipe);
  });

  test('loginPage_isBlocked', () async {
    server.enqueue(html(fixture('login-wall.html')));
    expect(failure(await importer.import(server.url('/premium'))).error, ImportError.blocked);
    server.enqueue(html(fixture('paywall-text.html')));
    expect(failure(await importer.import(server.url('/stew'))).error, ImportError.blocked);
  });

  test('invalidUrls', () async {
    for (final String bad in <String>[
      '',
      '   ',
      'not a url',
      'ftp://example.com/recipe',
      'mailto:someone@example.com',
      'hello',
      'javascript:alert(1)',
    ]) {
      expect(failure(await importer.import(bad)).error, ImportError.invalidUrl, reason: bad);
    }
    expect(server.requestCount, 0);
  });

  test('normalise_addsSchemeAndTrims', () {
    expect(WebRecipeImporter.normalise('  example.com/pie ')?.toString(), 'https://example.com/pie');
    expect(WebRecipeImporter.normalise('http://example.com')?.toString(), 'http://example.com/');
    expect(WebRecipeImporter.normalise('example.com:8080/x')?.toString(), 'https://example.com:8080/x');
    expect(WebRecipeImporter.normalise('ftp://example.com'), isNull);
    expect(WebRecipeImporter.normalise('https://localhost:1234/'), isNotNull);
  });

  test('slowServer_isTimeout', () async {
    final WebClient quick = WebClient(readTimeoutMillis: 200, callTimeoutMillis: 2000);
    server.enqueue(_MockResponse(
      headers: <String, String>{'Content-Type': 'text/html; charset=utf-8'},
      body: utf8.encode(fixture('yoast-graph.html')),
      headersDelay: const Duration(seconds: 2),
    ));
    final ImportResultFailure f = failure(await WebRecipeImporter(client: quick).import(server.url('/slow')));
    expect(f.error, ImportError.timeout);
  });

  test('unreachableHost_isNoNetwork', () async {
    final int port = server.port;
    await server.shutdown();
    final ImportResultFailure f = failure(await importer.import('http://127.0.0.1:$port/gone'));
    expect(f.error, ImportError.noNetwork);
    server = _MockWebServer(); // tearDown shuts this one down
  });

  test('defaultClient_settings', () {
    final WebClient c = WebRecipeImporter.defaultClient();
    expect(c.followRedirects, isTrue);
    expect(c.connectTimeoutMillis, 15000);
    expect(c.readTimeoutMillis, 15000);
    expect(c.callTimeoutMillis, 20000);
  });

  test('sharedText_firstUrl', () {
    expect(SharedText.firstUrl('Look at this! https://example.com/pie. via Chrome'), 'https://example.com/pie');
    expect(SharedText.firstUrl('no link here'), isNull);
  });
}
