// Todd's change (1.0.17): the in-app browser's web view, behind a small seam so screen tests can fake it (a platform
// web view does not run under `flutter test`). The real one is webview_flutter.
//
// Pop-ups: nothing is injected into pages. webview_flutter does not open new windows: on Android multiple windows are
// off (a target=_blank link loads in this view, a script's window.open is dropped); on iOS JavaScript cannot open
// windows by itself. Cookie banners are left to the page.
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'browser_logic.dart';

/// What the page tells the browser screen.
class BrowserEvents {
  const BrowserEvents({
    required this.onPageStarted,
    required this.onProgress,
    required this.onPageFinished,
    required this.onUrlChanged,
    required this.onOpenOutside,
  });

  final ValueChanged<String> onPageStarted;

  /// 0 to 100.
  final ValueChanged<int> onProgress;
  final ValueChanged<String> onPageFinished;
  final ValueChanged<String> onUrlChanged;

  /// A tel: or mailto: link was tapped.
  final ValueChanged<String> onOpenOutside;
}

/// The web view the browser screen drives.
abstract class BrowserView {
  Widget build(BuildContext context);
  Future<void> load(String url);
  Future<void> back();
  Future<void> forward();
  Future<void> reload();
  Future<bool> canGoBack();
  Future<bool> canGoForward();

  /// The loaded page's HTML, read with [readPageScript] (the only script the browser runs). Null when unreadable.
  Future<String?> pageHtml();
  void dispose();
}

typedef BrowserViewFactory = BrowserView Function(BrowserEvents events);

/// Tests override this with a fake view.
final Provider<BrowserViewFactory> browserViewFactoryProvider =
    Provider<BrowserViewFactory>((Ref ref) => WebViewBrowserView.new);

/// webview_flutter.
class WebViewBrowserView implements BrowserView {
  WebViewBrowserView(BrowserEvents events) {
    _controller
      // Most recipe sites need JavaScript to show the page at all.
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: events.onPageStarted,
        onProgress: events.onProgress,
        onPageFinished: events.onPageFinished,
        onUrlChange: (UrlChange change) {
          final String? url = change.url;
          if (url != null) events.onUrlChanged(url);
        },
        onNavigationRequest: (NavigationRequest request) {
          switch (navigationFor(request.url)) {
            case BrowserNavigation.allow:
              return NavigationDecision.navigate;
            case BrowserNavigation.openOutside:
              if (request.isMainFrame) events.onOpenOutside(request.url);
              return NavigationDecision.prevent;
            case BrowserNavigation.block:
              return NavigationDecision.prevent;
          }
        },
      ));
  }

  final WebViewController _controller = WebViewController();

  @override
  Widget build(BuildContext context) => WebViewWidget(controller: _controller);

  @override
  Future<void> load(String url) async {
    final Uri? uri = Uri.tryParse(url);
    if (uri != null) await _controller.loadRequest(uri);
  }

  @override
  Future<void> back() => _controller.goBack();

  @override
  Future<void> forward() => _controller.goForward();

  @override
  Future<void> reload() => _controller.reload();

  @override
  Future<bool> canGoBack() => _controller.canGoBack();

  @override
  Future<bool> canGoForward() => _controller.canGoForward();

  @override
  Future<String?> pageHtml() async {
    try {
      return decodePageHtml(await _controller.runJavaScriptReturningResult(readPageScript));
    } on Object {
      return null;
    }
  }

  @override
  void dispose() {}
}
