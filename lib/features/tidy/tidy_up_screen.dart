// Port of ui/tidy/TidyUpScreen.kt (0.2.11): every option, what it does and what it costs. Nothing here changes
// anything by itself.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/tidy_store.dart';
import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/model/models.dart';
import '../../domain/recipe_photos.dart';
import '../../services/cloud_services.dart';
import '../../services/tidy/tidy_repository.dart';
import '../../domain/advanced_feature.dart';
import '../common/advanced_features.dart';
import '../common/ai_quota_line.dart';
import '../shell/providers.dart';
import 'tidy_parts.dart';

/// Kotlin `TidyTool`: the four options, by the names the route carries.
enum TidyTool { organize, cleanUp, duplicates, pantry, everything }

extension TidyToolWire on TidyTool {
  /// The Kotlin enum name (the route's `tool` segment).
  String get wire => switch (this) {
        TidyTool.organize => 'ORGANIZE',
        TidyTool.cleanUp => 'CLEAN_UP',
        TidyTool.duplicates => 'DUPLICATES',
        TidyTool.pantry => 'PANTRY',
        TidyTool.everything => 'EVERYTHING',
      };
}

TidyTool? tidyToolOf(String? wire) {
  for (final TidyTool t in TidyTool.values) {
    if (t.wire == wire) return t;
  }
  return null;
}

const String _free = 'Free, works offline';

class TidyUpScreen extends ConsumerStatefulWidget {
  const TidyUpScreen({super.key, required this.onBack, required this.onOpen, required this.onRestorePhotos});

  final VoidCallback onBack;
  final ValueChanged<TidyTool> onOpen;

  /// The Recipe Keeper export the person picked again (a readable path).
  final ValueChanged<String> onRestorePhotos;

  @override
  ConsumerState<TidyUpScreen> createState() => _TidyUpScreenState();
}

class _TidyUpScreenState extends ConsumerState<TidyUpScreen> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  late final Stream<List<Recipe>> _recipes = _cloud.data.recipes.observeAll();
  final List<StreamSubscription<Object?>> _subs = <StreamSubscription<Object?>>[];
  List<UndoBatch> _undoable = const <UndoBatch>[];
  UndoResult? _undone;
  bool _undoing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_cloud.data.tidyStore.load());
    // Kotlin produceState(data, user) { tidy.undoable() }.
    _subs
      ..add(_cloud.data.tidyStore.data.stream.listen((_) => unawaited(_refreshUndoable())))
      ..add(_cloud.auth.signedInUser.stream.listen((_) => unawaited(_refreshUndoable())));
    unawaited(_refreshUndoable());
  }

  @override
  void dispose() {
    for (final StreamSubscription<Object?> s in _subs) {
      unawaited(s.cancel());
    }
    super.dispose();
  }

  Future<void> _refreshUndoable() async {
    final List<UndoBatch> list = await _cloud.tidy.undoable();
    if (mounted) setState(() => _undoable = list);
  }

  Future<void> _undo(UndoBatch batch) async {
    setState(() => _undoing = true);
    try {
      final UndoResult r = await _cloud.tidy.undo(batch.id);
      if (mounted) setState(() => _undone = r);
    } finally {
      if (mounted) setState(() => _undoing = false);
    }
    await _refreshUndoable();
  }

  Future<void> _dismiss(Set<String>? ids) async {
    await _cloud.tidy.dismiss(ids);
    await _refreshUndoable();
  }

  Future<void> _pickExport() async {
    final Future<String?> Function()? pick = ref.read(zipPickerProvider);
    if (pick == null) return;
    String? path;
    try {
      path = await pick();
    } on Object {
      path = null;
    }
    if (path != null && mounted) widget.onRestorePhotos(path);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    // Todd's change (1.0.15): Advanced features off = no Organize / Clean up and no use count, only the free tools.
    final bool advanced = advancedFeaturesOn(ref);
    // Todd's change (1.0.39): each tool also hides when its own switch is off.
    final bool organizeOn = featureOn(ref, AdvancedFeature.organize);
    final bool cleanUpOn = featureOn(ref, AdvancedFeature.cleanUp);
    final bool anyTidy = organizeOn || cleanUpOn || featureOn(ref, AdvancedFeature.simplify);
    return TidyScaffold(
      title: 'Tidy up',
      onBack: widget.onBack,
      children: <Widget>[
        Expanded(
          child: StreamBuilder<List<Recipe>>(
            stream: _recipes,
            initialData: const <Recipe>[],
            builder: (BuildContext context, AsyncSnapshot<List<Recipe>> snap) {
              final int lostPhotos =
                  (snap.data ?? const <Recipe>[]).where((Recipe r) => r.photoRef == null && RecipePhotos.isMissing(r.photo)).length;
              return SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: spaced(<Widget>[
                    Text("You see every change before it's made, and you can undo it.",
                        style: text.bodyMedium!.copyWith(color: scheme.onSurface)),
                    if (advanced) ...<Widget>[
                      Semantics(header: true, child: const CategoryHeading('Advanced features')),
                      // Todd's change (1.0.39): all three in one go, with one review.
                      if (anyTidy)
                      _Option(
                        icon: Icons.cleaning_services_rounded,
                        title: 'Tidy everything',
                        body: 'Clean up, Organize and Simplify every new or edited recipe in one go, with one review at '
                            'the end.',
                        cost: 'Shows the uses before it starts',
                        onPressed: () => widget.onOpen(TidyTool.everything),
                      ),
                      if (organizeOn)
                      _Option(
                        icon: Icons.auto_awesome_rounded,
                        title: 'Organize recipes',
                        body: 'Suggests courses, tags and cuisine.',
                        cost: '1 advanced feature use for every 20 recipes',
                        onPressed: () => widget.onOpen(TidyTool.organize),
                      ),
                      if (cleanUpOn)
                      _Option(
                        icon: Icons.auto_fix_high_rounded,
                        title: 'Clean up recipes',
                        body: 'Fixes spelling, capitals, stray web text and messy ingredient lines. Amounts, times and '
                            'temperatures stay.',
                        cost: '1 advanced feature use per recipe',
                        onPressed: () => widget.onOpen(TidyTool.cleanUp),
                      ),
                      AiQuotaLine(gateway: _cloud.aiGateway, auth: _cloud.auth),
                    ],
                    Semantics(header: true, child: const CategoryHeading('On this phone')),
                    _Option(
                      icon: Icons.content_copy_rounded,
                      title: 'Find duplicates',
                      body: 'Finds copies of the same recipe and merges them.',
                      cost: _free,
                      onPressed: () => widget.onOpen(TidyTool.duplicates),
                    ),
                    _Option(
                      icon: Icons.kitchen_rounded,
                      title: 'Tidy pantry',
                      body: 'Merges the same item listed twice, like Egg and Eggs.',
                      cost: _free,
                      onPressed: () => widget.onOpen(TidyTool.pantry),
                    ),
                    _Option(
                      icon: Icons.photo_library_rounded,
                      title: 'Restore missing photos',
                      body: '${switch (lostPhotos) {
                        0 => '',
                        1 => '1 recipe lost its photo. ',
                        _ => '$lostPhotos recipes lost their photos. ',
                      }}Pick your Recipe Keeper export (.zip) again and the photos come back, with no second copies.',
                      cost: _free,
                      onPressed: () => unawaited(_pickExport()),
                    ),
                    if (_undone != null) NoteCard(icon: Icons.undo_rounded, bold: 'Undone.', text: undoText(_undone!)),
                    if (_undoable.isNotEmpty) ...<Widget>[
                      // Todd's change (1.0.5): each change can be dismissed (X, or swipe it away), or all at once.
                      Row(
                        children: <Widget>[
                          Expanded(child: Semantics(header: true, child: const CategoryHeading('Recent changes'))),
                          if (_undoable.length > 1)
                            TextButton(
                              onPressed: _undoing ? null : () => unawaited(_dismiss(null)),
                              child: const Text('Dismiss all'),
                            ),
                        ],
                      ),
                      for (final UndoBatch batch in _undoable)
                        Dismissible(
                          key: ValueKey<String>('undo-${batch.id}'),
                          onDismissed: (_) {
                            setState(() => _undoable = _undoable.where((UndoBatch it) => it.id != batch.id).toList());
                            unawaited(_dismiss(<String>{batch.id}));
                          },
                          child: TidyCard(
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Text(batch.label, style: text.bodyMedium!.copyWith(color: scheme.onSurface)),
                                  ),
                                  TextButton(
                                    onPressed: _undoing ? null : () => unawaited(_undo(batch)),
                                    child: const Text('Undo'),
                                  ),
                                  IconButton(
                                    onPressed: _undoing ? null : () => unawaited(_dismiss(<String>{batch.id})),
                                    icon: Icon(Icons.close_rounded, semanticLabel: 'Dismiss ${batch.label}'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      Muted('Dismissing only hides the change here; it stays made.'),
                    ],
                  ], Spacing.md),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({required this.icon, required this.title, required this.body, required this.cost, required this.onPressed});

  final IconData icon;
  final String title;
  final String body;
  final String cost;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return Material(
      color: scheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(borderRadius: Radii.card, side: BorderSide(color: scheme.outlineVariant)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.all(Spacing.md),
          child: Row(
            children: <Widget>[
              Icon(icon, color: scheme.primary, size: 22),
              const SizedBox(width: Spacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(title, style: text.labelLarge!.copyWith(color: scheme.onSurface)),
                    Muted(body),
                    Text(cost, style: text.labelSmall!.copyWith(color: scheme.primary)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
