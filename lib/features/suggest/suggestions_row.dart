// Todd's change (1.0.7): the "You might also like" row, on the recipe box and the recipe page. Scored on the phone
// (domain/suggest/suggestions.dart); hold a card for "Not interested".
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/sample_recipes.dart';
import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/groups/groups.dart';
import '../../domain/model/models.dart';
import '../../domain/suggest/suggestions.dart';
import '../../services/cloud_services.dart';
import '../common/off_main.dart';
import '../shell/providers.dart';

/// Suggestions the person waved away, kept in one small file (memory only without a files folder).
class NotInterested {
  NotInterested({this.file});

  final File? file;
  Set<String>? _keys;
  final ValueNotifier<int> changes = ValueNotifier<int>(0);

  static File? fileIn(Directory? dir) =>
      dir == null ? null : File('${dir.path}${Platform.pathSeparator}not-interested.json');

  Future<Set<String>> keys() async {
    final Set<String>? k = _keys;
    if (k != null) return k;
    final Set<String> out = <String>{};
    final File? f = file;
    if (f != null) {
      try {
        if (await f.exists()) {
          final Object? j = jsonDecode(await f.readAsString());
          if (j is List) out.addAll(j.whereType<String>());
        }
      } on Object {
        // nothing waved away
      }
    }
    return _keys = out;
  }

  Future<void> add(String key) async {
    final Set<String> k = <String>{...await keys(), key};
    _keys = k;
    changes.value++;
    final File? f = file;
    if (f == null) return;
    try {
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode(k.toList()..sort()));
    } on Object {
      // kept for this run
    }
  }
}

typedef _RankInput = ({
  List<Recipe> mine,
  Map<String, int> cooked,
  int now,
  List<GroupCandidate> group,
  List<Recipe> starters,
  String? uid,
  Set<String> no,
  Recipe? seed,
});

/// Top level so [compute] sends only the record (plain data) to the other isolate.
List<Suggestion> _rank(_RankInput i) => Suggestions.rank(
      mine: i.mine,
      lastCooked: i.cooked,
      now: i.now,
      group: i.group,
      starters: i.starters,
      myUid: i.uid,
      notInterested: i.no,
      seed: i.seed,
    );

class SuggestionsRow extends ConsumerStatefulWidget {
  const SuggestionsRow({super.key, this.seed, required this.onOpenRecipe, required this.onOpenGroupRecipe});

  /// The recipe page's recipe (null on the recipe box).
  final Recipe? seed;
  final ValueChanged<String> onOpenRecipe;
  final void Function(String groupId, String recipeId) onOpenGroupRecipe;

  @override
  ConsumerState<SuggestionsRow> createState() => _SuggestionsRowState();
}

class _SuggestionsRowState extends ConsumerState<SuggestionsRow> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  late final NotInterested _no = ref.read(notInterestedProvider);
  StreamSubscription<List<Recipe>>? _sub;
  List<Recipe>? _mine;
  List<Suggestion> _shown = const <Suggestion>[];
  int _run = 0;
  Timer? _soon;

  /// 1.0.12: a burst of changes (sync, Tidy up, Organize) used to start one full scoring pass per changed recipe, all
  /// on the main thread: the 1.0.11 freeze. Now the burst is waited out and scored once, off the main thread.
  static const Duration settle = Duration(milliseconds: 400);

  @override
  void initState() {
    super.initState();
    _sub = _cloud.data.recipes.observeAll().listen((List<Recipe> r) {
      _mine = r;
      _again();
    }, onError: (Object _) {});
    _no.changes.addListener(_again);
  }

  void _again() {
    _soon?.cancel();
    _soon = Timer(settle, () => unawaited(_work()));
  }

  @override
  void didUpdateWidget(SuggestionsRow old) {
    super.didUpdateWidget(old);
    if (old.seed?.id != widget.seed?.id) _again();
  }

  @override
  void dispose() {
    _soon?.cancel();
    unawaited(_sub?.cancel());
    _no.changes.removeListener(_again);
    super.dispose();
  }

  Future<List<GroupCandidate>> _groupCandidates() async {
    final List<GroupCandidate> out = <GroupCandidate>[];
    for (final Group g in _cloud.groups.groups.value) {
      try {
        final List<GroupRecipe> rs =
            await _cloud.groups.recipes(g.id).first.timeout(const Duration(seconds: 3), onTimeout: () => <GroupRecipe>[]);
        for (final GroupRecipe r in rs) {
          out.add(GroupCandidate(g.id, g.name, r.recipe, r.votes));
        }
      } on Object {
        // that group can't be read just now
      }
    }
    return out;
  }

  Future<void> _work() async {
    final List<Recipe>? mine = _mine;
    if (mine == null) return;
    final int run = ++_run;
    final Map<String, int> cooked = await _cloud.data.recipes.lastCooked();
    final List<GroupCandidate> group = await _groupCandidates();
    final Set<String> no = await _no.keys();
    if (!mounted || run != _run) return;
    final _RankInput input = (
      mine: <Recipe>[for (final Recipe r in mine) if (r.boxId == myBox) r],
      cooked: cooked,
      now: _cloud.data.clock(),
      group: group,
      starters: SampleRecipes.starters(),
      uid: _cloud.auth.signedInUser.value?.uid,
      no: no,
      seed: widget.seed,
    );
    List<Suggestion> s;
    try {
      s = await offMain(_rank, input);
    } on Object {
      return; // keep what is shown
    }
    if (!mounted || run != _run) return;
    setState(() => _shown = s);
  }

  Future<void> _open(Suggestion s) async {
    switch (s.source) {
      case SuggestionSource.mine:
        widget.onOpenRecipe(s.recipe.id);
      case SuggestionSource.group:
        widget.onOpenGroupRecipe(s.groupId!, s.recipe.id);
      case SuggestionSource.starter:
        // A starter you don't have comes into your box first, then opens.
        final Recipe saved = await _cloud.data.recipes.save(s.recipe.copyWith(id: '', boxId: myBox));
        if (mounted) widget.onOpenRecipe(saved.id);
    }
  }

  Future<void> _hold(BuildContext context, Suggestion s) async {
    final bool? no = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (BuildContext ctx) => SafeArea(
        top: false,
        child: ListTile(
          leading: const Icon(Icons.not_interested_rounded),
          title: const Text('Not interested'),
          subtitle: Text("${s.recipe.title} won't be suggested again."),
          onTap: () => Navigator.of(ctx).pop(true),
        ),
      ),
    );
    if (no == true) await _no.add(s.key);
  }

  @override
  Widget build(BuildContext context) {
    if (_shown.isEmpty) return const SizedBox.shrink();
    final TextTheme text = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Column(
      key: const ValueKey<String>('suggestions'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const SectionHeader('You might also like'),
        const SizedBox(height: Spacing.sm),
        SizedBox(
          height: 196,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _shown.length,
            separatorBuilder: (_, _) => const SizedBox(width: Spacing.sm),
            itemBuilder: (BuildContext context, int i) {
              final Suggestion s = _shown[i];
              return SizedBox(
                width: 132,
                child: Material(
                  type: MaterialType.transparency,
                  borderRadius: Radii.card,
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: ValueKey<String>('suggest-${s.key}'),
                    onTap: () => unawaited(_open(s)),
                    onLongPress: () => unawaited(_hold(context, s)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        SizedBox(
                          height: 100,
                          width: 132,
                          child: ClipRRect(
                            borderRadius: Radii.card,
                            child: RecipeImage(photo: s.recipe.photo, photoRef: s.recipe.photoRef, title: s.recipe.title),
                          ),
                        ),
                        const SizedBox(height: Spacing.xs),
                        Text(s.recipe.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: text.labelLarge),
                        Text(s.reason,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
