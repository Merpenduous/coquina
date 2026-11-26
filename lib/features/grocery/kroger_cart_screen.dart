// Todd's feedback (1.0.9): "send the whole list to Kroger cart with best guess, let you remove what you don't want and
// the search individually". Opened from a Kroger store's list (behind kKrogerEnabled, off until credentials exist):
// every item gets a best-guess product; take any out, or tap it to search Kroger yourself and pick another; then send.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/grocery/kroger_match.dart';
import '../../domain/model/models.dart';
import '../../services/kroger/kroger_api.dart';
import '../common/messages.dart';

/// One grocery item and the product it will be sent as (null = no good match yet).
class KrogerLine {
  KrogerLine(this.item, {this.product, this.searching = true, this.removed = false});

  final GroceryItem item;
  KrogerProduct? product;
  bool searching;
  bool removed;
}

class KrogerCartScreen extends StatefulWidget {
  const KrogerCartScreen({super.key, required this.api, required this.items, required this.onBack, this.onSent});

  final KrogerApi api;
  final List<GroceryItem> items;
  final VoidCallback onBack;

  /// After a successful send: these items are in the Kroger cart.
  final ValueChanged<List<GroceryItem>>? onSent;

  @override
  State<KrogerCartScreen> createState() => _KrogerCartScreenState();
}

class _KrogerCartScreenState extends State<KrogerCartScreen> {
  late final List<KrogerLine> _lines = <KrogerLine>[for (final GroceryItem g in widget.items) KrogerLine(g)];
  bool _sending = false;
  String? _problem;
  bool _needsSignIn = false;

  @override
  void initState() {
    super.initState();
    for (final KrogerLine l in _lines) {
      unawaited(_guess(l));
    }
  }

  Future<void> _guess(KrogerLine l) async {
    final String term = KrogerMatch.searchTerm(l.item.name);
    List<KrogerProduct> found;
    try {
      found = await widget.api.search(term);
    } on Object {
      found = const <KrogerProduct>[];
    }
    if (!mounted) return;
    setState(() {
      l.product = KrogerMatch.best(term, found);
      l.searching = false;
    });
  }

  Future<void> _pick(KrogerLine l) async {
    final KrogerProduct? p = await showModalBottomSheet<KrogerProduct>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (BuildContext ctx) => _SearchSheet(api: widget.api, start: KrogerMatch.searchTerm(l.item.name)),
    );
    if (p != null && mounted) {
      setState(() {
        l.product = p;
        l.removed = false;
      });
    }
  }

  Future<void> _send() async {
    final List<KrogerLine> go = <KrogerLine>[for (final KrogerLine l in _lines) if (!l.removed && l.product != null) l];
    if (go.isEmpty) return;
    setState(() {
      _sending = true;
      _problem = null;
      _needsSignIn = false;
    });
    try {
      await widget.api.addToCart(<(String, int)>[for (final KrogerLine l in go) (l.product!.upc, 1)]);
      if (!mounted) return;
      widget.onSent?.call(<GroceryItem>[for (final KrogerLine l in go) l.item]);
      showToast(context, 'Sent ${go.length} item${go.length == 1 ? '' : 's'} to your Kroger cart');
      widget.onBack();
    } on KrogerProblem catch (e) {
      if (mounted) {
        setState(() {
          _problem = e.message;
          _needsSignIn = e.needsSignIn;
        });
      }
    } on Object {
      if (mounted) setState(() => _problem = "Couldn't reach Kroger. Try again in a minute.");
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final int ready = _lines.where((KrogerLine l) => !l.removed && l.product != null).length;
    return Scaffold(
      backgroundColor: scheme.surface,
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(Spacing.lg),
          child: PrimaryPillButton(
            _sending ? 'Sending…' : 'Send $ready to Kroger cart',
            onPressed: _send,
            enabled: ready > 0 && !_sending,
          ),
        ),
      ),
      body: Column(
        children: <Widget>[
          SubTopBar(title: 'Kroger cart', onNav: widget.onBack),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
              children: <Widget>[
                Text(
                  "Best guesses for your list. Take out what you don't want, or tap one to pick something else. "
                  'Nothing is sent until you tap Send.',
                  style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
                ),
                if (_problem != null)
                  Padding(
                    padding: const EdgeInsets.only(top: Spacing.sm),
                    child: NoteCard(
                      icon: _needsSignIn ? Icons.login_rounded : Icons.error_outline_rounded,
                      bold: '',
                      text: _problem!,
                      tone: NoteTone.warn,
                    ),
                  ),
                for (final KrogerLine l in _lines)
                  _LineRow(
                    key: ValueKey<String>('kroger-${l.item.id}'),
                    line: l,
                    onPick: () => unawaited(_pick(l)),
                    onToggle: () => setState(() => l.removed = !l.removed),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LineRow extends StatelessWidget {
  const _LineRow({super.key, required this.line, required this.onPick, required this.onToggle});

  final KrogerLine line;
  final VoidCallback onPick;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final KrogerProduct? p = line.product;
    final Color fg = line.removed ? scheme.onSurfaceVariant : scheme.onSurface;
    final String sub = line.searching
        ? 'Looking at Kroger…'
        : p == null
            ? 'No good match. Tap to search.'
            : <String>[p.description, if (p.size != null) p.size!, if (p.price != null) '\$${p.price!.toStringAsFixed(2)}'].join(' · ');
    return InkWell(
      onTap: line.searching ? null : onPick,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(line.item.name,
                      style: text.bodyLarge!.copyWith(
                          color: fg, decoration: line.removed ? TextDecoration.lineThrough : null, decorationColor: fg)),
                  Text(sub, style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
            IconButton(
              onPressed: onToggle,
              icon: Icon(line.removed ? Icons.undo_rounded : Icons.close_rounded,
                  semanticLabel: line.removed ? 'Put ${line.item.name} back' : 'Take ${line.item.name} out'),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchSheet extends StatefulWidget {
  const _SearchSheet({required this.api, required this.start});

  final KrogerApi api;
  final String start;

  @override
  State<_SearchSheet> createState() => _SearchSheetState();
}

class _SearchSheetState extends State<_SearchSheet> {
  late final TextEditingController _q = TextEditingController(text: widget.start);
  List<KrogerProduct> _found = const <KrogerProduct>[];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_search());
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() => _busy = true);
    List<KrogerProduct> f;
    try {
      f = await widget.api.search(_q.text);
    } on Object {
      f = const <KrogerProduct>[];
    }
    if (mounted) {
      setState(() {
        _found = f;
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
              child: TextField(
                controller: _q,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => unawaited(_search()),
                decoration: const InputDecoration(labelText: 'Search Kroger', prefixIcon: Icon(Icons.search_rounded)),
              ),
            ),
            Expanded(
              child: _busy
                  ? const Center(child: CircularProgressIndicator())
                  : _found.isEmpty
                      ? Center(child: Text('Nothing found.', style: text.bodyMedium))
                      : ListView(
                          children: <Widget>[
                            for (final KrogerProduct p in _found)
                              ListTile(
                                title: Text(p.description),
                                subtitle: Text(<String>[
                                  if (p.brand != null) p.brand!,
                                  if (p.size != null) p.size!,
                                  if (p.price != null) '\$${p.price!.toStringAsFixed(2)}',
                                  if (!p.inStock) 'out of stock',
                                ].join(' · ')),
                                onTap: () => Navigator.of(context).pop(p),
                              ),
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
