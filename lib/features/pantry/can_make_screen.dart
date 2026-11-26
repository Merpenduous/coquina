// Todd's feedback (1.0.4): "show the recipes you can make with what's in the pantry". Opened from the pantry's
// "You can make" card. Ready to cook first; then recipes one or two things short, saying what, with "Add to list".
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/grocery/grocery.dart';
import '../../domain/misc.dart';
import '../../domain/model/models.dart';
import '../../domain/pantry/what_can_i_make.dart';
import '../../services/cloud_services.dart';
import '../common/messages.dart';
import '../shell/providers.dart';

@immutable
class CanMakeUiState {
  const CanMakeUiState({this.loaded = false, this.pantryEmpty = false, this.matches = const <PantryMatch>[]});

  final bool loaded;
  final bool pantryEmpty;
  final List<PantryMatch> matches;

  List<PantryMatch> get ready => matches.where((PantryMatch m) => m.ready).toList();
  List<PantryMatch> get almost => matches.where((PantryMatch m) => !m.ready).toList();
}

class CanMakeController {
  CanMakeController(this._cloud) {
    _subs.add(_cloud.data.pantry.observe().listen((List<PantryItem> p) {
      _pantry = p;
      _work();
    }, onError: (Object _) {}));
    _subs.add(_cloud.data.recipes.observeAll().listen((List<Recipe> r) {
      _recipes = r;
      _work();
    }, onError: (Object _) {}));
  }

  final CloudServices _cloud;
  final ValueNotifier<CanMakeUiState> state = ValueNotifier<CanMakeUiState>(const CanMakeUiState());
  final List<StreamSubscription<Object?>> _subs = <StreamSubscription<Object?>>[];
  List<PantryItem>? _pantry;
  List<Recipe>? _recipes;
  int _run = 0;
  bool _disposed = false;

  void _work() {
    final List<PantryItem>? pantry = _pantry;
    final List<Recipe>? recipes = _recipes;
    if (pantry == null || recipes == null || _disposed) return;
    final int run = ++_run;
    // Its own event, so the first frame never waits for a big box; an answer overtaken by a newer list is dropped.
    unawaited(Future<List<PantryMatch>>(() => WhatCanIMake.of(recipes, pantry, keepGoing: () {
          if (run != _run) throw const _Stale();
        })).then((List<PantryMatch> m) {
      if (_disposed || run != _run) return;
      state.value = CanMakeUiState(loaded: true, pantryEmpty: pantry.isEmpty, matches: m);
    }, onError: (Object _) {}));
  }

  /// Puts what [match] is missing on the grocery list; returns how many lines were added.
  Future<int> addMissing(PantryMatch match) async {
    final List<GroceryItem> items = <GroceryItem>[
      for (final String name in match.missing)
        GroceryItem(Ids.newId(), GroceryMerger.keyOf(name), name,
            category: AisleCategorizer.categorize(name), manual: true),
    ];
    await _cloud.data.grocery.addItems(items);
    return items.length;
  }

  void dispose() {
    _disposed = true;
    for (final StreamSubscription<Object?> s in _subs) {
      unawaited(s.cancel());
    }
    state.dispose();
  }
}

class _Stale implements Exception {
  const _Stale();
}

/// "Need cumin and lime" / "Need cumin" (names lower-cased, as the pantry's "Probably low" line).
String missingLine(List<String> missing) {
  final List<String> n = missing.map((String s) => s.toLowerCase()).toList();
  return switch (n.length) {
    0 => '',
    1 => 'Need ${n[0]}',
    2 => 'Need ${n[0]} and ${n[1]}',
    _ => 'Need ${n.sublist(0, n.length - 1).join(', ')} and ${n.last}',
  };
}

class CanMakeScreen extends ConsumerStatefulWidget {
  const CanMakeScreen({super.key, required this.onBack, required this.onOpenRecipe});

  final VoidCallback onBack;
  final ValueChanged<String> onOpenRecipe;

  @override
  ConsumerState<CanMakeScreen> createState() => _CanMakeScreenState();
}

class _CanMakeScreenState extends ConsumerState<CanMakeScreen> {
  late final CanMakeController _vm = CanMakeController(ref.read(cloudServicesProvider));

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  Future<void> _addMissing(PantryMatch m) async {
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
    String text;
    try {
      final int n = await _vm.addMissing(m);
      text = n == 1 ? 'Added ${m.missing.single.toLowerCase()} to your list' : 'Added $n to your list';
    } on Object {
      text = "Couldn't add that. Please try again.";
    }
    if (!mounted || messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(coquinaSnackBar(context, text));
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final TextStyle muted = text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant);
    return Scaffold(
      backgroundColor: scheme.surface,
      body: Column(
        children: <Widget>[
          SubTopBar(title: 'You can make', onNav: widget.onBack),
          Expanded(
            child: ValueListenableBuilder<CanMakeUiState>(
              valueListenable: _vm.state,
              builder: (BuildContext context, CanMakeUiState s, _) {
                final List<Widget> children = <Widget>[];
                if (!s.loaded) {
                  children.add(Padding(
                    padding: const EdgeInsets.symmetric(vertical: Spacing.xl),
                    child: Text('Looking through your recipes…', style: muted, textAlign: TextAlign.center),
                  ));
                } else if (s.pantryEmpty) {
                  children.add(Padding(
                    padding: const EdgeInsets.symmetric(vertical: Spacing.xl),
                    child: Text("Add what's in your kitchen to the pantry, and the recipes you can make show here.",
                        style: muted, textAlign: TextAlign.center),
                  ));
                } else if (s.matches.isEmpty) {
                  children.add(Padding(
                    padding: const EdgeInsets.symmetric(vertical: Spacing.xl),
                    child: Text('Nothing yet: every recipe needs more than two things the pantry is missing.',
                        style: muted, textAlign: TextAlign.center),
                  ));
                } else {
                  final List<PantryMatch> ready = s.ready;
                  final List<PantryMatch> almost = s.almost;
                  if (ready.isNotEmpty) {
                    children.add(SectionHeader('Ready to cook · ${ready.length}'));
                    for (final PantryMatch m in ready) {
                      children.add(_MatchRow(
                        key: ValueKey<String>('can-make-${m.recipe.id}'),
                        match: m,
                        onOpen: () => widget.onOpenRecipe(m.recipe.id),
                      ));
                    }
                  }
                  if (almost.isNotEmpty) {
                    if (ready.isNotEmpty) children.add(const SizedBox(height: Spacing.lg));
                    children.add(SectionHeader('One or two things short · ${almost.length}'));
                    for (final PantryMatch m in almost) {
                      children.add(_MatchRow(
                        key: ValueKey<String>('almost-${m.recipe.id}'),
                        match: m,
                        onOpen: () => widget.onOpenRecipe(m.recipe.id),
                        onAddMissing: () => unawaited(_addMissing(m)),
                      ));
                    }
                  }
                }
                return ListView(
                  key: const ValueKey<String>('can-make-list'),
                  padding: const EdgeInsets.only(left: Spacing.lg, right: Spacing.lg, top: Spacing.md, bottom: Spacing.xl),
                  children: children,
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _MatchRow extends StatelessWidget {
  const _MatchRow({super.key, required this.match, required this.onOpen, this.onAddMissing});

  final PantryMatch match;
  final VoidCallback onOpen;
  final VoidCallback? onAddMissing;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final Recipe r = match.recipe;
    final String? sub = match.ready
        ? (match.low.isEmpty ? null : 'Running low on ${match.low.map((String s) => s.toLowerCase()).join(', ')}')
        : missingLine(match.missing);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        InkWell(
          onTap: onOpen,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
              child: Row(
                children: <Widget>[
                  SizedBox(
                    width: 52,
                    height: 52,
                    child: ClipRRect(
                      borderRadius: Radii.note,
                      child: RecipeImage(photo: r.photo, photoRef: r.photoRef, title: r.title),
                    ),
                  ),
                  const SizedBox(width: Spacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(r.title, style: text.bodyLarge!.copyWith(color: scheme.onSurface), maxLines: 2,
                            overflow: TextOverflow.ellipsis),
                        if (sub != null) Text(sub, style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                  if (onAddMissing != null)
                    IconButton(
                      onPressed: onAddMissing,
                      icon: Icon(Icons.add_shopping_cart_rounded, semanticLabel: 'Add what ${r.title} needs to the list'),
                    ),
                ],
              ),
            ),
          ),
        ),
        Divider(height: 1, thickness: 1, color: scheme.outlineVariant),
      ],
    );
  }
}
