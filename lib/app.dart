// MainActivity + RecipeTheme + the shared-link half of RecipeNavHost.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'design/components.dart';
import 'design/theme.dart';
import 'features/common/ai_consent_sheet.dart';
import 'features/shell/app_router.dart';
import 'features/shell/providers.dart';
import 'features/shell/routes.dart';
import 'importer/recipe_importer.dart';
import 'services/ai/ai_gate.dart';
import 'services/cloud_services.dart';

/// A link or file shared in (Kotlin MainActivity's `sharedUrl` / `sharedZip`), held until first run is done and then
/// opened once. Phase 6: on Android `AppIntake` (features/common/intake.dart) feeds it from ACTION_SEND / ACTION_VIEW;
/// iPhone's share intake is Phase 7. Kept in memory only (Kotlin also saved it in the activity's instance state, so a
/// share pending under first run survived process death; here it does not).
class PendingShare extends ChangeNotifier {
  String? _url;
  String? _zip;
  String? _text;

  String? get url => _url;
  String? get zip => _zip;

  /// Fable-pass fix: text shared in with no link in it (Kotlin dropped it: it went to the importer as a "link" and
  /// failed). Opened in Write my own, pasted into "Paste it all".
  String? get text => _text;

  set text(String? v) {
    _text = v;
    notifyListeners();
  }

  /// Kotlin MainActivity `sharedLink()`: text shared in (ACTION_SEND text/*). A link in it opens the importer; text
  /// with no link opens Write my own with the text (Fable-pass fix). The platform intake calls this.
  void receiveText(String? shared) {
    final String? link = SharedText.firstUrl(shared);
    if (link != null) {
      url = link;
    } else if (shared != null && shared.trim().isNotEmpty) {
      text = shared.trim();
    }
  }

  set url(String? v) {
    _url = v;
    notifyListeners();
  }

  set zip(String? v) {
    _zip = v;
    notifyListeners();
  }
}

final Provider<PendingShare> pendingShareProvider = Provider<PendingShare>((Ref ref) {
  final PendingShare share = PendingShare();
  ref.onDispose(share.dispose);
  return share;
});

/// The Coquina app. Light and dark follow the phone, as in the Kotlin app. [initialLocation] is the start
/// destination (see [startLocation]).
class CoquinaApp extends ConsumerStatefulWidget {
  const CoquinaApp({super.key, required this.initialLocation, this.themeMode = ThemeMode.system});

  final String initialLocation;
  final ThemeMode themeMode;

  @override
  ConsumerState<CoquinaApp> createState() => _CoquinaAppState();
}

class _CoquinaAppState extends ConsumerState<CoquinaApp> {
  late final GoRouter _router = buildRouter(initialLocation: widget.initialLocation);
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  late final PendingShare _share = ref.read(pendingShareProvider);
  AppLifecycleListener? _lifecycle;
  StreamSubscription<String?>? _familyLink;
  StreamSubscription<(String, String)>? _familyPush;
  OverlayEntry? _toast;

  @override
  void initState() {
    super.initState();
    // M2-sync: live Firestore listeners only while the app is on screen (no-op when signed out or with the fake).
    _cloud.sync.start();
    // Todd's change (1.0.27): coming back to the app asks again whether this account may sync (a pack bought on the
    // web or another phone turns backup on here too).
    _lifecycle = AppLifecycleListener(onShow: () {
      _cloud.sync.start();
      unawaited(_cloud.syncGate?.recheck());
    }, onHide: _cloud.sync.stop);
    _share.addListener(_openShared);
    _router.routerDelegate.addListener(_openShared);
    // Family (2026-11-27): an invite link opens Settings > Family with its code filled in.
    _familyLink = _cloud.family?.pendingCode.stream.listen((_) => _openShared());
    // Todd's change (1.0.37): a family grocery notification that arrives while the app is open shows at the top.
    _familyPush = _cloud.familyNotify?.foreground.listen(_showPush, onError: (Object _) {});
    // 1.0.13: the advanced features gate asks through the app's navigator (consent sheet; no actions -> the packs
    // screen with its example).
    final AiGate? gate = _cloud.aiGate;
    if (gate != null) {
      gate.askConsent = () async {
        final BuildContext? c = _router.routerDelegate.navigatorKey.currentContext;
        if (c == null || !c.mounted) return false;
        return showAiConsentSheet(c);
      };
      gate.onOutOfActions = () {
        final String top = _router.routerDelegate.currentConfiguration.uri.path;
        if (top != Routes.plus) _router.push(Routes.plus);
      };
    }
  }

  /// A link shared in during first run is held until first run is done, then opened: importing on top of the welcome
  /// would skip first run and leave it under the import on the back stack.
  void _openShared() {
    final String top = _router.routerDelegate.currentConfiguration.uri.path;
    if (top.isEmpty || top == Routes.firstRun) return;
    final String? url = _share.url;
    if (url != null) {
      _share.url = null;
      final String to = Routes.importLink(url);
      top == '/import-link' ? _router.pushReplacement(to) : _router.push(to);
    }
    final String? text = _share.text;
    if (text != null) {
      _share.text = null;
      final String to = Routes.writeOwnText(text);
      top == Routes.writeOwn ? _router.pushReplacement(to) : _router.push(to);
    }
    if (_cloud.family?.pendingCode.value != null) {
      final String? code = _cloud.family!.consumeCode();
      if (code != null) _router.push(Routes.family(code));
    }
    final String? zip = _share.zip;
    if (zip != null) {
      _share.zip = null;
      // A new file takes the place of one being looked at; an import already confirmed goes on by itself.
      final String to = Routes.importFile(zip);
      top == '/import-file' ? _router.pushReplacement(to) : _router.push(to);
    }
  }

  void _showPush((String, String) m) {
    final OverlayState? overlay = _router.routerDelegate.navigatorKey.currentState?.overlay;
    if (overlay == null) return;
    _toast?.remove();
    final OverlayEntry entry = OverlayEntry(
      builder: (BuildContext context) => PushToast(title: m.$1, body: m.$2, onClose: () => _closeToast()),
    );
    _toast = entry;
    overlay.insert(entry);
    Future<void>.delayed(const Duration(seconds: 6), () {
      if (identical(_toast, entry)) _closeToast();
    });
  }

  void _closeToast() {
    _toast?.remove();
    _toast = null;
  }

  @override
  void dispose() {
    _closeToast();
    unawaited(_familyPush?.cancel());
    _cloud.aiGate?.askConsent = null;
    _cloud.aiGate?.onOutOfActions = null;
    _share.removeListener(_openShared);
    _router.routerDelegate.removeListener(_openShared);
    _lifecycle?.dispose();
    unawaited(_familyLink?.cancel());
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
        title: 'Coquina',
        theme: coquinaTheme(Brightness.light),
        darkTheme: coquinaTheme(Brightness.dark),
        themeMode: widget.themeMode,
        debugShowCheckedModeBanner: false,
        routerConfig: _router,
        builder: (BuildContext context, Widget? child) => withCoquinaTextBehavior(
          CloudPhotosScope(photos: _cloud.cloudPhotos, child: child ?? const SizedBox.shrink()),
        ),
      );
}

/// Todd's change (1.0.37): a push that arrives while Coquina is open (the OS only shows them when it is not).
class PushToast extends StatelessWidget {
  const PushToast({super.key, required this.title, required this.body, required this.onClose});

  final String title;
  final String body;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return Positioned(
      left: 12,
      right: 12,
      top: MediaQuery.paddingOf(context).top + 8,
      child: Material(
        key: const ValueKey<String>('push-toast'),
        elevation: 6,
        borderRadius: BorderRadius.circular(16),
        color: scheme.inverseSurface,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onClose,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Row(children: <Widget>[
              Icon(Icons.shopping_cart_rounded, color: scheme.onInverseSurface),
              const SizedBox(width: 12),
              Expanded(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  if (title.isNotEmpty) Text(title, style: text.titleSmall!.copyWith(color: scheme.onInverseSurface)),
                  Text(body, style: text.bodyMedium!.copyWith(color: scheme.onInverseSurface)),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
