// Todd's change (1.0.17): "Add a browser where there's an overlay button that says add to recipe box." + "Browser only
// shows when adding by site." Opened only from Import a recipe (the from-a-website choice). An address/search bar,
// back / forward / reload, a progress bar, and a floating "Add to recipe box" button that lights up when the page
// carries schema.org Recipe data. Tapping it imports the page already loaded (no second fetch) with the URL importer,
// then the usual Check screen, then "Saved" with Open recipe / Keep browsing.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../design/components.dart';
import '../../../design/spacing.dart';
import '../../../importer/page_has_recipe.dart';
import '../../../importer/recipe_importer.dart';
import '../../common/advanced_features.dart';
import '../../shell/providers.dart';
import '../add_controllers.dart';
import 'browser_logic.dart';
import 'browser_view.dart';

/// Todd's change (1.0.17): the plain words the browser uses.
abstract final class BrowserText {
  static const String title = 'Browse';
  static const String addressHint = 'Search or type a site';
  static const String start = 'Search for a recipe, or type a site.';
  static const String add = 'Add to recipe box';
  static const String reading = 'Reading the page…';
  static const String noRecipe = 'No recipe found on this page.';
  static const String writeIt = 'Write it in instead';
  static const String snapIt = 'Snap a screenshot';
  static const String saved = 'Saved.';
  static const String savedText = "It's in your recipe box.";
  static const String openRecipe = 'Open recipe';
  static const String keepBrowsing = 'Keep browsing';
}

class BrowserScreen extends ConsumerStatefulWidget {
  const BrowserScreen({
    super.key,
    this.initialUrl,
    required this.onClose,
    required this.onReview,
    required this.onOpenRecipe,
    required this.onWriteOwn,
    this.onSnap,
    this.detectRecipe,
  });

  /// Loaded straight away when set (a link already typed on Import a recipe).
  final String? initialUrl;
  final VoidCallback onClose;

  /// Opens the Check screen on a draft; completes with the saved recipe's id, or null when it was closed unsaved.
  final Future<String?> Function(String draftKey) onReview;
  final ValueChanged<String> onOpenRecipe;

  /// Import a recipe's own fallback.
  final VoidCallback onWriteOwn;

  /// Snap a recipe; offered only while Advanced features are on.
  final VoidCallback? onSnap;

  /// Null = [pageHasRecipe] off the UI thread. Tests pass it inline.
  final Future<bool> Function(String html)? detectRecipe;

  @override
  ConsumerState<BrowserScreen> createState() => _BrowserScreenState();
}

sealed class _Panel {
  const _Panel();
}

class _NoPanel extends _Panel {
  const _NoPanel();
}

class _Importing extends _Panel {
  const _Importing();
}

class _NoRecipe extends _Panel {
  const _NoRecipe();
}

class _Failed extends _Panel {
  const _Failed(this.message);

  final String message;
}

class _Saved extends _Panel {
  const _Saved(this.id);

  final String id;
}

class _BrowserScreenState extends ConsumerState<BrowserScreen> {
  late final BrowserView _view;
  final TextEditingController _address = TextEditingController();
  final FocusNode _addressFocus = FocusNode();

  bool _started = false;
  bool _loading = false;
  int _progress = 0;
  String? _url;
  bool _canBack = false;
  bool _canForward = false;

  /// The page this detection is for; a newer page makes an older answer stale.
  int _page = 0;
  String? _html;
  bool _hasRecipe = false;
  _Panel _panel = const _NoPanel();

  @override
  void initState() {
    super.initState();
    _view = ref.read(browserViewFactoryProvider)(BrowserEvents(
      onPageStarted: _pageStarted,
      onProgress: (int p) {
        if (mounted) setState(() => _progress = p.clamp(0, 100));
      },
      onPageFinished: _pageFinished,
      onUrlChanged: _urlChanged,
      onOpenOutside: (String url) => unawaited(ref.read(platformActionsProvider).openUrl(url)),
    ));
    final String? first = widget.initialUrl == null ? null : addressToUrl(widget.initialUrl!);
    if (first != null) {
      _address.text = first;
      WidgetsBinding.instance.addPostFrameCallback((_) => _open(first));
    }
  }

  @override
  void dispose() {
    _view.dispose();
    _address.dispose();
    _addressFocus.dispose();
    super.dispose();
  }

  void _submit(String text) {
    final String? url = addressToUrl(text);
    if (url == null) return;
    _addressFocus.unfocus();
    _open(url);
  }

  void _open(String url) {
    if (!mounted) return;
    setState(() => _started = true);
    unawaited(_view.load(url));
  }

  void _pageStarted(String url) {
    if (!mounted) return;
    _page++;
    setState(() {
      _started = true;
      _loading = true;
      _progress = 0;
      _url = url;
      _html = null;
      _hasRecipe = false;
      if (_panel is! _Importing) _panel = const _NoPanel();
      if (!_addressFocus.hasFocus) _address.text = url;
    });
    unawaited(_refreshHistory());
  }

  void _urlChanged(String url) {
    if (!mounted) return;
    setState(() {
      _url = url;
      if (!_addressFocus.hasFocus) _address.text = url;
    });
    unawaited(_refreshHistory());
  }

  Future<void> _pageFinished(String url) async {
    if (!mounted) return;
    final int page = _page;
    setState(() {
      _loading = false;
      _progress = 100;
      _url = url;
      if (!_addressFocus.hasFocus) _address.text = url;
    });
    unawaited(_refreshHistory());
    final String? html = await _view.pageHtml();
    if (!mounted || page != _page || html == null) return;
    _html = html;
    final Future<bool> Function(String) detect =
        widget.detectRecipe ?? (String h) => compute<String, bool>(pageHasRecipe, h);
    bool found;
    try {
      found = await detect(html);
    } on Object {
      found = false;
    }
    if (mounted && page == _page) setState(() => _hasRecipe = found);
  }

  Future<void> _refreshHistory() async {
    final bool back = await _view.canGoBack();
    final bool forward = await _view.canGoForward();
    if (mounted && (back != _canBack || forward != _canForward)) {
      setState(() {
        _canBack = back;
        _canForward = forward;
      });
    }
  }

  Future<void> _add() async {
    final String? url = _url;
    if (url == null || _panel is _Importing) return;
    final int page = _page;
    setState(() => _panel = const _Importing());
    // Let "Reading the page…" show before the page is parsed.
    await Future<void>.delayed(Duration.zero);
    final String? html = _html ?? await _view.pageHtml();
    final RecipeImporter importer = ref.read(recipeImporterProvider);
    ImportResult result;
    try {
      result = (html != null && importer is HtmlRecipeImporter)
          ? (importer as HtmlRecipeImporter).importHtml(html, url)
          : await importer.import(url);
    } on Object {
      result = const ImportResultFailure(ImportError.unknown);
    }
    if (!mounted || page != _page) {
      if (mounted) setState(() => _panel = const _NoPanel());
      return;
    }
    switch (result) {
      case ImportResultFailure(:final ImportError error):
        setState(() => _panel = error == ImportError.noRecipe ? const _NoRecipe() : _Failed(error.message));
      case ImportResultSuccess(:final ParsedRecipe parsed, :final String finalUrl):
        String key;
        try {
          key = await stashImported(ref.read(cloudServicesProvider), parsed, finalUrl);
        } on Object {
          if (mounted) setState(() => _panel = _Failed(ImportError.unknown.message));
          return;
        }
        if (!mounted) return;
        setState(() => _panel = const _NoPanel());
        final String? savedId = await widget.onReview(key);
        if (mounted && savedId != null) setState(() => _panel = _Saved(savedId));
    }
  }

  void _keepBrowsing() => setState(() => _panel = const _NoPanel());

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return PopScope<Object?>(
      canPop: !_canBack,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop) unawaited(_view.back());
      },
      child: Material(
        color: scheme.surface,
        child: Column(
          children: <Widget>[
            SubTopBar(
              title: BrowserText.title,
              navIcon: Icons.close_rounded,
              navDescription: 'Close',
              onNav: widget.onClose,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.xs),
              child: Row(
                children: <Widget>[
                  IconButton(
                    onPressed: _canBack ? () => unawaited(_view.back()) : null,
                    icon: const Icon(Icons.arrow_back_rounded, semanticLabel: 'Back'),
                  ),
                  IconButton(
                    onPressed: _canForward ? () => unawaited(_view.forward()) : null,
                    icon: const Icon(Icons.arrow_forward_rounded, semanticLabel: 'Forward'),
                  ),
                  Expanded(
                    child: TextField(
                      key: const ValueKey<String>('browser-address'),
                      controller: _address,
                      focusNode: _addressFocus,
                      autofocus: widget.initialUrl == null,
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.go,
                      autocorrect: false,
                      enableSuggestions: false,
                      onSubmitted: _submit,
                      onTap: () => _address.selection =
                          TextSelection(baseOffset: 0, extentOffset: _address.text.length),
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText: BrowserText.addressHint,
                        prefixIcon: Icon(Icons.search_rounded),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: _started ? () => unawaited(_view.reload()) : null,
                    icon: const Icon(Icons.refresh_rounded, semanticLabel: 'Reload'),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 3,
              child: _loading
                  ? LinearProgressIndicator(value: _progress <= 0 ? null : _progress / 100)
                  : const SizedBox.shrink(),
            ),
            Expanded(
              child: Stack(
                children: <Widget>[
                  Positioned.fill(
                    child: _started
                        ? _view.build(context)
                        : Center(
                            child: Padding(
                              padding: const EdgeInsets.all(Spacing.xl),
                              child: Text(
                                BrowserText.start,
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyLarge!.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ),
                          ),
                  ),
                  if (_started)
                    Positioned(
                      left: Spacing.lg,
                      right: Spacing.lg,
                      bottom: MediaQuery.paddingOf(context).bottom + Spacing.lg,
                      child: _overlay(context),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _overlay(BuildContext context) {
    final _Panel panel = _panel;
    if (panel is _NoPanel) {
      return Center(
        child: AddToRecipeBoxButton(highlighted: _hasRecipe, onPressed: _url == null ? null : _add),
      );
    }
    final bool advanced = advancedFeaturesOn(ref);
    final List<Widget> children = switch (panel) {
      _Importing() => <Widget>[
          Text(BrowserText.reading, style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: Spacing.sm),
          const LinearProgressIndicator(),
        ],
      _NoRecipe() => <Widget>[
          const NoteCard(icon: Icons.travel_explore_rounded, bold: BrowserText.noRecipe, text: '', tone: NoteTone.warn),
          const SizedBox(height: Spacing.sm),
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: <Widget>[
              OutlinePillButton(BrowserText.writeIt, onPressed: widget.onWriteOwn, icon: Icons.edit_note_rounded),
              // Snap may hand hard-to-read text to advanced features, so it is offered only while they are on.
              if (advanced && widget.onSnap != null)
                OutlinePillButton(BrowserText.snapIt, onPressed: widget.onSnap!, icon: Icons.photo_camera_rounded),
              OutlinePillButton(BrowserText.keepBrowsing, onPressed: _keepBrowsing),
            ],
          ),
        ],
      _Failed(:final String message) => <Widget>[
          NoteCard(icon: Icons.error_outline_rounded, bold: '', text: message, tone: NoteTone.warn),
          const SizedBox(height: Spacing.sm),
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: <Widget>[
              OutlinePillButton(BrowserText.writeIt, onPressed: widget.onWriteOwn, icon: Icons.edit_note_rounded),
              OutlinePillButton(BrowserText.keepBrowsing, onPressed: _keepBrowsing),
            ],
          ),
        ],
      _Saved(:final String id) => <Widget>[
          const NoteCard(icon: Icons.check_circle_rounded, bold: BrowserText.saved, text: BrowserText.savedText),
          const SizedBox(height: Spacing.sm),
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: <Widget>[
              PrimaryPillButton(BrowserText.openRecipe, onPressed: () {
                _keepBrowsing();
                widget.onOpenRecipe(id);
              }),
              OutlinePillButton(BrowserText.keepBrowsing, onPressed: _keepBrowsing),
            ],
          ),
        ],
      _NoPanel() => const <Widget>[],
    };
    return Semantics(
      liveRegion: true,
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        elevation: 6,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(Spacing.md),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        ),
      ),
    );
  }
}

/// Todd's change (1.0.17): the floating "Add to recipe box" button. [highlighted] (the accent colour) when the page
/// has recipe data; muted otherwise, and still tappable (it then says plainly that there is no recipe).
class AddToRecipeBoxButton extends StatelessWidget {
  const AddToRecipeBoxButton({super.key, required this.highlighted, required this.onPressed});

  final bool highlighted;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color bg = highlighted ? scheme.primary : scheme.surfaceContainerHighest;
    final Color fg = highlighted ? scheme.onPrimary : scheme.onSurfaceVariant;
    return FilledButton.icon(
      key: const ValueKey<String>('browser-add'),
      onPressed: onPressed,
      icon: const Icon(Icons.add_rounded, size: 20),
      label: const Text(BrowserText.add),
      style: FilledButton.styleFrom(
        backgroundColor: bg,
        foregroundColor: fg,
        minimumSize: const Size(58, 48),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
        elevation: highlighted ? 6 : 2,
        shadowColor: Colors.black54,
        textStyle: Theme.of(context).textTheme.labelLarge,
      ),
    );
  }
}
